/*
   Project: PrintManager
   Module:  PMDaemonServer
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMDaemonServer.m */

/* _GNU_SOURCE is required on Linux for SO_PEERCRED / struct ucred.
 * Must be defined before any system header is included. */
#ifndef _GNU_SOURCE
#  define _GNU_SOURCE
#endif

#import "PMDaemonServer.h"
#import "PMDaemonDispatcher.h"
#import "PMDaemonProtocol.h"

#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <grp.h>
#include <pwd.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <syslog.h>
#include <fcntl.h>

#include <time.h>

/* ── Helpers ──────────────────────────────────────────────────────── */

/** Asks the kernel who is at the other end of the socket. Linux gives it
 *  with SO_PEERCRED; the BSDs and macOS with getpeereid(), which does not
 *  report the pid (it stays at -1, and is only used for logging). */
static BOOL peerCredentials(int fd, uid_t *uid, pid_t *pid)
{
    *pid = -1;
#if defined(__linux__)
    struct ucred cred;
    socklen_t    credLen = sizeof(cred);
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &credLen) != 0) return NO;
    *uid = cred.uid;
    *pid = cred.pid;
    return YES;
#else
    gid_t gid;
    return getpeereid(fd, uid, &gid) == 0;
#endif
}

/** Request fields as they may be logged: a client can send any JSON type,
 *  and a newline in a name would forge a log line. */
static const char *logField(id value)
{
    if (value == nil) return "(none)";
    if (![value isKindOfClass:[NSString class]]
        || [value rangeOfCharacterFromSet:
               [NSCharacterSet controlCharacterSet]].location != NSNotFound)
        return "(invalid)";
    return [value UTF8String] ?: "(invalid)";
}

static time_t monotonicSeconds(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec;
}

/** Returns the GID of group 'lpadmin' (or -1 if not found). */
static gid_t lpadminGID(void)
{
    struct group  grpBuf;
    struct group *grp   = NULL;
    char          buf[4096];
    if (getgrnam_r("lpadmin", &grpBuf, buf, sizeof(buf), &grp) == 0 && grp)
        return grp->gr_gid;
    /* Some distros use _lpadmin */
    if (getgrnam_r("_lpadmin", &grpBuf, buf, sizeof(buf), &grp) == 0 && grp)
        return grp->gr_gid;
    return (gid_t)-1;
}

/** Returns YES if uid belongs to gid (primary or supplementary). */
static BOOL uidInGroup(uid_t uid, gid_t gid)
{
    struct passwd  pwBuf;
    struct passwd *pw   = NULL;
    char           buf[4096];
    if (getpwuid_r(uid, &pwBuf, buf, sizeof(buf), &pw) != 0 || !pw)
        return NO;
    if (pw->pw_gid == gid) return YES;

    /* Check supplementary groups. Only lpadmin/_lpadmin are authorised;
     * the gid passed in is already lpadmin's (from lpadminGID), so this
     * loop confirms membership via the group's member list. */
    struct group  grpBuf;
    struct group *grp   = NULL;
    char          gbuf[4096];
    for (const char *grpNames[] = {"lpadmin", "_lpadmin", NULL},
         **g = grpNames; *g; g++) {
        if (getgrnam_r(*g, &grpBuf, gbuf, sizeof(gbuf), &grp) == 0 && grp
                && grp->gr_gid == gid) {
            for (int i = 0; grp->gr_mem[i]; i++) {
                if (strcmp(grp->gr_mem[i], pw->pw_name) == 0) return YES;
            }
        }
    }
    return NO;
}

/* ── PMDaemonServer ──────────────────────────────────────────────── */

@implementation PMDaemonServer
{
    int          _listenFd;
    PMDaemonDispatcher *_dispatcher;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _listenFd   = -1;
        _dispatcher = [[PMDaemonDispatcher alloc] init];
    }
    return self;
}

