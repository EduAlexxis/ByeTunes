//
//  bookmark.m
//  ByeTunes
//
//  Bookmark binary format manipulation for the blobswap exploit.
//  Ported from blobswap (https://github.com/rooootdev/blobswap) by roooot.
//

#include <stdlib.h>
#include <string.h>

#import "bookmark.h"

typedef struct {
    uint8_t *bytes;
    size_t len;
    size_t capacity;
} buf;

typedef struct {
    uint32_t key;
    uint32_t off;
} entry;

typedef struct {
    uint32_t id;
    entry *entries;
    size_t count;
} table;

typedef struct {
    uint32_t old_off;
    uint32_t new_off;
} memo;

static bool ensure_capacity(buf *buf, size_t extra) {
    if (extra <= buf->capacity - buf->len) return true;
    size_t needed = buf->len + extra;
    size_t capacity = buf->capacity ? buf->capacity : 256;
    while (capacity < needed) {
        if (capacity > SIZE_MAX / 2) return false;
        capacity *= 2;
    }
    uint8_t *bytes = realloc(buf->bytes, capacity);
    if (!bytes) return false;
    buf->bytes = bytes;
    buf->capacity = capacity;
    return true;
}

static bool append_bytes(buf *buf, const void *bytes, size_t len) {
    if (!ensure_capacity(buf, len)) return false;
    memcpy(buf->bytes + buf->len, bytes, len);
    buf->len += len;
    return true;
}

static bool append_u32(buf *buf, uint32_t val) {
    uint8_t bytes[4] = {
        (uint8_t)val, (uint8_t)(val >> 8),
        (uint8_t)(val >> 16), (uint8_t)(val >> 24)
    };
    return append_bytes(buf, bytes, sizeof(bytes));
}

static bool align4(buf *buf) {
    uint8_t zero = 0;
    while (buf->len & 3) {
        if (!append_bytes(buf, &zero, 1)) return false;
    }
    return true;
}

static uint32_t read32(const uint8_t *bytes, size_t len, size_t off, bool *ok) {
    if (off > len || len - off < 4) { *ok = false; return 0; }
    return (uint32_t)bytes[off] |
           ((uint32_t)bytes[off + 1] << 8) |
           ((uint32_t)bytes[off + 2] << 16) |
           ((uint32_t)bytes[off + 3] << 24);
}

static bool append_record(buf *body, uint32_t type, const uint8_t *bytes, uint32_t len, uint32_t *out_off) {
    if (!align4(body) || body->len > UINT32_MAX) return false;
    *out_off = (uint32_t)body->len;
    return append_u32(body, len) && append_u32(body, type) &&
           append_bytes(body, bytes, len) && align4(body);
}

static bool memo_lookup(const memo *memo, size_t count, uint32_t old_off, uint32_t *new_off) {
    for (size_t i = 0; i < count; i++) {
        if (memo[i].old_off == old_off) { *new_off = memo[i].new_off; return true; }
    }
    return false;
}

static bool memo_add(memo **map, size_t *count, size_t *capacity, uint32_t old_off, uint32_t new_off) {
    if (*count == *capacity) {
        size_t next = *capacity ? *capacity * 2 : 32;
        memo *grown = realloc(*map, next * sizeof(**map));
        if (!grown) return false;
        *map = grown;
        *capacity = next;
    }
    (*map)[*count] = (memo){ old_off, new_off };
    (*count)++;
    return true;
}

static bool copy_record(const uint8_t *source, size_t source_len, uint32_t header, uint32_t old_off,
                        buf *body, memo **memo, size_t *memo_c, size_t *memo_capacity,
                        uint32_t replacement_off, const uint8_t *replacement,
                        uint32_t replacement_len, uint32_t *new_off, unsigned depth) {
    if (depth > 64) return false;
    if (old_off == replacement_off) return append_record(body, 0x0101, replacement, replacement_len, new_off);
    if (memo_lookup(*memo, *memo_c, old_off, new_off)) return true;

    size_t base = (size_t)header + old_off;
    bool ok = true;
    uint32_t len = read32(source, source_len, base, &ok);
    uint32_t type = read32(source, source_len, base + 4, &ok);
    if (!ok || base > source_len || source_len - base < 8 || len > source_len - base - 8) return false;

    buf children = { 0 };
    if (type == 0x0601) {
        for (uint32_t i = 0; i + 4 <= len; i += 4) {
            uint32_t child = read32(source, source_len, base + 8 + i, &ok);
            uint32_t copied = 0;
            if (!ok || !copy_record(source, source_len, header, child, body, memo, memo_c, memo_capacity,
                                     replacement_off, replacement, replacement_len, &copied, depth + 1) ||
                !append_u32(&children, copied)) {
                free(children.bytes);
                return false;
            }
        }
        ok = append_record(body, type, children.bytes, (uint32_t)children.len, new_off);
        free(children.bytes);
        if (!ok) return false;
    } else if (!append_record(body, type, source + base + 8, len, new_off)) {
        return false;
    }
    return memo_add(memo, memo_c, memo_capacity, old_off, *new_off);
}

static void free_tables(table *tables, size_t count) {
    if (!tables) return;
    for (size_t i = 0; i < count; i++) free(tables[i].entries);
    free(tables);
}

