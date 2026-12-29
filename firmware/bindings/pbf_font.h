/*
 * PebbleOS PBF fonts (docs/reference/formats/font.md in PebbleOS), read in
 * place from flash.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef _SANDOS_PBF_FONT_H_
#define _SANDOS_PBF_FONT_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

struct pbf_font
{
    const uint8_t *data;
    size_t size;
    uint8_t max_height;
    uint8_t codepoint_bytes;
    uint8_t features;
    uint8_t hash_table_size;
    uint16_t wildcard;
    const uint8_t *hash_table;
    const uint8_t *offset_tables;
    const uint8_t *glyph_table;
};

struct pbf_glyph
{
    uint8_t width;
    uint8_t height;
    int8_t left;
    int8_t top;
    int8_t advance;
    /* 1 bpp, rows concatenated, LSB first within 32-bit LE words */
    const uint8_t *bits;
};

/** Parse the header. Returns false for a file this reader cannot draw. */
bool pbf_font_open(struct pbf_font *font, const uint8_t *data, size_t size);

/** Look a codepoint up, falling back to the font's wildcard glyph. */
bool pbf_font_glyph(const struct pbf_font *font, uint32_t codepoint, struct pbf_glyph *glyph);

static inline bool pbf_glyph_pixel(const struct pbf_glyph *g, unsigned x, unsigned y)
{
    unsigned bit = y * g->width + x;
    return (g->bits[bit >> 3] >> (bit & 7)) & 1;
}

#endif
