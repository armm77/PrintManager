/*
   Project: PrintManager
   Module:  PMDaemonProtocol
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMDaemonProtocol.h
 *
 * Shared constants for the printmanagerd Unix domain socket protocol.
 * Included by both the daemon (printmanagerd) and the app client
 * (PMHelperConnection / PMPrivilegedHelperClient).
 *
 * Protocol summary
 * ────────────────
 * Transport : Unix domain socket  /run/printmanager/cups.sock
 * Framing   : newline-delimited JSON  (one JSON object per line)
 * Direction : request → response  (synchronous, one request at a time per connection)
 * Auth      : kernel SO_PEERCRED — only processes in group 'lpadmin' are accepted
 *
 * Request format
 * ──────────────
 *   { "version": "1.0",
 *     "action":  "<PMDaemonActionXxx>",
 *     "printer": "<name>",          // optional for job actions
 *     "job":     "<jobID>",         // job actions only
 *     "params":  { ... }            // action-specific, see below
 *   }
 *
 * Response format
 * ───────────────
 *   { "ok":    true | false,
 *     "error": "<human-readable message>" | null,
 *     "code":  <IPP status int> | 0,
 *     "data":  { ... } | null       // read-ppd response: {"keys": {...}}
 *   }
 */

#ifndef PM_DAEMON_PROTOCOL_H
#define PM_DAEMON_PROTOCOL_H

/* ── Socket path ─────────────────────────────────────────────────── */
#define PM_DAEMON_SOCKET_PATH   "/run/printmanager/cups.sock"
#define PM_DAEMON_SOCKET_GROUP  "lpadmin"
#define PM_DAEMON_SOCKET_MODE   0660

/* ── Protocol version ────────────────────────────────────────────── */
#define PM_DAEMON_PROTOCOL_VERSION  "1.0"

/* ── Request field keys ──────────────────────────────────────────── */
#define PMDaemonKeyVersion      "version"
#define PMDaemonKeyAction       "action"
#define PMDaemonKeyPrinter      "printer"
#define PMDaemonKeyJob          "job"
#define PMDaemonKeyParams       "params"

/* ── Response field keys ─────────────────────────────────────────── */
#define PMDaemonKeyOK           "ok"
#define PMDaemonKeyError        "error"
#define PMDaemonKeyCode         "code"
#define PMDaemonKeyData         "data"

/* ── Param field keys (inside "params") ─────────────────────────── */
#define PMDaemonParamURI        "uri"
#define PMDaemonParamModel      "model"
#define PMDaemonParamLocation   "location"
#define PMDaemonParamDescription "description"
#define PMDaemonParamMedia      "media"
#define PMDaemonParamValue      "value"    /* set-shared: "true"/"false" */
#define PMDaemonParamFile       "file"     /* print-test-page: absolute path */
#define PMDaemonParamOptions    "options"  /* modify-printer: dict PPD keyword=choice */
#define PMDaemonParamKeys       "keys"     /* read-ppd: comma-separated keys */

/* ── Action strings ──────────────────────────────────────────────── */
/*
 * Printer management
 *   create-printer   printer+params{uri,model?,location?,description?}
 *   modify-printer   printer+params{uri?,model?,location?,description?}
 *   delete-printer   printer
 *
 * Printer state
 *   pause-printer    printer
 *   resume-printer   printer
 *   accept-jobs      printer
 *   reject-jobs      printer
 *   set-shared       printer+params{value:"true"|"false"}
 *   set-paper-size   printer+params{media:"A4"|"Letter"|...}
 *   set-default      printer
 *
 * PPD inspection (read-only, runs as root to read /etc/cups/ppd/)
 *   read-ppd         printer+params{keys?:"NickName,DefaultPageSize,..."}
 *
 * Test / print
 *   print-test-page  printer+params{file:"/path/to/testpage"}
 *
 * Job management
 *   delete-job       job
 *   hold-job         job
 *   resume-job       job
 */
#define PMDaemonActionCreatePrinter    "create-printer"
#define PMDaemonActionModifyPrinter    "modify-printer"
#define PMDaemonActionDeletePrinter    "delete-printer"
#define PMDaemonActionPausePrinter     "pause-printer"
#define PMDaemonActionResumePrinter    "resume-printer"
#define PMDaemonActionAcceptJobs       "accept-jobs"
#define PMDaemonActionRejectJobs       "reject-jobs"
#define PMDaemonActionSetShared        "set-shared"
#define PMDaemonActionSetPaperSize     "set-paper-size"
#define PMDaemonActionSetDefault       "set-default"
#define PMDaemonActionReadPPD          "read-ppd"
#define PMDaemonActionPrintTestPage    "print-test-page"
#define PMDaemonActionDeleteJob        "delete-job"
#define PMDaemonActionHoldJob          "hold-job"
#define PMDaemonActionResumeJob        "resume-job"

/* ── Health check (no auth required) ────────────────────────────── */
#define PMDaemonActionPing             "ping"

/* ── Maximum sizes ───────────────────────────────────────────────── */
#define PM_DAEMON_MAX_REQUEST_BYTES  (64 * 1024)   /* 64 KB — generous for any valid request */
#define PM_DAEMON_MAX_RESPONSE_BYTES (256 * 1024)  /* 256 KB — for read-ppd with many keys   */
#define PM_DAEMON_RECV_TIMEOUT_SECS  5             /* seconds before recv gives up            */

/* ── ObjC convenience (app side only) ───────────────────────────── */
#ifdef __OBJC__
#import <Foundation/Foundation.h>

/** All valid action strings as an NSArray — used for input validation. */
static inline NSArray *PMDaemonAllActions(void)
{
    static NSArray *sActions = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sActions = @[
            @PMDaemonActionCreatePrinter,
            @PMDaemonActionModifyPrinter,
            @PMDaemonActionDeletePrinter,
            @PMDaemonActionPausePrinter,
            @PMDaemonActionResumePrinter,
            @PMDaemonActionAcceptJobs,
            @PMDaemonActionRejectJobs,
            @PMDaemonActionSetShared,
            @PMDaemonActionSetPaperSize,
            @PMDaemonActionSetDefault,
            @PMDaemonActionReadPPD,
            @PMDaemonActionPrintTestPage,
            @PMDaemonActionDeleteJob,
            @PMDaemonActionHoldJob,
            @PMDaemonActionResumeJob,
            @PMDaemonActionPing,
        ];
    });
    return sActions;
}
#endif /* __OBJC__ */

#endif /* PM_DAEMON_PROTOCOL_H */
