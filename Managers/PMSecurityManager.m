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
#import "../Helpers/printmanagerd/PMDaemonProtocol.h"

#include <grp.h>
#include <pwd.h>
#include <unistd.h>

@implementation PMSecurityManager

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
    return [self currentUserIsAdministrator];
}

- (NSString *)securityStatusSummary
{
    NSMutableString *text = [NSMutableString string];
    BOOL isAdmin = [self currentUserIsAdministrator];

    [text appendFormat:NSLocalizedString(
            @"Service: printmanagerd (Unix domain socket)\nSocket: %s\nUser: %@\n",
            @"Security status, first lines"),
        PM_DAEMON_SOCKET_PATH, NSUserName()];
    [text appendFormat:@"lpadmin: %@\n\n", isAdmin
        ? NSLocalizedString(@"yes (authorised)", @"Security status, in lpadmin")
        : NSLocalizedString(@"no", @"Security status, not in lpadmin")];

    if (isAdmin) {
        [text appendString:NSLocalizedString(
            @"Ready: printers can be created, modified and deleted. The operations go "
            @"to printmanagerd, which checks that the caller is in lpadmin and "
            @"validates every request before performing it as root.\n",
            @"Security status, ready")];
    } else {
        [text appendString:NSLocalizedString(
            @"Not ready: this user is not in the lpadmin group, so it cannot "
            @"administer printers. Add it, log out and log in again:\n\n",
            @"Security status, not ready")];
        [text appendFormat:@"   %s %@\n", PM_ADD_USER_COMMAND, NSUserName()];
    }
    return text;
}

@end
