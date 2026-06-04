/*
   Project: PrintManager
   Module:  PMCUPSPathResolver
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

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
