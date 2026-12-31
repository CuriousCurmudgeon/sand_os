/*
 * sandos_display: the canvas. Elixir decides what to draw; C draws it.
 *
 *   sandos_display:info() -> {Width, Height}
 *   sandos_display:render(Commands) -> ok | busy
 *       Draws a list of commands into the framebuffer, in order, and marks
 *       the rows they touch dirty. Nothing reaches the panel until flush/0.
 *       'busy', with nothing drawn, while a flush is in progress: the
 *       framebuffer is the display's until then. The Pebble Time 2's driver
 *       converts the pixels in place for the transfer and back after it, so
 *       drawing under it gives torn frames in wrong colors.
 *   sandos_display:flush() -> ok | nothing | busy
 *       Sends the dirty rows to the panel in the background. The caller
 *       receives {sandos_display, flushed} when they are out. 'nothing' if no
 *       row is dirty, 'busy' if a flush is still in progress.
 *   sandos_display:text_width(Text, Font) -> Pixels
 *   sandos_display:text_fit(Text, Font, Pixels) -> Bytes of it that fit
 *   sandos_display:font_height(Font) -> Pixels
 *
 * Colors are ARGB2222 bytes (0xC0 | R << 4 | G << 2 | B for opaque).
 * Commands (X, Y, W, H, R are integers, Text a UTF-8 binary, Font an atom):
 *
 *   {fill, Color}
 *   {rect, X, Y, W, H, Color}            filled
 *   {frame, X, Y, W, H, Color}           1 px outline
 *   {line, X0, Y0, X1, Y1, Color}
 *   {line, X0, Y0, X1, Y1, Color, Width}   round ends
 *   {circle, CX, CY, R, Color}           filled
 *   {ring, CX, CY, R, Color}             1 px outline
 *   {text, X, Y, Text, Font, Color}      left aligned, Y is the line top
 *   {text, X, Y, W, Text, Font, Color, Align}   Align: left | center | right
 *   {icon, X, Y, Icon, Color}            Icon a binary: width, height, then
 *       its rows from the top, 2 bits a pixel, the leftmost in the high bits,
 *       each row filled up to a byte. 0 leaves what is there, 3 is Color, 1
 *       and 2 are in between. Made by tools/make-icons.py.
 *   {clip, X, Y, W, H} | {clip, none}
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <pbl/drivers/display.h>
#include <pbl/kernel/malloc.h>
#include <pbl/kernel/thread.h>
#include <pbl/kernel/time.h>
#include <pbl/kernel/work.h>

#include <context.h>
#include <defaultatoms.h>
#include <globalcontext.h>
#include <interop.h>
#include <memory.h>
#include <nifs.h>
#include <term.h>

#include "bindings.h"
#include "text.h"
#include "pebbleos_sys.h"

// ---- Fonts, linked into flash by fonts.S -----------------------------------

#define FONT(sym, atom_str) \
    extern const uint8_t font_##sym##_start[], font_##sym##_end[];
#define EMOJI(size) \
    extern const uint8_t font_emoji_##size##_start[], font_emoji_##size##_end[];
#define MORE(sym) \
    extern const uint8_t font_text_##sym##_start[], font_text_##sym##_end[];
#include "fonts.inc"
#undef FONT
#undef EMOJI
#undef MORE

struct font_entry
{
    const char *atom; // AtomString
    const uint8_t *start;
    const uint8_t *end;
    struct text_font font;
    bool ok;
};

static struct font_entry s_fonts[] = {
#define FONT(sym, atom_str) { atom_str, font_##sym##_start, font_##sym##_end },
#define EMOJI(size)
#define MORE(sym)
#include "fonts.inc"
#undef FONT
#undef EMOJI
#undef MORE
};
#define NUM_FONTS (sizeof(s_fonts) / sizeof(s_fonts[0]))

// For what those lack, by the height of the line. From small to large.
#define EMOJI_MAX 40
struct extra_font
{
    const uint8_t *start;
    const uint8_t *end;
    bool bold;
    struct pbf_font font;
    bool ok;
};
#define IS_BOLD(name) (sizeof(name) > 3 && name[sizeof(name) - 2] == 'd')
static struct extra_font s_emoji[] = {
#define FONT(sym, atom_str)
#define EMOJI(size) { .start = font_emoji_##size##_start, .end = font_emoji_##size##_end },
#define MORE(sym)
#include "fonts.inc"
#undef EMOJI
#undef MORE
};
static struct extra_font s_more[] = {
#define EMOJI(size)
#define MORE(sym) { .start = font_text_##sym##_start, .end = font_text_##sym##_end, .bold = IS_BOLD(#sym) },
#include "fonts.inc"
#undef FONT
#undef EMOJI
#undef MORE
};

static void open_extra(struct extra_font *fonts, size_t n)
{
    for (size_t i = 0; i < n; i++) {
        fonts[i].ok = pbf_font_open(&fonts[i].font, fonts[i].start, (size_t) (fonts[i].end - fonts[i].start));
        if (!fonts[i].ok) {
            printf("sandos_display: cannot read an extra font (%u)\n", (unsigned) i);
        }
    }
}

// The largest one the line has room for, of that weight if there is one.
static const struct pbf_font *extra_for(const struct extra_font *fonts, size_t n, unsigned height, bool bold)
{
    const struct extra_font *best = NULL;
    for (size_t i = 0; i < n; i++) {
        const struct extra_font *f = &fonts[i];
        if (f->ok && f->font.max_height <= height
            && (!best || f->font.max_height > best->font.max_height || (f->bold == bold && best->bold != bold))) {
            best = f;
        }
    }
    return best ? &best->font : NULL;
}

static bool open_font(struct font_entry *f)
{
    if (!pbf_font_open(&f->font.base, f->start, (size_t) (f->end - f->start))) {
        return false;
    }
    unsigned height = f->font.base.max_height;
    // The atom's length, then its text.
    bool bold = strstr(f->atom + 1, "bold") != NULL;
    f->font.emoji = extra_for(s_emoji, sizeof(s_emoji) / sizeof(s_emoji[0]), height, false);
    // Drawn to go with Gothic.
    if (strncmp(f->atom + 1, "gothic", 6) == 0) {
        f->font.more = extra_for(s_more, sizeof(s_more) / sizeof(s_more[0]), height, bold);
    }
    return true;
}

static const struct text_font *find_font(GlobalContext *glb, term atom)
{
    for (size_t i = 0; i < NUM_FONTS; i++) {
        if (s_fonts[i].ok && globalcontext_is_term_equal_to_atom_string(glb, atom, s_fonts[i].atom)) {
            return &s_fonts[i].font;
        }
    }
    return NULL;
}

// ---- Framebuffer -----------------------------------------------------------

static const struct pbl_display_props *s_props;
static struct pbl_display_buffer s_fb;
static int s_w, s_h;
static int s_dirty_y0 = INT32_MAX, s_dirty_y1 = -1;
static int s_cx0, s_cy0, s_cx1, s_cy1; // clip, inclusive
static volatile bool s_flushing;
static int32_t s_flush_pid;
static struct EventListener s_flush_listener;
static GlobalContext *s_glb;

static void reset_clip(void)
{
    s_cx0 = 0;
    s_cy0 = 0;
    s_cx1 = s_w - 1;
    s_cy1 = s_h - 1;
}

// Marks rows y0..y1 (inclusive) dirty, clamped to the panel.
static inline void dirty(int y0, int y1)
{
    if (y0 < 0) {
        y0 = 0;
    }
    if (y1 >= s_h) {
        y1 = s_h - 1;
    }
    if (y0 > y1) {
        return;
    }
    if (y0 < s_dirty_y0) {
        s_dirty_y0 = y0;
    }
    if (y1 > s_dirty_y1) {
        s_dirty_y1 = y1;
    }
}

static inline void put(int x, int y, uint8_t c)
{
    if (x < s_cx0 || x > s_cx1 || y < s_cy0 || y > s_cy1) {
        return;
    }
    s_fb.data[y * s_fb.pitch + x] = c;
}

static void hspan(int x0, int x1, int y, uint8_t c)
{
    if (y < s_cy0 || y > s_cy1) {
        return;
    }
    if (x0 > x1) {
        int t = x0;
        x0 = x1;
        x1 = t;
    }
    if (x0 < s_cx0) {
        x0 = s_cx0;
    }
    if (x1 > s_cx1) {
        x1 = s_cx1;
    }
    if (x0 > x1) {
        return;
    }
    memset(&s_fb.data[y * s_fb.pitch + x0], c, (size_t) (x1 - x0 + 1));
}

static void fill_rect(int x, int y, int w, int h, uint8_t c)
{
    if (w <= 0 || h <= 0) {
        return;
    }
    int y0 = y < s_cy0 ? s_cy0 : y;
    int y1 = y + h - 1 > s_cy1 ? s_cy1 : y + h - 1;
    for (int yy = y0; yy <= y1; yy++) {
        hspan(x, x + w - 1, yy, c);
    }
    if (y0 <= y1) {
        dirty(y0, y1);
    }
}

static void circle(int cx, int cy, int r, uint8_t c, bool filled);

// A line drawn with a round brush of the given width.
static void thick_line(int x0, int y0, int x1, int y1, uint8_t c, int width)
{
    int r = width / 2;
    int dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1;
    int dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    for (;;) {
        circle(x0, y0, r, c, true);
        if (x0 == x1 && y0 == y1) {
            break;
        }
        int e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            x0 += sx;
        }
        if (e2 <= dx) {
            err += dx;
            y0 += sy;
        }
    }
}

static void line(int x0, int y0, int x1, int y1, uint8_t c)
{
    int dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1;
    int dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    dirty(y0 < y1 ? y0 : y1, y0 > y1 ? y0 : y1);
    for (;;) {
        put(x0, y0, c);
        if (x0 == x1 && y0 == y1) {
            break;
        }
        int e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            x0 += sx;
        }
        if (e2 <= dx) {
            err += dx;
            y0 += sy;
        }
    }
}

static void circle(int cx, int cy, int r, uint8_t c, bool filled)
{
    if (r < 0) {
        return;
    }
    int x = r, y = 0, err = 1 - r;
    while (x >= y) {
        if (filled) {
            hspan(cx - x, cx + x, cy + y, c);
            hspan(cx - x, cx + x, cy - y, c);
            hspan(cx - y, cx + y, cy + x, c);
            hspan(cx - y, cx + y, cy - x, c);
        } else {
            put(cx + x, cy + y, c);
            put(cx - x, cy + y, c);
            put(cx + x, cy - y, c);
            put(cx - x, cy - y, c);
            put(cx + y, cy + x, c);
            put(cx - y, cy + x, c);
            put(cx + y, cy - x, c);
            put(cx - y, cy - x, c);
        }
        y++;
        if (err < 0) {
            err += 2 * y + 1;
        } else {
            x--;
            err += 2 * (y - x) + 1;
        }
    }
    dirty(cy - r, cy + r);
}

// ---- Text ------------------------------------------------------------------

static void draw_text(int x, int y, const struct text_font *font, const uint8_t *s, size_t len, uint8_t c)
{
    static uint8_t colors[EMOJI_MAX * EMOJI_MAX];
    struct text_iter it = text_begin(s, len);
    struct pbf_glyph g;
    while (text_next(font, &it, &g)) {
        int gx = x + g.left, gy = y + g.top;
        if (g.color) {
            if ((size_t) g.width * g.height <= sizeof(colors) && pbf_glyph_colors(&g, c, colors)) {
                const uint8_t *p = colors;
                for (unsigned row = 0; row < g.height; row++) {
                    for (unsigned col = 0; col < g.width; col++, p++) {
                        if (*p >= 0x80) {
                            put(gx + col, gy + row, *p | 0xC0);
                        }
                    }
                }
            }
        } else {
            for (unsigned row = 0; row < g.height; row++) {
                for (unsigned col = 0; col < g.width; col++) {
                    if (pbf_glyph_pixel(&g, col, row)) {
                        put(gx + col, gy + row, c);
                    }
                }
            }
        }
        // Accents and emoji may stand out of the line.
        dirty(gy, gy + g.height - 1);
        x += g.advance;
    }
    dirty(y, y + font->base.max_height - 1);
}

// ---- Icons -------------------------------------------------------------------

// c over what is there, a thirds of it.
static inline void blend(int x, int y, uint8_t c, unsigned a)
{
    if (x < s_cx0 || x > s_cx1 || y < s_cy0 || y > s_cy1) {
        return;
    }
    uint8_t *p = &s_fb.data[y * s_fb.pitch + x];
    unsigned out = 0xC0;
    for (unsigned shift = 0; shift < 6; shift += 2) {
        unsigned from = (*p >> shift) & 3, to = (c >> shift) & 3;
        out |= ((from * (3 - a) + to * a + 1) / 3) << shift;
    }
    *p = (uint8_t) out;
}

static bool draw_icon(int x, int y, const uint8_t *icon, size_t len, uint8_t c)
{
    if (len < 2) {
        return false;
    }
    int w = icon[0], h = icon[1];
    size_t pitch = ((size_t) w + 3) / 4;
    if (len != 2 + pitch * (size_t) h) {
        return false;
    }
    const uint8_t *row = icon + 2;
    for (int j = 0; j < h; j++, row += pitch) {
        for (int i = 0; i < w; i++) {
            unsigned a = (row[i / 4] >> (6 - 2 * (i % 4))) & 3;
            if (a != 0) {
                blend(x + i, y + j, c, a);
            }
        }
    }
    dirty(y, y + h - 1);
    return true;
}

// ---- Commands --------------------------------------------------------------

static inline bool int_at(term t, int i, int *out)
{
    term e = term_get_tuple_element(t, i);
    if (!term_is_integer(e)) {
        return false;
    }
    *out = (int) term_to_int(e);
    return true;
}

#define ATOM_IS(t, len, str) globalcontext_is_term_equal_to_atom_string(glb, (t), ATOM_STR(len, str))

static bool render_one(GlobalContext *glb, term cmd)
{
    if (!term_is_tuple(cmd) || term_get_tuple_arity(cmd) < 2) {
        return false;
    }
    int n = term_get_tuple_arity(cmd);
    term op = term_get_tuple_element(cmd, 0);
    int a, b, c, d, e;

    if (ATOM_IS(op, "\x4", "fill") && n == 2 && int_at(cmd, 1, &a)) {
        fill_rect(s_cx0, s_cy0, s_cx1 - s_cx0 + 1, s_cy1 - s_cy0 + 1, (uint8_t) a);
        return true;
    }
    if ((ATOM_IS(op, "\x4", "rect") || ATOM_IS(op, "\x5", "frame")) && n == 6
        && int_at(cmd, 1, &a) && int_at(cmd, 2, &b) && int_at(cmd, 3, &c) && int_at(cmd, 4, &d)
        && int_at(cmd, 5, &e)) {
        if (ATOM_IS(op, "\x4", "rect")) {
            fill_rect(a, b, c, d, (uint8_t) e);
        } else if (c > 0 && d > 0) {
            fill_rect(a, b, c, 1, (uint8_t) e);
            fill_rect(a, b + d - 1, c, 1, (uint8_t) e);
            fill_rect(a, b, 1, d, (uint8_t) e);
            fill_rect(a + c - 1, b, 1, d, (uint8_t) e);
        }
        return true;
    }
    if (ATOM_IS(op, "\x4", "line") && (n == 6 || n == 7) && int_at(cmd, 1, &a) && int_at(cmd, 2, &b)
        && int_at(cmd, 3, &c) && int_at(cmd, 4, &d) && int_at(cmd, 5, &e)) {
        int width = 1;
        if (n == 7 && !int_at(cmd, 6, &width)) {
            return false;
        }
        if (width > 1) {
            thick_line(a, b, c, d, (uint8_t) e, width);
        } else {
            line(a, b, c, d, (uint8_t) e);
        }
        return true;
    }
    if ((ATOM_IS(op, "\x6", "circle") || ATOM_IS(op, "\x4", "ring")) && n == 5
        && int_at(cmd, 1, &a) && int_at(cmd, 2, &b) && int_at(cmd, 3, &c) && int_at(cmd, 4, &d)) {
        circle(a, b, c, (uint8_t) d, ATOM_IS(op, "\x6", "circle"));
        return true;
    }
    if (ATOM_IS(op, "\x4", "text") && (n == 6 || n == 8)) {
        int x, y, w = 0, color;
        int ti = n == 6 ? 3 : 4;
        term text = term_get_tuple_element(cmd, ti);
        const struct text_font *font = find_font(glb, term_get_tuple_element(cmd, ti + 1));
        if (!int_at(cmd, 1, &x) || !int_at(cmd, 2, &y) || !int_at(cmd, ti + 2, &color)
            || !term_is_binary(text) || !font || (n == 8 && !int_at(cmd, 3, &w))) {
            return false;
        }
        const uint8_t *s = (const uint8_t *) term_binary_data(text);
        size_t len = term_binary_size(text);
        if (n == 8) {
            term align = term_get_tuple_element(cmd, 7);
            int tw = text_width(font, s, len);
            if (ATOM_IS(align, "\x6", "center")) {
                x += (w - tw) / 2;
            } else if (ATOM_IS(align, "\x5", "right")) {
                x += w - tw;
            }
        }
        draw_text(x, y, font, s, len, (uint8_t) color);
        return true;
    }
    if (ATOM_IS(op, "\x4", "icon") && n == 5 && int_at(cmd, 1, &a) && int_at(cmd, 2, &b) && int_at(cmd, 4, &c)) {
        term icon = term_get_tuple_element(cmd, 3);
        return term_is_binary(icon)
            && draw_icon(a, b, (const uint8_t *) term_binary_data(icon), term_binary_size(icon), (uint8_t) c);
    }
    if (ATOM_IS(op, "\x4", "clip")) {
        if (n == 2 && ATOM_IS(term_get_tuple_element(cmd, 1), "\x4", "none")) {
            reset_clip();
            return true;
        }
        if (n == 5 && int_at(cmd, 1, &a) && int_at(cmd, 2, &b) && int_at(cmd, 3, &c) && int_at(cmd, 4, &d)) {
            s_cx0 = a < 0 ? 0 : a;
            s_cy0 = b < 0 ? 0 : b;
            s_cx1 = a + c - 1 >= s_w ? s_w - 1 : a + c - 1;
            s_cy1 = b + d - 1 >= s_h ? s_h - 1 : b + d - 1;
            return true;
        }
    }
    return false;
}

// ---- Loading screen ----------------------------------------------------------

// An hourglass and the name, from start-up until the first drawing from
// Elixir. The main thread is busy loading: the frames are drawn from the high
// priority work queue. The picture and the sand's levels are made by
// tools/make-splash.py.
#define SPLASH_SIZE 120
#define SPLASH_BACKGROUND 0xC1 // #000055, as the picture's
#define SPLASH_INSIDE 0xC6 // the inside of the glass: where sand can be
#define SPLASH_SAND 0xF8
#define SPLASH_TEXT 0xFF
#define SPLASH_FRAME_MS 66
#define SPLASH_MAX_FRAMES 150 // 10 s: then hold still, so the SoC can sleep
extern const uint8_t splash_start[];
extern const uint8_t splash_end[];

static void splash_work(struct pbl_work *work);
static PBL_DELAYED_WORK_DEFINE(s_splash_work, splash_work);
static bool s_splash;
static int s_splash_x, s_splash_y;
static unsigned s_splash_frame;

static void splash_draw(void)
{
    size_t frames = (size_t) (splash_end - splash_start - SPLASH_SIZE * SPLASH_SIZE) / 2;
    size_t f = s_splash_frame % frames;
    const uint8_t *levels = &splash_start[SPLASH_SIZE * SPLASH_SIZE + 2 * f];
    bool falling = f != frames - 1;
    for (int y = 0; y < SPLASH_SIZE; y++) {
        const uint8_t *src = &splash_start[y * SPLASH_SIZE];
        uint8_t *dst = &s_fb.data[(s_splash_y + y) * s_fb.pitch + s_splash_x];
        bool above = y < SPLASH_SIZE / 2;
        for (int x = 0; x < SPLASH_SIZE; x++) {
            uint8_t c = src[x];
            if (c == SPLASH_INSIDE) {
                int dx = abs(2 * x - (SPLASH_SIZE - 1));
                bool sand = above ? 2 * y + dx / 4 >= levels[0] : 2 * y - dx / 2 >= levels[1];
                // The stream: grains that move 3 rows a frame, 4 apart.
                bool stream = !above && falling && dx <= 3 && (y + 4 * SPLASH_MAX_FRAMES - 3 * (int) s_splash_frame % 4) % 4 != 0;
                if (sand || stream) {
                    c = SPLASH_SAND;
                }
            }
            dst[x] = c;
        }
    }
}

static void splash_updated(int status, void *arg)
{
    UNUSED(status);
    UNUSED(arg);
}

static void splash_work(struct pbl_work *work)
{
    UNUSED(work);
    // The display may be using the frame: leave it alone until it is done.
    if (!pbl_display_update_in_progress(DISPLAY)) {
        s_splash_frame++;
        splash_draw();
        (void) pbl_display_update(DISPLAY, &s_fb, (uint16_t) s_splash_y,
            (uint16_t) (s_splash_y + SPLASH_SIZE - 1), splash_updated, NULL);
    }
    if (s_splash_frame < SPLASH_MAX_FRAMES) {
        pbl_delayed_work_schedule_next(&s_splash_work, pbl_ms_to_ticks(SPLASH_FRAME_MS));
    }
}

static void splash_start_showing(void)
{
    static const char name[] = "SandOS";
    if (splash_end - splash_start <= SPLASH_SIZE * SPLASH_SIZE) {
        return;
    }
    const struct text_font *font = NULL;
    for (size_t i = 0; i < NUM_FONTS; i++) {
        if (s_fonts[i].ok && s_fonts[i].start == font_bitham_42_bold_start) {
            font = &s_fonts[i].font;
        }
    }
    int text_h = font ? font->base.max_height : 0;
    if (s_w < SPLASH_SIZE || s_h < SPLASH_SIZE + text_h) {
        return;
    }
    for (int y = 0; y < s_h; y++) {
        memset(&s_fb.data[y * s_fb.pitch], SPLASH_BACKGROUND, s_w);
    }
    s_splash_x = (s_w - SPLASH_SIZE) / 2;
    s_splash_y = (s_h - SPLASH_SIZE - text_h) / 2;
    splash_draw();
    if (font) {
        size_t len = sizeof(name) - 1;
        int w = text_width(font, (const uint8_t *) name, len);
        draw_text((s_w - w) / 2, s_splash_y + SPLASH_SIZE, font, (const uint8_t *) name, len, SPLASH_TEXT);
    }
    // On the panel already: what is dirty from here on is the apps'.
    s_dirty_y0 = INT32_MAX;
    s_dirty_y1 = -1;
    int ret = pbl_display_update_sync(DISPLAY, &s_fb, 0, (uint16_t) (s_h - 1));
    if (ret != 0) {
        printf("sandos_display: cannot show the loading screen (%d)\n", ret);
        return;
    }
    s_splash = true;
    pbl_delayed_work_schedule(&pbl_sys_workq_high, &s_splash_work, PBL_MSEC(SPLASH_FRAME_MS));
}

// Gives the frame to the apps.
static void splash_stop(void)
{
    if (!s_splash) {
        return;
    }
    s_splash = false;
    pbl_delayed_work_cancel_sync(&s_splash_work);
    while (pbl_display_update_in_progress(DISPLAY)) {
        pbl_thread_sleep(PBL_MSEC(1));
    }
}

static term nif_render(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    if (!s_fb.data) {
        RAISE_ERROR(globalcontext_make_atom(ctx->global, ATOM_STR("\xa", "no_display")));
    }
    if (s_flushing) {
        return globalcontext_make_atom(ctx->global, ATOM_STR("\x4", "busy"));
    }
    splash_stop();
    term l = argv[0];
    while (term_is_nonempty_list(l)) {
        if (!render_one(ctx->global, term_get_list_head(l))) {
            reset_clip();
            if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
                RAISE_ERROR(OUT_OF_MEMORY_ATOM);
            }
            term reason = term_alloc_tuple(2, &ctx->heap);
            term_put_tuple_element(reason, 0, globalcontext_make_atom(ctx->global, ATOM_STR("\xb", "bad_command")));
            term_put_tuple_element(reason, 1, term_get_list_head(l));
            RAISE_ERROR(reason);
        }
        l = term_get_list_tail(l);
    }
    reset_clip();
    return OK_ATOM;
}

// ---- Flushing --------------------------------------------------------------

// Display interrupt: hand over to the scheduler thread.
static void flush_done(int status, void *arg)
{
    UNUSED(arg);
    struct sandos_event ev = { .listener = &s_flush_listener, .a = (uint32_t) status };
    sys_post_event(s_glb, &ev);
}

static EventListener *flush_handler(GlobalContext *glb, EventListener *listener)
{
    s_flushing = false;
    if (s_flush_pid) {
        BEGIN_WITH_STACK_HEAP(TUPLE_SIZE(2), heap);
        term msg = term_alloc_tuple(2, &heap);
        term_put_tuple_element(msg, 0, globalcontext_make_atom(glb, ATOM_STR("\xe", "sandos_display")));
        term_put_tuple_element(msg, 1, globalcontext_make_atom(glb, ATOM_STR("\x7", "flushed")));
        globalcontext_send_message(glb, s_flush_pid, msg);
        END_WITH_STACK_HEAP(heap, glb);
    }
    return listener;
}

static term nif_flush(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    GlobalContext *glb = ctx->global;
    if (!s_fb.data) {
        RAISE_ERROR(globalcontext_make_atom(glb, ATOM_STR("\xa", "no_display")));
    }
    if (s_flushing) {
        return globalcontext_make_atom(glb, ATOM_STR("\x4", "busy"));
    }
    if (s_dirty_y1 < 0) {
        return globalcontext_make_atom(glb, ATOM_STR("\x7", "nothing"));
    }
    int y0 = s_dirty_y0, y1 = s_dirty_y1;
    s_dirty_y0 = INT32_MAX;
    s_dirty_y1 = -1;
    s_flushing = true;
    s_flush_pid = ctx->process_id;
    int ret = pbl_display_update(DISPLAY, &s_fb, (uint16_t) y0, (uint16_t) y1, flush_done, NULL);
    if (ret != 0) {
        s_flushing = false;
        dirty(y0, y1);
        if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
            RAISE_ERROR(OUT_OF_MEMORY_ATOM);
        }
        term err = term_alloc_tuple(2, &ctx->heap);
        term_put_tuple_element(err, 0, ERROR_ATOM);
        term_put_tuple_element(err, 1, term_from_int(ret));
        return err;
    }
    return OK_ATOM;
}

// ---- Info --------------------------------------------------------------------

static term nif_info(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    if (UNLIKELY(memory_ensure_free(ctx, TUPLE_SIZE(2)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term t = term_alloc_tuple(2, &ctx->heap);
    term_put_tuple_element(t, 0, term_from_int(s_w));
    term_put_tuple_element(t, 1, term_from_int(s_h));
    return t;
}

static term nif_text_width(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    const struct text_font *font = find_font(ctx->global, argv[1]);
    if (!term_is_binary(argv[0]) || !font) {
        RAISE_ERROR(BADARG_ATOM);
    }
    return term_from_int(text_width(font, (const uint8_t *) term_binary_data(argv[0]), term_binary_size(argv[0])));
}

static term nif_text_fit(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    const struct text_font *font = find_font(ctx->global, argv[1]);
    if (!term_is_binary(argv[0]) || !font || !term_is_int(argv[2])) {
        RAISE_ERROR(BADARG_ATOM);
    }
    return term_from_int((avm_int_t) text_fit(font, (const uint8_t *) term_binary_data(argv[0]),
        term_binary_size(argv[0]), (int) term_to_int(argv[2])));
}

static term nif_font_height(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    const struct text_font *font = find_font(ctx->global, argv[0]);
    if (!font) {
        RAISE_ERROR(BADARG_ATOM);
    }
    return term_from_int(font->base.max_height);
}

// A copy of the frame, one byte per pixel, as PebbleOS's screenshots have
// them: ARGB2222.
static term nif_pixels(Context *ctx, int argc, term argv[])
{
    UNUSED(argc);
    UNUSED(argv);
    size_t size = (size_t) s_w * s_h;
    if (UNLIKELY(memory_ensure_free(ctx, term_binary_heap_size(size)) != MEMORY_GC_OK)) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    term bin = term_create_uninitialized_binary(size, &ctx->heap, ctx->global);
    if (UNLIKELY(term_is_invalid_term(bin))) {
        RAISE_ERROR(OUT_OF_MEMORY_ATOM);
    }
    uint8_t *out = (uint8_t *) term_binary_data(bin);
    for (int y = 0; y < s_h; y++) {
        const uint8_t *row = &s_fb.data[y * s_fb.pitch];
        for (int x = 0; x < s_w; x++) {
            *out++ = row[x] | 0xC0;
        }
    }
    return bin;
}

static const struct Nif info_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_info };
static const struct Nif render_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_render };
static const struct Nif flush_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_flush };
static const struct Nif pixels_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_pixels };
static const struct Nif text_width_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_text_width };
static const struct Nif text_fit_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_text_fit };
static const struct Nif font_height_nif = { .base.type = NIFFunctionType, .nif_ptr = nif_font_height };

const struct Nif *sandos_display_get_nif(const char *name)
{
    if (strncmp(name, "sandos_display:", 15) != 0) {
        return NULL;
    }
    name += 15;
    if (strcmp(name, "info/0") == 0) {
        return &info_nif;
    }
    if (strcmp(name, "render/1") == 0) {
        return &render_nif;
    }
    if (strcmp(name, "flush/0") == 0) {
        return &flush_nif;
    }
    if (strcmp(name, "pixels/0") == 0) {
        return &pixels_nif;
    }
    if (strcmp(name, "text_width/2") == 0) {
        return &text_width_nif;
    }
    if (strcmp(name, "text_fit/3") == 0) {
        return &text_fit_nif;
    }
    if (strcmp(name, "font_height/1") == 0) {
        return &font_height_nif;
    }
    return NULL;
}

void sandos_display_init(GlobalContext *glb)
{
    s_glb = glb;
    open_extra(s_emoji, sizeof(s_emoji) / sizeof(s_emoji[0]));
    open_extra(s_more, sizeof(s_more) / sizeof(s_more[0]));
    for (size_t i = 0; i < NUM_FONTS; i++) {
        s_fonts[i].ok = open_font(&s_fonts[i]);
        if (!s_fonts[i].ok) {
            printf("sandos_display: cannot read font %.*s\n", (int) s_fonts[i].atom[0], s_fonts[i].atom + 1);
        }
    }

    s_props = pbl_display_get_props(DISPLAY);
    if (s_props->format != PBL_DISPLAY_FORMAT_XRGB2222) {
        printf("sandos_display: only XRGB2222 displays are supported\n");
        return;
    }
    s_w = s_props->width;
    s_h = s_props->height;
    if (pbl_display_get_framebuffer(DISPLAY, &s_fb) != 0) {
        s_fb.pitch = s_w;
        // Kernel heap: the frame is the display's, not the VM's.
        s_fb.data = pbl_zalloc(s_fb.pitch * s_h);
        if (!s_fb.data) {
            printf("sandos_display: no memory for a frame\n");
            return;
        }
    }
    reset_clip();
    splash_start_showing();
    s_flush_listener.handler = flush_handler;
    s_flush_listener.key = &s_flush_listener;
    sys_register_static_listener(glb, &s_flush_listener);
}
