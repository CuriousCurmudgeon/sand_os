/*
 * Text as a row of glyphs. A character comes from the font asked for, else
 * from the one that has more letters, else from the emoji.
 *
 * What cannot be seen gives none: joiners, variation selectors, marks of the
 * writing direction. Of an emoji joined from several, the first is shown,
 * without its skin colour. A flag shows as the letters of its country.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_TEXT_H_
#define _SANDOS_TEXT_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "pbf_font.h"

struct text_font
{
    struct pbf_font base;
    /* Either may be NULL. */
    const struct pbf_font *more;
    const struct pbf_font *emoji;
};

struct text_iter
{
    const uint8_t *next;
    const uint8_t *end;
    /* Where the character of the latest glyph starts. */
    const uint8_t *at;
    bool emoji;
    bool joined;
};

static inline struct text_iter text_begin(const uint8_t *s, size_t len)
{
    return (struct text_iter) { .next = s, .end = s + len, .at = s };
}

/** The next glyph, its `top` from the top of the line. False at the end. */
bool text_next(const struct text_font *font, struct text_iter *it, struct pbf_glyph *glyph);

/** In pixels. */
int text_width(const struct text_font *font, const uint8_t *s, size_t len);

/** How many bytes of it fit `width` pixels. Ends between characters. */
size_t text_fit(const struct text_font *font, const uint8_t *s, size_t len, int width);

#endif