- (BOOL)startWithError:(NSError **)error
{
    /* Ensure the runtime directory exists.
     * systemd creates /run/printmanager/ via RuntimeDirectory= before ExecStart,
     * so createDirectoryAtPath: may fail with EEXIST — that is not an error. */
    NSString *socketDir = [@PM_DAEMON_SOCKET_PATH stringByDeletingLastPathComponent];
    NSFileManager *fm   = [NSFileManager defaultManager];
    NSError *dirError   = nil;
    BOOL dirOK = [fm createDirectoryAtPath:socketDir
               withIntermediateDirectories:YES
                                attributes:nil
                                     error:&dirError];
    if (!dirOK) {
        /* EEXIST (directory already exists) is fine — systemd pre-created it. */
        BOOL alreadyExists = ([dirError.domain isEqualToString:NSPOSIXErrorDomain]
                              && dirError.code == EEXIST)
                          || [fm fileExistsAtPath:socketDir];
        if (!alreadyExists) {
            syslog(LOG_ERR, "cannot create socket directory %s: %s",
                   [socketDir UTF8String],
                   [[dirError localizedDescription] UTF8String]);
            if (error) *error = dirError;
            return NO;
        }
    }

    /* Remove stale socket file if present */
    unlink(PM_DAEMON_SOCKET_PATH);

    /* SOCK_CLOEXEC: the listening socket must not leak into any process the
     * daemon might exec. Set close-on-exec atomically at creation. */
    _listenFd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (_listenFd < 0) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain
                                                code:errno
                                            userInfo:@{ NSLocalizedDescriptionKey:
                                                [NSString stringWithFormat:
                                                    @"socket() failed: %s", strerror(errno)] }];
        return NO;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, PM_DAEMON_SOCKET_PATH, sizeof(addr.sun_path) - 1);

    /* The socket is born closed to everyone but root, so nobody can connect
     * before its group and mode are set below. */
    mode_t oldMask = umask(0177);
    int    bindRC  = bind(_listenFd, (struct sockaddr *)&addr, sizeof(addr));
    int    bindErr = errno;
    umask(oldMask);

    if (bindRC < 0) {
        int e = bindErr;
        close(_listenFd); _listenFd = -1;
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain
                                                code:e
                                            userInfo:@{ NSLocalizedDescriptionKey:
                                                [NSString stringWithFormat:
                                                    @"bind() failed on %s: %s",
                                                    PM_DAEMON_SOCKET_PATH, strerror(e)] }];
        return NO;
    }

    /* Set ownership root:lpadmin and mode 0660 so only lpadmin members connect.
     * Without that group the socket stays as root's alone. */
    gid_t gid = lpadminGID();
    if (gid == (gid_t)-1) {
        syslog(LOG_WARNING,
               "group lpadmin does not exist: only root can use printmanagerd");
    } else if (chown(PM_DAEMON_SOCKET_PATH, 0, gid) != 0
               || chmod(PM_DAEMON_SOCKET_PATH, PM_DAEMON_SOCKET_MODE) != 0) {
        int e = errno;
        unlink(PM_DAEMON_SOCKET_PATH);
        close(_listenFd); _listenFd = -1;
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain
                                                code:e
                                            userInfo:@{ NSLocalizedDescriptionKey:
                                                [NSString stringWithFormat:
                                                    @"cannot set the permissions of %s: %s",
                                                    PM_DAEMON_SOCKET_PATH, strerror(e)] }];
        return NO;
    }

    if (listen(_listenFd, 8) < 0) {
        int e = errno;
        unlink(PM_DAEMON_SOCKET_PATH);
        close(_listenFd); _listenFd = -1;
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain
                                                code:e
                                            userInfo:@{ NSLocalizedDescriptionKey:
                                                [NSString stringWithFormat:
                                                    @"listen() failed: %s", strerror(e)] }];
        return NO;
    }

    return YES;
}

- (void)acceptOne
{
    if (_listenFd < 0) return;

    struct sockaddr_un clientAddr;
    socklen_t clientLen = sizeof(clientAddr);
    /* accept4 + SOCK_CLOEXEC: set close-on-exec atomically on the accepted
     * connection as well, so it cannot leak across a later exec. */
    int connFd = accept4(_listenFd, (struct sockaddr *)&clientAddr, &clientLen,
                         SOCK_CLOEXEC);

    if (connFd < 0) {
        if (errno == EINTR) return;  /* signal received — let caller check g_running */
        syslog(LOG_ERR, "accept4() error: %s", strerror(errno));
        return;
    }

    @autoreleasepool {
        /* One bad request must not take the daemon down with it. */
        @try {
            [self handleConnection:connFd];
        }
        @catch (NSException *e) {
            syslog(LOG_ERR, "exception while handling a request: %s: %s",
                   [[e name] UTF8String], [[e reason] UTF8String]);
            [self writeErrorResponse:connFd message:@"Internal error" code:0];
        }
    }
    close(connFd);
}

