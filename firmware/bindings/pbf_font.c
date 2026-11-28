/*
 * PebbleOS PBF fonts, read in place.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include "pbf_font.h"

#include <string.h>

#define FEATURE_OFFSET_16 (1 << 0)
#define FEATURE_RLE4 (1 << 1)
#define FEATURE_COLOR (1 << 2)

static inline uint16_t rd16(const uint8_t *p)
{
    return (uint16_t) (p[0] | (p[1] << 8));
}

static inline uint32_t rd32(const uint8_t *p)
{
    return (uint32_t) p[0] | ((uint32_t) p[1] << 8) | ((uint32_t) p[2] << 16) | ((uint32_t) p[3] << 24);
}

bool pbf_font_open(struct pbf_font *font, const uint8_t *data, size_t size)
{
    memset(font, 0, sizeof(*font));
    if (size < 10 || data[0] != 3) {
        return false; // versions 1 and 2 are not used by any system font
    }
    font->data = data;
    font->size = size;
    font->max_height = data[1];
    font->wildcard = rd16(data + 4);
    font->hash_table_size = data[6];
    font->codepoint_bytes = data[7];
    uint8_t header_size = data[8];
    font->features = data[9];
    if (font->features & (FEATURE_RLE4 | FEATURE_COLOR)) {
        return false;
    }
    uint16_t glyphs = rd16(data + 2);
    unsigned offset_bytes = (font->features & FEATURE_OFFSET_16) ? 2 : 4;
    font->hash_table = data + header_size;
    font->offset_tables = font->hash_table + 4 * font->hash_table_size;
    font->glyph_table = font->offset_tables + (size_t) glyphs * (font->codepoint_bytes + offset_bytes);
    return font->glyph_table < data + size;
}

static bool lookup(const struct pbf_font *font, uint32_t cp, struct pbf_glyph *glyph)
{
    const uint8_t *bucket = font->hash_table + 4 * (cp % font->hash_table_size);
    uint8_t count = bucket[1];
    const uint8_t *entry = font->offset_tables + rd16(bucket + 2);
    unsigned cpb = font->codepoint_bytes;
    unsigned ob = (font->features & FEATURE_OFFSET_16) ? 2 : 4;
    for (unsigned i = 0; i < count; i++, entry += cpb + ob) {
        uint32_t c = cpb == 2 ? rd16(entry) : rd32(entry);
        if (c != cp) {
            continue;
        }
        uint32_t off = ob == 2 ? rd16(entry + cpb) : rd32(entry + cpb);
        if (off == 0) {
            return false;
        }
        const uint8_t *g = font->glyph_table + off;
        glyph->width = g[0];
        glyph->height = g[1];
        glyph->left = (int8_t) g[2];
        glyph->top = (int8_t) g[3];
        glyph->advance = (int8_t) g[4];
        glyph->bits = g + 5;
        return true;
    }
    return false;
}

bool pbf_font_glyph(const struct pbf_font *font, uint32_t codepoint, struct pbf_glyph *glyph)
{
    return lookup(font, codepoint, glyph) || lookup(font, font->wildcard, glyph);
}
