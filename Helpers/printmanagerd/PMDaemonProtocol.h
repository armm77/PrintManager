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
 * Transport : Unix domain socket  <PM_RUNDIR>/cups.sock (see PMPlatform.h)
 * Framing   : newline-delimited JSON  (one JSON object per line)
 * Direction : request → response  (synchronous, one request at a time per connection)
 * Auth      : the kernel says who calls — only processes in group 'lpadmin' are accepted
 *
 * Request format
 * ──────────────
 *   { "version": "1.0",
 *     "action":  "<PMDaemonActionXxx>",
 *     "printer": "<name>",          // all but ping and find-printers
 *     "params":  { ... }            // action-specific, see below
 *   }
 *
 * Response format
 * ───────────────
 *   { "ok":    true | false,
 *     "error": "<human-readable message>" | null,
 *     "code":  <IPP status int> | 0,
 *     "data":  { ... } | null       // of read-ppd and find-printers
 *   }
 */

#ifndef PM_DAEMON_PROTOCOL_H
#define PM_DAEMON_PROTOCOL_H

#include "PMPlatform.h"   /* PM_RUNDIR */

/* ── Socket path ─────────────────────────────────────────────────── */
#define PM_DAEMON_SOCKET_PATH   PM_RUNDIR "/cups.sock"
#define PM_DAEMON_SOCKET_MODE   0660

/* ── Protocol version ────────────────────────────────────────────── */
#define PM_DAEMON_PROTOCOL_VERSION  "1.0"

/* ── Request field keys ──────────────────────────────────────────── */
#define PMDaemonKeyVersion      "version"
#define PMDaemonKeyAction       "action"
#define PMDaemonKeyPrinter      "printer"
#define PMDaemonKeyParams       "params"

/* ── Param field keys (inside "params") ─────────────────────────── */
#define PMDaemonParamURI        "uri"
#define PMDaemonParamModel      "model"
#define PMDaemonParamLocation   "location"
#define PMDaemonParamDescription "description"
#define PMDaemonParamMedia      "media"
#define PMDaemonParamValue      "value"    /* set-shared: "true"/"false" */
#define PMDaemonParamOptions    "options"  /* modify-printer: dict PPD keyword=choice */
#define PMDaemonParamKeys       "keys"     /* read-ppd: comma-separated keys */

/* ── Action strings ──────────────────────────────────────────────── */
/*
 * Printer management
 *   create-printer   printer+params{uri,model?,location?,description?}
 *   modify-printer   printer+params{uri?,model?,location?,description?,options?}
 *                    an empty location or description clears it; "options"
 *                    changes the defaults of the printer's PPD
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
 * Printers that may be created (CUPS only tells them to an administrator)
 *   find-printers    data: {printers: [{uri,model,info,location,device-id}]}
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
#define PMDaemonActionFindPrinters     "find-printers"

/* ── Reply to find-printers ──────────────────────────────────────── */
#define PMDaemonFoundPrinters   "printers"
#define PMDaemonFoundURI        "uri"
#define PMDaemonFoundModel      "model"
#define PMDaemonFoundInfo       "info"
#define PMDaemonFoundLocation   "location"
#define PMDaemonFoundDeviceID   "device-id"

/* ── Health check (no auth required) ────────────────────────────── */
#define PMDaemonActionPing             "ping"

/* ── Maximum sizes ───────────────────────────────────────────────── */
#define PM_DAEMON_MAX_REQUEST_BYTES  (64 * 1024)   /* 64 KB — generous for any valid request */
#define PM_DAEMON_MAX_RESPONSE_BYTES (256 * 1024)  /* 256 KB — for read-ppd with many keys   */
#define PM_DAEMON_RECV_TIMEOUT_SECS  5             /* for a request to arrive whole           */
#define PM_DAEMON_CUPS_TIMEOUT_SECS  30            /* the daemon's wait for a cupsd reply     */
#define PM_DAEMON_FIND_SECS          10            /* for the printers to answer a search      */
#define PM_DAEMON_REPLY_TIMEOUT_SECS 75            /* the app's wait for the daemon: longer
                                                      than two of the above, as installing a
                                                      driver can take cupsd many seconds      */

#endif /* PM_DAEMON_PROTOCOL_H */
