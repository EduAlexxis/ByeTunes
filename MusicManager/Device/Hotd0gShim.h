//
//  Hotd0gShim.h
//  ByeTunes
//
//  hotd0g - A sandbox escape for iOS 15.0 - 27.3 (RC).
//  Copyright (C) 2026 Simon Münch (lostfnm)
//
//  Bridging header for the hotd0g exploit, used by ByeTunes to
//  access /private/var/mobile/Media/iTunes_Control/ directly
//  without a loopback VPN or AFC.
//

#import <Foundation/Foundation.h>

// MARK: - Logging
typedef void (^HDLogger)(NSString *line);
void hd_set_logger(HDLogger log);

// MARK: - Identity
NSDictionary *hd_identity(void);

// MARK: - Connection
/// Connect to com.apple.siri.VoiceShortcuts.xpc.
/// Returns @{ @"ok": @BOOL, ... }.
NSDictionary *hd_connect(void);

// MARK: - Direct filesystem access (after grant)
/// Status (stat + access checks) of a path.
NSDictionary *hd_status(NSString *path);

/// List a directory.
NSDictionary *hd_list(NSString *path);

/// Read up to `maxBytes` from a file at `offset`.
/// Returns @{ @"ok": @BOOL, @"data": NSData, @"size": @(fileSize), ... }.
NSDictionary *hd_read(NSString *path, unsigned long long offset, unsigned long long maxBytes);

// MARK: - Grant via path bookmark
/// Resolve a bookmark for the given path via the voice shortcuts XPC.
/// On success the sandbox extension is consumed and the path becomes accessible.
/// Returns @{ @"ok": @BOOL, @"tokenClass": @"read-write"|@"read", ... }.
NSDictionary *hd_grant(NSString *path);

// MARK: - Grant via PhotosFileProvider path traversal
/// Uses PhotosFileProvider to escape into /private/var/mobile/Media and /Containers.
/// The path is reached by item-level traversal; the returned token covers the resolved directory.
NSDictionary *hd_photos_grant(NSString *path);

// MARK: - Grant via inode (LocalStorage fid=)
/// Uses LocalStorage's fid=<inode> namespace to reach paths that can't be stat'd
/// (sandbox-hidden paths). Builds an inode map via fsgetpath sweep, then resolves.
NSDictionary *hd_fid_grant(NSString *path);

// MARK: - Inode sweep
/// Sweep inodes 1..maxInodes for up to `seconds` seconds, building a map of visible paths.
/// Returns @{ @"tried": @N, @"resolved": @N, @"hidden": @N, @"paths": [...], @"categories": [...] }.
NSDictionary *hd_inode_sweep(unsigned long long maxInodes, double seconds);

// MARK: - Write operations (direct POSIX)
/// Write data to a file at path. Returns the number of bytes written, or -1 on error.
/// The path must be grant-accessible first.
long hd_write(NSString *path, unsigned long long offset, NSData *data);

/// Create a directory (including parents if needed).
BOOL hd_make_directory(NSString *path);

/// Remove a file or empty directory.
BOOL hd_remove(NSString *path);

/// Rename/move a file or directory.
BOOL hd_rename(NSString *from, NSString *to);
