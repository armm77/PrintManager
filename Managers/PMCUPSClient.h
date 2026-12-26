/*
   Project: PrintManager
   Module:  PMCUPSClient
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>
#import "../Models/PMPrinter.h"
#import "../Models/PMPrintJob.h"
#import "../Models/PMPaperSize.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * PMCUPSClient
 *
 * Singleton that gives the rest of PrintManager what the local CUPS knows, and
 * the operations that any user can do on their jobs, with the public API of
 * libcups. What needs root is done by printmanagerd.
 *
 * Every method waits for CUPS: call them from a background thread. Each one
 * opens its own connection, so they can be called at the same time.
 */


/* Forward-declare the opaque libcups http_t so we don't pull cups.h into every
 * file that imports this header. */
typedef struct _http_s http_t;


@interface PMCUPSClient : NSObject

/* ── Singleton ───────────────────────────────────────────────────── */

/** Returns the shared instance.  Thread-safe via dispatch_once. */
+ (instancetype)sharedClient;

/* ── Connection ──────────────────────────────────────────────────── */

/** Opens a connection. The caller must httpClose() it when done. */
- (nullable http_t *)newConnection;

/* ── Printers (synchronous — call from background thread) ─────────── */

/**
 * Returns the full list of configured printers as PMPrinter objects.
 * Only those that somebody has created, and not those that CUPS detects.
 * Sets *error on failure (CUPS unreachable, etc.).
 */
- (nullable NSArray<PMPrinter *> *)getPrintersWithError:(NSError **)error;

/* ── Print jobs (synchronous — call from background thread) ──────── */

/**
 * Returns active jobs for @p printerName (pass nil for all printers).
 * Uses cupsGetJobs2() — one IPC round-trip, no subprocess.
 */
- (nullable NSArray<PMPrintJob *> *)getJobsForPrinter:(nullable NSString *)printerName
                                                error:(NSError **)error;

/* ── Devices (asynchronous) ──────────────────────────────────────── */

/* ── Driver / PPD models (asynchronous, cached) ───────────────────── */

/** The drivers that CUPS has, sorted. It may take it 30 s: see PMModelCatalog(). */
- (nullable NSArray *)getPPDListWithError:(NSError * _Nullable * _Nullable)error;

/* ── Paper sizes and options ─────────────────────────────────────── */

/** The paper size that a printer of the network says it uses, as a PPD keyword;
 *  nil if it does not answer or has no IPP, which is asked for whatever the
 *  protocol of the address. It may take some seconds. */
- (nullable NSString *)getPaperSizeOfDeviceURI:(NSString *)deviceURI;

/** The paper size a printer uses, as a PPD keyword. */
- (nullable NSString *)getDefaultPaperSizeForPrinter:(NSString *)name
                                               error:(NSError **)error;

/** The options that lpoptions sets for a printer, and that win over the
 *  defaults of its PPD: those of the system file, then those of the user's. */
- (NSDictionary *)savedOptionsForPrinter:(NSString *)name;

/** Returns the list of paper sizes supported by the printer.
 *  Source priority:
 *    1. PPD *PageSize choices via ppdOpen2() + ppdFindOption()
 *    2. IPP media-supported attribute
 *    3. Built-in fallback (PMPaperSize builtinPaperSizes)
 *  Always returns at least the built-in fallback — never nil. */
- (NSArray *)getPaperSizesForPrinter:(NSString *)name
                               error:(NSError **)error;

/** Fetches paper sizes for a driver key (e.g. "drv:///sample.drv/laserjet.ppd")
 *  from the CUPS PPD catalog. */
- (NSArray *)getPaperSizesForDriverKey:(NSString *)driverKey;

/* ── Printing and jobs ───────────────────────────────────────────── */

/** The size in points of a paper, given its PPD keyword; NSZeroSize if CUPS
 *  does not know it. */
- (NSSize)sizeOfPaper:(NSString *)keyword;

/**
 * Submits a print job via cupsPrintFile2().
 * Does NOT require root — any user can submit jobs.
 * @param filePath  Full path to the file to print.
 * @param title     Job title (shown in queue).
 */
- (BOOL)printFile:(NSString *)filePath
        toprinter:(NSString *)printerName
            title:(NSString *)title
            error:(NSError **)error;

/**
 * Cancels a job via IPP_OP_CANCEL_JOB.
 * Does NOT require root for jobs owned by the current user.
 */
- (BOOL)cancelJobWithID:(NSInteger)jobID error:(NSError **)error;

/**
 * Holds or releases a job via IPP_OP_HOLD_JOB / IPP_OP_RELEASE_JOB.
 * Does NOT require root for jobs owned by the current user.
 */
- (BOOL)setJobID:(NSInteger)jobID held:(BOOL)held error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