bool bm_replace_fpid(const uint8_t *source, size_t source_len, const char *fpid,
                     uint8_t **out_bm, size_t *out_len) {
    if (!source || !fpid || !out_bm || !out_len || source_len < 16) return false;
    *out_bm = NULL;
    *out_len = 0;

    bool ok = true;
    uint32_t header = read32(source, source_len, 12, &ok);
    if (!ok || header < 16 || header > source_len) return false;

    uint32_t toc = read32(source, source_len, header, &ok);
    table *tables = NULL;
    size_t table_c = 0;
    uint32_t replacement_off = UINT32_MAX;

    while (toc && ok && table_c < 8) {
        size_t base = (size_t)header + toc;
        uint32_t id = read32(source, source_len, base + 8, &ok);
        uint32_t next = read32(source, source_len, base + 12, &ok);
        uint32_t count = read32(source, source_len, base + 16, &ok);
        if (!ok || count > 256 || base > source_len || source_len - base < 20 + (size_t)count * 12) {
            free_tables(tables, table_c);
            return false;
        }
        table *grown = realloc(tables, (table_c + 1) * sizeof(*tables));
        if (!grown) { free_tables(tables, table_c); return false; }
        tables = grown;
        tables[table_c] = (table){ .id = id, .count = count, .entries = calloc(count, sizeof(entry)) };
        if (count && !tables[table_c].entries) { free_tables(tables, table_c + 1); return false; }
        for (uint32_t i = 0; i < count; i++) {
            size_t entry = base + 20 + (size_t)i * 12;
            tables[table_c].entries[i].key = read32(source, source_len, entry, &ok);
            tables[table_c].entries[i].off = read32(source, source_len, entry + 4, &ok);
            if (tables[table_c].entries[i].key == 0x2070) replacement_off = tables[table_c].entries[i].off;
        }
        table_c++;
        toc = next;
    }
    if (!ok || !table_c || replacement_off == UINT32_MAX) { free_tables(tables, table_c); return false; }

    buf body = { 0 };
    if (!append_u32(&body, 0)) { free_tables(tables, table_c); return false; }

    memo *memo = NULL;
    size_t memo_c = 0, memo_capacity = 0;
    const uint8_t *replacement = (const uint8_t *)fpid;
    uint32_t replacement_len = (uint32_t)strlen(fpid);

    entry **rewritten = calloc(table_c, sizeof(*rewritten));
    if (!rewritten) { free(memo); free(body.bytes); free_tables(tables, table_c); return false; }

    for (size_t t = 0; t < table_c; t++) {
        rewritten[t] = calloc(tables[t].count, sizeof(entry));
        if (tables[t].count && !rewritten[t]) goto fail;
        for (size_t i = 0; i < tables[t].count; i++) {
            rewritten[t][i].key = tables[t].entries[i].key;
            if (!copy_record(source, source_len, header, tables[t].entries[i].off, &body,
                             &memo, &memo_c, &memo_capacity, replacement_off,
                             replacement, replacement_len, &rewritten[t][i].off, 0))
                goto fail;
        }
    }

    {
        size_t *toc_offs = calloc(table_c, sizeof(*toc_offs));
        if (!toc_offs) goto fail;
        for (size_t t = 0; t < table_c; t++) {
            if (!align4(&body)) { free(toc_offs); goto fail; }
            toc_offs[t] = body.len;
            if (!append_u32(&body, (uint32_t)(12 + tables[t].count * 12)) ||
                !append_u32(&body, 0xfffffffe) ||
                !append_u32(&body, tables[t].id) ||
                !append_u32(&body, 0) ||
                !append_u32(&body, (uint32_t)tables[t].count)) {
                free(toc_offs); goto fail;
            }
            for (size_t i = 0; i < tables[t].count; i++) {
                if (!append_u32(&body, rewritten[t][i].key) ||
                    !append_u32(&body, rewritten[t][i].off) ||
                    !append_u32(&body, 0)) {
                    free(toc_offs); goto fail;
                }
            }
        }
        for (size_t t = 0; t + 1 < table_c; t++) {
            uint32_t next = (uint32_t)toc_offs[t + 1];
            body.bytes[toc_offs[t] + 12] = (uint8_t)next;
            body.bytes[toc_offs[t] + 13] = (uint8_t)(next >> 8);
            body.bytes[toc_offs[t] + 14] = (uint8_t)(next >> 16);
            body.bytes[toc_offs[t] + 15] = (uint8_t)(next >> 24);
        }
        uint32_t first = (uint32_t)toc_offs[0];
        body.bytes[0] = (uint8_t)first; body.bytes[1] = (uint8_t)(first >> 8);
        body.bytes[2] = (uint8_t)(first >> 16); body.bytes[3] = (uint8_t)(first >> 24);
        free(toc_offs);
    }

    if (header > SIZE_MAX - body.len) goto fail;
    *out_len = header + body.len;
    *out_bm = malloc(*out_len);
    if (!*out_bm) goto fail;
    memcpy(*out_bm, source, header);
    memcpy(*out_bm + header, body.bytes, body.len);

    uint32_t total = (uint32_t)*out_len;
    (*out_bm)[4] = (uint8_t)total;
    (*out_bm)[5] = (uint8_t)(total >> 8);
    (*out_bm)[6] = (uint8_t)(total >> 16);
    (*out_bm)[7] = (uint8_t)(total >> 24);

    for (size_t t = 0; t < table_c; t++) free(rewritten[t]);
    free(rewritten); free(memo); free(body.bytes); free_tables(tables, table_c);
    return true;

fail:
    if (*out_bm) { free(*out_bm); *out_bm = NULL; }
    for (size_t t = 0; t < table_c; t++) free(rewritten[t]);
    free(rewritten); free(memo); free(body.bytes); free_tables(tables, table_c);
    return false;
}
