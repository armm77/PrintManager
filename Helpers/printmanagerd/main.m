/*
   Project: PrintManager
   Module:  main
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* printmanagerd/main.m
 *
 * printmanagerd — PrintManager privilege daemon
 *
 * Listens on a Unix domain socket (see PMPlatform.h) as root.
 * The socket is created with mode 0660 and group 'lpadmin', so the kernel
 * prevents any process not in that group from connecting — no setuid required.
 *
 * For each accepted connection:
 *   1. Ask the kernel who is calling (SO_PEERCRED, or getpeereid() on the BSDs)
 *      → root, or a user of group lpadmin.
 *   2. Read newline-delimited JSON request (max PM_DAEMON_MAX_REQUEST_BYTES).
 *   3. Dispatch to PMDaemonDispatcher.
 *   4. Write newline-delimited JSON response.
 *   5. Close the connection.
 *
 * Design constraints
 *   • Single-threaded accept loop — CUPS operations are fast (<1s each)
 *     and the app serializes requests, so concurrency is not needed.
 *   • No persistent state — each connection is fully independent.
 *   • Runs under systemd (printmanagerd.service) or FreeBSD's rc
 *     (printmanagerd.rc); SIGTERM causes clean exit.
 */

#import <Foundation/Foundation.h>
#import "PMDaemonServer.h"
#import "PMDaemonProtocol.h"

#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <sys/signal.h>
#include <unistd.h>
#include <syslog.h>
#include <string.h>

static volatile sig_atomic_t g_running = 1;

static void handle_signal(int sig)
{
    (void)sig;
    g_running = 0;
}

int main(int argc, char *argv[])
{
    (void)argc; (void)argv;

    @autoreleasepool {

        openlog("printmanagerd", LOG_PID | LOG_NDELAY, LOG_DAEMON);
        syslog(LOG_NOTICE, "printmanagerd starting (protocol %s)", PM_DAEMON_PROTOCOL_VERSION);

        /* Must run as root to write /etc/cups/ and talk to cupsd admin socket. */
        if (getuid() != 0) {
            syslog(LOG_ERR, "printmanagerd must run as root (uid=%d)", (int)getuid());
            fprintf(stderr, "printmanagerd: must run as root\n");
            return 1;
        }

        /* Clean shutdown on SIGTERM (systemd stop) and SIGINT (Ctrl-C in dev).
         * SA_RESTART makes interrupted syscalls (accept, recv) restart automatically
         * instead of returning EINTR — important for the blocking accept() loop. */
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_handler = handle_signal;
        sigemptyset(&sa.sa_mask);
        sa.sa_flags = 0;  /* no SA_RESTART for SIGTERM/SIGINT — we want to wake accept() */
        sigaction(SIGTERM, &sa, NULL);
        sigaction(SIGINT,  &sa, NULL);

        /* SIGPIPE: ignore — client disconnected mid-write should not kill the daemon. */
        struct sigaction sa_pipe;
        memset(&sa_pipe, 0, sizeof(sa_pipe));
        sa_pipe.sa_handler = SIG_IGN;
        sigemptyset(&sa_pipe.sa_mask);
        sa_pipe.sa_flags = 0;
        sigaction(SIGPIPE, &sa_pipe, NULL);

        PMDaemonServer *server = [[PMDaemonServer alloc] init];
        NSError *startError = nil;

        if (![server startWithError:&startError]) {
            syslog(LOG_ERR, "failed to start: %s",
                   [[startError localizedDescription] UTF8String]);
            fprintf(stderr, "printmanagerd: failed to start: %s\n",
                    [[startError localizedDescription] UTF8String]);
            return 1;
        }

        syslog(LOG_NOTICE, "listening on %s", PM_DAEMON_SOCKET_PATH);

        /* Main accept loop — each iteration gets its own autorelease pool.
         * The outer @autoreleasepool drains only on exit; without inner pools
         * Objective-C temporaries (NSString, NSDictionary, NSData) created in
         * acceptOne accumulate until GNUstep's pool tries to drain them while
         * libobjc2 is in an inconsistent state — causing SIGABRT on Linux. */
        while (g_running) {
            @autoreleasepool {
                [server acceptOne];
            }
        }

        [server stop];
        syslog(LOG_NOTICE, "printmanagerd stopped");
        closelog();
    }
    return 0;
}
