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

- (NSString *)privilegeStatusSummary
{
    NSMutableString *text = [NSMutableString string];
    [text appendString:@"PrintManager privilege status\n"];
    [text appendString:@"=============================\n\n"];
    [text appendString:@"Backend: printmanagerd (Unix domain socket)\n"];
    [text appendFormat:@"Socket:  %s\n\n", "/run/printmanager/cups.sock"];

    BOOL isAdmin = [self currentUserIsAdministrator];
    [text appendFormat:@"Current user: %@\n", NSUserName()];
    [text appendFormat:@"lpadmin member: %@\n", isAdmin ? @"yes" : @"no"];

    if (!isAdmin) {
        [text appendString:@"\nThis user is not in the lpadmin group, so it cannot\n"];
        [text appendString:@"administer printers. Add it with:\n\n"];
        [text appendFormat:@"   sudo usermod -aG lpadmin %@\n", NSUserName()];
        [text appendString:@"   (then log out and back in)\n"];
    } else {
        [text appendString:@"\nThis user can administer printers through the daemon.\n"];
    }
    return text;
}

- (NSString *)controlledTestingReadinessSummary
{
    NSMutableString *text = [NSMutableString string];
    [text appendString:@"Administrative operations readiness\n"];
    [text appendString:@"===================================\n\n"];

    BOOL isAdmin = [self currentUserIsAdministrator];
    [text appendFormat:@"Privileged backend : printmanagerd (socket)\n"];
    [text appendFormat:@"lpadmin membership : %@\n", isAdmin ? @"OK" : @"MISSING"];
    [text appendString:@"\n"];

    if (isAdmin)
        [text appendString:@"Ready: create, modify, delete and configure printers are available.\n"];
    else
        [text appendFormat:@"Not ready: add this user to lpadmin (sudo usermod -aG lpadmin %@) and re-login.\n",
            NSUserName()];

    return text;
}

@end
