#import <Foundation/Foundation.h>

extern int64_t sandbox_extension_consume(const char *token);
extern char *sandbox_extension_issue_file(const char *extension_class, const char *path, uint32_t flags);

void bs_set_carrier(NSData *bookmark);

void bs_grant(const char *target);

BOOL bs_connection_interrupted(void);
