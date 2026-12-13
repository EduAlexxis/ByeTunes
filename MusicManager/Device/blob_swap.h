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

/// Sandbox extension functions (from the system).
extern int64_t sandbox_extension_consume(const char *token);
extern char *sandbox_extension_issue_file(const char *extension_class, const char *path, uint32_t flags);

/// Set the carrier bookmark data. Must be valid bookmark data from
/// [url bookmarkDataWithOptions:...]. Called once before bs_grant.
void bs_set_carrier(NSData *bookmark);

/// Create a synthetic carrier bookmark automatically (no user interaction needed).
/// The generated bookmark contains a valid fp: identifier with a unique blob
/// and domain UUID, sufficient for bs_grant to work. Saves to storage if save=true.
/// Returns the generated bookmark data.
NSData *bs_make_carrier(void);

/// Grant access to a target path under /private/var/mobile/Containers
/// or /private/var/mobile/Media by forging a PhotosFileProvider bookmark
/// and resolving it through the VoiceShortcuts XPC service.
/// After calling, the path becomes directly accessible via POSIX calls.
void bs_grant(const char *target);
