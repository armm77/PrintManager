/*
   Project: PrintManager
   Module:  PMHelperConnection
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMHelperConnection.m */

#import "PMHelperConnection.h"
#import "../Helpers/printmanagerd/PMDaemonProtocol.h"
#import "../Models/PMErrorDomain.h"

#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

/* ── Error helpers ──────────────────────────────────────────────── */

static NSError *PMHCError(NSInteger code, NSString *desc)
{
    return [NSError errorWithDomain:PMHelperConnectionErrorDomain
                               code:code
                           userInfo:@{ NSLocalizedDescriptionKey: desc }];
}

/* ── PMHelperConnection ─────────────────────────────────────────── */

@implementation PMHelperConnection

/* ── Class methods ──────────────────────────────────────────────── */

+ (BOOL)daemonSocketAvailable
{
    struct stat st;
    if (stat(PM_DAEMON_SOCKET_PATH, &st) != 0) return NO;
    return S_ISSOCK(st.st_mode);
}

+ (NSError *)daemonNotRunningError
{
    return PMHCError(1,
        @"printmanagerd is not running. Start it with:\n"
        @"  systemctl start printmanagerd\n"
        @"or check its status with:\n"
        @"  systemctl status printmanagerd");
}

/* ── Core send method ───────────────────────────────────────────── */

- (nullable NSDictionary *)sendAction:(NSString *)action
                              printer:(nullable NSString *)printer
                               params:(nullable NSDictionary *)params
                                error:(NSError **)error
{
    /* Build request dictionary */
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    [request setObject:@PM_DAEMON_PROTOCOL_VERSION forKey:@PMDaemonKeyVersion];
    [request setObject:action                       forKey:@PMDaemonKeyAction];
    if ([printer length] > 0)
        [request setObject:printer forKey:@PMDaemonKeyPrinter];
    if ([params count] > 0)
        [request setObject:params forKey:@PMDaemonKeyParams];

    return [self sendRequest:request error:error];
}

- (nullable NSDictionary *)sendAction:(NSString *)action
                                  job:(NSString *)jobID
                                error:(NSError **)error
{
    NSMutableDictionary *request = [NSMutableDictionary dictionary];
    [request setObject:@PM_DAEMON_PROTOCOL_VERSION forKey:@PMDaemonKeyVersion];
    [request setObject:action                       forKey:@PMDaemonKeyAction];
    if ([jobID length] > 0)
        [request setObject:jobID forKey:@PMDaemonKeyJob];

    return [self sendRequest:request error:error];
}

/* ── Internal transport ─────────────────────────────────────────── */

- (nullable NSDictionary *)sendRequest:(NSDictionary *)request
                                 error:(NSError **)error
{
    /* ── 1. Serialize to newline-delimited JSON ─────────────────── */
    NSError *jsonErr = nil;
    NSData  *jsonData = [NSJSONSerialization dataWithJSONObject:request
                                                        options:0
                                                          error:&jsonErr];
    if (!jsonData) {
        if (error) *error = PMHCError(10,
            [NSString stringWithFormat:@"Failed to serialize request: %@",
             [jsonErr localizedDescription]]);
        return nil;
    }
    NSMutableData *framed = [NSMutableData dataWithData:jsonData];
    const char newline    = '\n';
    [framed appendBytes:&newline length:1];

    /* ── 2. Connect ─────────────────────────────────────────────── */
    if (![PMHelperConnection daemonSocketAvailable]) {
        if (error) *error = [PMHelperConnection daemonNotRunningError];
        return nil;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        if (error) *error = PMHCError(errno,
            [NSString stringWithFormat:@"socket() failed: %s", strerror(errno)]);
        return nil;
    }

    /* Set send/recv timeout */
    struct timeval tv = { .tv_sec = PM_DAEMON_RECV_TIMEOUT_SECS, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, PM_DAEMON_SOCKET_PATH, sizeof(addr.sun_path) - 1);

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        int e = errno;
        close(fd);
        if (error) *error = (e == ECONNREFUSED || e == ENOENT)
            ? [PMHelperConnection daemonNotRunningError]
            : PMHCError(e, [NSString stringWithFormat:
                @"Cannot connect to printmanagerd: %s", strerror(e)]);
        return nil;
    }

    /* ── 3. Send ────────────────────────────────────────────────── */
    const uint8_t *bytes = (const uint8_t *)[framed bytes];
    NSUInteger     total  = [framed length];
    NSUInteger     sent   = 0;

    while (sent < total) {
        ssize_t n = send(fd, bytes + sent, total - sent, 0);
        if (n <= 0) {
            int e = errno;
            close(fd);
            if (error) *error = PMHCError(e,
                [NSString stringWithFormat:@"send() failed: %s", strerror(e)]);
            return nil;
        }
        sent += (NSUInteger)n;
    }

    /* ── 4. Receive newline-delimited response ──────────────────── */
    NSMutableData *buffer = [NSMutableData dataWithCapacity:4096];
    char chunk[4096];

    while ([buffer length] < PM_DAEMON_MAX_RESPONSE_BYTES) {
        ssize_t n = recv(fd, chunk, sizeof(chunk), 0);
        if (n < 0) {
            int e = errno;
            close(fd);
            if (e == EAGAIN || e == EWOULDBLOCK) {
                if (error) *error = PMHCError(e,
                    @"printmanagerd did not respond within the timeout. "
                    @"The operation may still have completed — check CUPS status.");
            } else {
                if (error) *error = PMHCError(e,
                    [NSString stringWithFormat:@"recv() failed: %s", strerror(e)]);
            }
            return nil;
        }
        if (n == 0) break;  /* connection closed cleanly */
        [buffer appendBytes:chunk length:(NSUInteger)n];
        /* A newline terminates the framed response. */
        if (memchr(chunk, '\n', (size_t)n)) break;
    }
    close(fd);

    if ([buffer length] == 0) {
        if (error) *error = PMHCError(2, @"printmanagerd returned an empty response");
        return nil;
    }

    /* ── 5. Parse JSON response ─────────────────────────────────── */
    NSError *parseErr = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:buffer
                                               options:0
                                                 error:&parseErr];
    if (![parsed isKindOfClass:[NSDictionary class]]) {
        if (error) *error = PMHCError(3,
            [NSString stringWithFormat:@"Invalid response from printmanagerd: %@",
             [parseErr localizedDescription]]);
        return nil;
    }

    NSDictionary *response = (NSDictionary *)parsed;

    /* If daemon reported an error, surface it as NSError */
    if (![[response objectForKey:@"ok"] boolValue]) {
        NSString *msg = [response objectForKey:@"error"];
        if (![msg isKindOfClass:[NSString class]] || [msg length] == 0)
            msg = @"printmanagerd reported an unspecified error";
        int code = (int)[[response objectForKey:@"code"] integerValue];
        if (error) *error = PMHCError(code > 0 ? code : 99, msg);
    }

    return response;
}

@end
