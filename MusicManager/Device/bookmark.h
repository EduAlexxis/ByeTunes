//
//  bookmark.h
//  ByeTunes
//
//  Bookmark binary format manipulation for the blobswap exploit.
//  Ported from blobswap (https://github.com/rooootdev/blobswap) by roooot.
//

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// Replace the fp: identifier (record key 0x2070) in a bookmark's TOC tree.
/// @param bm Source bookmark bytes
/// @param bm_len Source bookmark length
/// @param fpid The new fp:/blob/provider/domain/item string
/// @param out_bm Receives newly allocated forged bookmark (caller must free)
/// @param out_len Receives forged bookmark length
/// @return true on success
bool bm_replace_fpid(const uint8_t *bm, size_t bm_len, const char *fpid, uint8_t **out_bm, size_t *out_len);
