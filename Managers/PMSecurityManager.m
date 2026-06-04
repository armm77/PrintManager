/*
   Project: PrintManager
   Module:  PMSecurityManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMSecurityManager.h"
#import "../Models/PMMemory.h"

#include <grp.h>
#include <pwd.h>
#include <unistd.h>

@implementation PMSecurityManager

- (instancetype)init
{
    self = [super init];
    return self;
}

- (BOOL)currentUserIsAdministrator
{
    /* Recomputes on every call — no static cache. getgrnam_r + getpwuid_r
     * (< 2 ms) must reflect real-time group membership: a cached result
     * would be wrong if the user is added to or removed from lpadmin while
     * the app is running (common in managed environments). */
    NSArray *adminGroups = @[@"lpadmin", @"_lpadmin"];
    NSString *userName   = NSUserName();
    uid_t uid = getuid();

    for (NSString *groupName in adminGroups) {
        /* Reentrant variants: getgrnam/getpwuid use shared static buffers
         * that other threads can clobber. */
        struct group  grpBuf;
        struct group *grp = NULL;
        char          buf[4096];
        if (getgrnam_r([groupName UTF8String], &grpBuf, buf, sizeof(buf), &grp) != 0
                || !grp) continue;

        for (int i = 0; grp->gr_mem[i] != NULL; i++) {
            if ([[NSString stringWithUTF8String:grp->gr_mem[i]]
                    isEqualToString:userName])
                return YES;
        }

        struct passwd  pwBuf;
        struct passwd *pw = NULL;
        char           pwb[4096];
        if (getpwuid_r(uid, &pwBuf, pwb, sizeof(pwb), &pw) == 0
                && pw && (gid_t)grp->gr_gid == pw->pw_gid)
            return YES;
    }
    return NO;
}

- (BOOL)currentUserCanAdministerPrinters
{
    return [self writeOperationsEnabled] && [self currentUserIsAdministrator];
}

- (BOOL)writeOperationsEnabled
{
    /* The printmanagerd daemon is the privileged write backend. */
    return YES;
}

- (NSString *)securityStatusSummary
{
    NSMutableString *text = [NSMutableString string];
    BOOL isAdmin = [self currentUserIsAdministrator];

    [text appendString:@"PrintManager security status\n"];
    [text appendString:@"============================\n\n"];
    [text appendString:@"Backend : printmanagerd (Unix domain socket)\n"];
    [text appendFormat:@"Socket  : %s\n", "/run/printmanager/cups.sock"];
    [text appendFormat:@"User    : %@\n", NSUserName()];
    [text appendFormat:@"lpadmin : %@\n\n", isAdmin ? @"yes (authorised)" : @"no"];

    if (isAdmin) {
        [text appendString:@"Ready: create, modify, delete and configure printers are\n"];
        [text appendString:@"available. Operations are dispatched to printmanagerd, which\n"];
        [text appendString:@"authenticates the caller (lpadmin via SO_PEERCRED) and validates\n"];
        [text appendString:@"every request before performing it as root.\n"];
    } else {
        [text appendString:@"Not ready: this user is not in the lpadmin group, so it cannot\n"];
        [text appendString:@"administer printers. Add it and re-login:\n\n"];
        [text appendFormat:@"   sudo usermod -aG lpadmin %@\n", NSUserName()];
    }
    return text;
}

@end