- (void)handleConnection:(int)connFd
{
    /* Never wait forever for a client, either to read or to write. */
    struct timeval tv = { .tv_sec = PM_DAEMON_RECV_TIMEOUT_SECS, .tv_usec = 0 };
    setsockopt(connFd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(connFd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    /* ── 1. Verify the caller with the kernel's credentials ──────── */
    uid_t callerUID = (uid_t)-1;
    pid_t callerPID = -1;

    if (!peerCredentials(connFd, &callerUID, &callerPID)) {
        syslog(LOG_WARNING, "cannot get the peer credentials: %s", strerror(errno));
        /* Fail closed: if we can't verify, reject. */
        [self writeErrorResponse:connFd
                         message:@"Cannot verify caller credentials"
                            code:0];
        return;
    }

    /* Allow root (uid 0) unconditionally; others must be in lpadmin, so
     * without that group there is nobody else to allow. */
    gid_t adminGID = lpadminGID();
    if (callerUID != 0
        && (adminGID == (gid_t)-1 || !uidInGroup(callerUID, adminGID))) {
        syslog(LOG_WARNING,
               "rejected connection from uid=%d pid=%d (not in lpadmin)",
               (int)callerUID, (int)callerPID);
        [self writeErrorResponse:connFd
                         message:@"Unauthorized: caller is not a member of lpadmin"
                            code:0];
        return;
    }

    /* ── 2. Read newline-delimited request ──────────────────────── */
    NSMutableData *buffer = [NSMutableData dataWithCapacity:4096];
    char chunk[4096];
    ssize_t n;
    BOOL foundNewline = NO;

    /* SO_RCVTIMEO limits each recv(); the deadline limits all of them, as
     * a client sending a byte now and then would hold up everyone else. */
    time_t deadline = monotonicSeconds() + PM_DAEMON_RECV_TIMEOUT_SECS;

    while ([buffer length] < PM_DAEMON_MAX_REQUEST_BYTES
           && monotonicSeconds() <= deadline) {
        n = recv(connFd, chunk, sizeof(chunk), 0);
        if (n <= 0) break;
        [buffer appendBytes:chunk length:(NSUInteger)n];
        if (memchr(chunk, '\n', (size_t)n)) { foundNewline = YES; break; }
    }

    if (!foundNewline || [buffer length] == 0) {
        syslog(LOG_WARNING, "empty or malformed request from uid=%d pid=%d",
               (int)callerUID, (int)callerPID);
        [self writeErrorResponse:connFd message:@"Empty or malformed request" code:0];
        return;
    }

    /* ── 3. Parse JSON ──────────────────────────────────────────── */
    NSError *jsonError = nil;
    NSDictionary *request = [NSJSONSerialization
                             JSONObjectWithData:buffer
                                       options:0
                                         error:&jsonError];
    if (![request isKindOfClass:[NSDictionary class]]) {
        syslog(LOG_WARNING, "JSON parse error from uid=%d: %s",
               (int)callerUID, [[jsonError localizedDescription] UTF8String]);
        [self writeErrorResponse:connFd message:@"Invalid JSON request" code:0];
        return;
    }

    /* ── 4. Version check ───────────────────────────────────────── */
    id version = [request objectForKey:@PMDaemonKeyVersion];
    if (![version isKindOfClass:[NSString class]]
        || ![version isEqualToString:@PM_DAEMON_PROTOCOL_VERSION]) {
        NSString *msg = [NSString stringWithFormat:
            @"Protocol version mismatch: daemon requires %s, got %@",
            PM_DAEMON_PROTOCOL_VERSION, version ?: @"(none)"];
        [self writeErrorResponse:connFd message:msg code:0];
        return;
    }

    /* ── 5. Dispatch (the dispatcher validates the request first) ── */
    syslog(LOG_INFO, "request from uid=%d pid=%d: action=%s printer=%s",
           (int)callerUID, (int)callerPID,
           logField([request objectForKey:@PMDaemonKeyAction]),
           logField([request objectForKey:@PMDaemonKeyPrinter]));

    NSDictionary *response = [_dispatcher dispatchRequest:request
                                                callerUID:callerUID];

    /* ── 6. Write response ─────────────────────────────────────── */
    [self writeResponse:response toFd:connFd];
}

/* ── Response writers ──────────────────────────────────────────── */

/* write(2) may return fewer bytes than requested (short write) on a
 * socket once the send buffer fills — a large read-ppd reply will not go
 * out in one call. Loop until everything is written so the client never
 * sees a truncated JSON line. EINTR is retried; a real error stops. */
static BOOL writeAll(int fd, const void *buf, size_t len)
{
    const char *p = (const char *)buf;
    size_t off = 0;
    while (off < len) {
        ssize_t w = write(fd, p + off, len - off);
        if (w > 0) { off += (size_t)w; continue; }
        if (w < 0 && errno == EINTR) continue;
        return NO;                      /* EPIPE, etc. — client gone */
    }
    return YES;
}

- (void)writeResponse:(NSDictionary *)response toFd:(int)fd
{
    NSError *err   = nil;
    NSData  *data  = [NSJSONSerialization dataWithJSONObject:response
                                                     options:0
                                                       error:&err];
    if (!data) {
        /* Fallback plain-text error */
        NSString *fb = @"{\"ok\":false,\"error\":\"internal serialization error\",\"code\":0,\"data\":null}\n";
        const char *bytes = [fb UTF8String];
        writeAll(fd, bytes, strlen(bytes));
        return;
    }

    NSMutableData *framed = [NSMutableData dataWithData:data];
    const char newline    = '\n';
    [framed appendBytes:&newline length:1];
    writeAll(fd, [framed bytes], [framed length]);
}

- (void)writeErrorResponse:(int)fd message:(NSString *)message code:(int)code
{
    NSDictionary *resp = @{
        @"ok":    @NO,
        @"error": message,
        @"code":  @(code),
        @"data":  [NSNull null],
    };
    [self writeResponse:resp toFd:fd];
}

- (void)stop
{
    if (_listenFd >= 0) {
        close(_listenFd);
        _listenFd = -1;
    }
    unlink(PM_DAEMON_SOCKET_PATH);
}

- (void)dealloc
{
    [self stop];
}

@end
