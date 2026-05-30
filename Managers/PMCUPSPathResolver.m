#import "PMCUPSPathResolver.h"

/*
 * Candidate search order for lpadmin.
 *
 * Priority rationale:
 *   1. /usr/sbin, /usr/bin     — standard distro install (Debian, Fedora)
 *   2. /bin                    — legacy / symlinked locations
 *   3. /usr/local/sbin|bin     — manual builds, Homebrew-style prefixes
 *   4. /usr/NextSpace/bin      — NEXTSPACE-specific prefix
 *
 * NSFileManager is used instead of NSTask to avoid spawning a process
 * just for path resolution.
 */

static NSString *PMFindExecutable(NSArray *candidates)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in candidates) {
        if ([fm isExecutableFileAtPath:path]) return path;
    }
    return nil;
}

@implementation PMCUPSPathResolver

+ (NSString *)lpadminPath
{
    return PMFindExecutable(@[
        @"/usr/sbin/lpadmin", @"/usr/bin/lpadmin",
        @"/bin/lpadmin",
        @"/usr/local/sbin/lpadmin", @"/usr/local/bin/lpadmin",
        @"/usr/NextSpace/bin/lpadmin",
    ]);
}

@end
