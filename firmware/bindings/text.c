/*
 * Text as a row of glyphs. See text.h.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "text.h"

#define NOTHING 0u
#define JOINER 0x200Du

// NOTHING for bytes that are no UTF-8, such as a character cut off at the end.
static uint32_t utf8_next(const uint8_t **p, const uint8_t *end)
{
    const uint8_t *s = *p;
    uint32_t c = *s++;
    int extra = 0;
    if (c >= 0xF8 || (c >= 0x80 && c < 0xC0)) {
        c = NOTHING;
    } else if (c >= 0xF0) {
        c &= 0x07;
        extra = 3;
    } else if (c >= 0xE0) {
        c &= 0x0F;
        extra = 2;
    } else if (c >= 0xC0) {
        c &= 0x1F;
        extra = 1;
    }
    while (extra > 0 && s < end && (*s & 0xC0) == 0x80) {
        c = (c << 6) | (*s++ & 0x3F);
        extra--;
    }
    *p = s;
    return extra > 0 ? NOTHING : c;
}

static bool in(uint32_t c, uint32_t first, uint32_t last)
{
    return c >= first && c <= last;
}

static bool invisible(uint32_t c)
{
    return c == NOTHING || c == 0xAD || c == 0x034F || c == 0x061C || in(c, 0x200B, 0x200F) || in(c, 0x202A, 0x202E)
        || in(c, 0x2060, 0x206F) || in(c, 0xFE00, 0xFE0F) || c == 0xFEFF || in(c, 0xE0000, 0xE0FFF);
}

// Put onto the character before; without a glyph better left out than a box.
static bool combining(uint32_t c)
{
    return in(c, 0x0300, 0x036F) || in(c, 0x1AB0, 0x1AFF) || in(c, 0x1DC0, 0x1DFF) || in(c, 0x20D0, 0x20FF)
        || in(c, 0xFE20, 0xFE2F);
}

bool text_next(const struct text_font *font, struct text_iter *it, struct pbf_glyph *glyph)
{
    while (it->next < it->end) {
        const uint8_t *at = it->next;
        uint32_t c = utf8_next(&it->next, it->end);
        if (c == JOINER) {
            it->joined = it->emoji;
            continue;
        }
        if (invisible(c) || (it->emoji && in(c, 0x1F3FB, 0x1F3FF))) {
            continue;
        }
        if (it->joined && c >= 0x2190) {
            it->joined = false;
            continue;
        }
        it->joined = false;
        it->at = at;
        if (in(c, 0x1F1E6, 0x1F1FF)) {
            c = c - 0x1F1E6 + 'A'; // a flag is two of them: its country's letters
        }
        it->emoji = false;
        if (pbf_font_find(&font->base, c, glyph) || (font->more && pbf_font_find(font->more, c, glyph))) {
            // Some are emoji too, and may be joined to others.
            it->emoji = c >= 0x2190;
            return true;
        }
        if (font->emoji && pbf_font_find(font->emoji, c, glyph)) {
            it->emoji = true;
            // Made for lines as high as itself: in a higher one, not at its top.
            glyph->top = (int8_t) (glyph->top + (font->base.max_height - font->emoji->max_height) * 3 / 4);
            return true;
        }
        if (!combining(c) && pbf_font_find(&font->base, font->base.wildcard, glyph)) {
            return true;
        }
    }
    return false;
}

int text_width(const struct text_font *font, const uint8_t *s, size_t len)
{
    struct text_iter it = text_begin(s, len);
    struct pbf_glyph g;
    int w = 0;
    while (text_next(font, &it, &g)) {
        w += g.advance;
    }
    return w;
}

size_t text_fit(const struct text_font *font, const uint8_t *s, size_t len, int width)
{
    struct text_iter it = text_begin(s, len);
    struct pbf_glyph g;
    int w = 0;
    while (text_next(font, &it, &g)) {
        w += g.advance;
        if (w > width) {
            return (size_t) (it.at - s);
        }
    }
    return len;
}
