/* printmanagerd/main.m
 *
 * printmanagerd — PrintManager privilege daemon
 *
 * Listens on a Unix domain socket (/run/printmanager/cups.sock) as root.
 * The socket is created with mode 0660 and group 'lpadmin', so the kernel
 * prevents any process not in that group from connecting — no setuid required.
 *
 * For each accepted connection:
 *   1. Read SO_PEERCRED  → verify gid/supplementary groups include lpadmin.
 *   2. Read newline-delimited JSON request (max PM_DAEMON_MAX_REQUEST_BYTES).
 *   3. Dispatch to PMDaemonDispatcher.
 *   4. Write newline-delimited JSON response.
 *   5. Close the connection.
 *
 * Design constraints
 *   • Single-threaded accept loop — CUPS operations are fast (<1s each)
 *     and the app serializes requests, so concurrency is not needed.
 *   • No persistent state — each connection is fully independent.
 *   • Runs under systemd (see printmanagerd.service); SIGTERM causes clean exit.
 */

#import <Foundation/Foundation.h>
#import "PMDaemonServer.h"
#import "PMDaemonProtocol.h"

#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <unistd.h>
#include <syslog.h>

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

        /* Clean shutdown on SIGTERM (systemd stop) and SIGINT (Ctrl-C in dev). */
        signal(SIGTERM, handle_signal);
        signal(SIGINT,  handle_signal);
        signal(SIGPIPE, SIG_IGN);  /* ignore broken pipe — client disconnected */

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

        /* Main accept loop — [server acceptOne] blocks until a connection
         * arrives, handles it synchronously, then returns.
         * g_running is set to 0 by the signal handler. */
        while (g_running) {
            [server acceptOne];
        }

        [server stop];
        syslog(LOG_NOTICE, "printmanagerd stopped");
        closelog();
    }
    return 0;
}
