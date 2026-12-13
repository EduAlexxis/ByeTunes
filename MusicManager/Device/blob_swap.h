//
//  blob_swap.h
//  ByeTunes
//
//  iOS 17.0-27.3 sandbox escape via PhotosFileProvider path traversal.
//  Ported from blobswap (https://github.com/rooootdev/blobswap) by roooot.
//
//  Uses a carrier bookmark (any bookmark data from a file URL) to forge
//  the fp:/blob/provider/domain/item identifier, swapping the provider
//  to com.apple.mobileslideshow.PhotosFileProvider with a path-traversal
//  item string that escapes into /private/var/mobile/{Containers,Media}.
//

#import <Foundation/Foundation.h>

/// Set the carrier bookmark data. Must be valid bookmark data from
/// [url bookmarkDataWithOptions:...]. Called once before bs_grant.
void bs_set_carrier(NSData *bookmark);

/// Grant access to a target path under /private/var/mobile/Containers
/// or /private/var/mobile/Media by forging a PhotosFileProvider bookmark
/// and resolving it through the VoiceShortcuts XPC service.
/// After calling, the path becomes directly accessible via POSIX calls.
void bs_grant(const char *target);
