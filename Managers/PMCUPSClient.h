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
#import "../Models/PMDevice.h"
#import "../Models/PMPaperSize.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * PMCUPSClient
 *
 * Singleton that owns a persistent http_t connection to the local CUPS daemon
 * and exposes the libcups API to the rest of PrintManager.
 *
 * All read operations (getPrinters, getJobs, getDevices, getModels) are safe
 * to call from any thread.  They never block the main thread.
 *
 * Write operations (addModifyPrinter, deletePrinter, …) must be called from
 * a background thread, because cupsDoRequest blocks until cupsd responds.
 * (Privileged writes themselves run in the printmanagerd daemon; this client
 * is used for the unprivileged direct-API reads/operations.)
 *
 * The PPD/driver model list is cached in memory for PM_MODELS_CACHE_TTL_SECONDS
 * (default 300 s).  Call -invalidateModelsCache to force a fresh load.
 *
 * Connection lifecycle
 * ─────────────────────
 * The http_t is opened lazily on first use and kept open.  If cupsd closes the
 * connection (e.g. after a restart), -connection reconnects automatically.
 * All callers go through -connection — never cache the returned pointer.
 */

/* Cache TTL for the driver/model list.  Override at compile time if needed. */
#ifndef PM_MODELS_CACHE_TTL_SECONDS
# define PM_MODELS_CACHE_TTL_SECONDS 300
#endif

/* Forward-declare the opaque libcups http_t so we don't pull cups.h into every
 * file that imports this header. */
typedef struct _http_s http_t;

/* ── Callback block types ─────────────────────────────────────────── */

/**
 * Called on the main thread each time a batch of PPD model entries arrives
 * during -loadModelsProgressively:completion:.
 * @param batch   Array of NSString — new entries since the last callback.
 * @param total   Cumulative count of entries received so far.
 */
typedef void (^PMModelsProgressBlock)(NSArray<NSString *> *batch, NSUInteger total);

/**
 * Called on the main thread when model loading finishes (success or failure).
 * @param models  Full sorted array of NSString model entries, or nil on error.
 * @param error   Non-nil only when loading failed entirely.
 * @param fromCache YES when the result was served from the in-memory cache.
 */
typedef void (^PMModelsCompletionBlock)(NSArray<NSString *> * _Nullable models,
                                        NSError * _Nullable error,
                                        BOOL fromCache);

/**
 * Called on the main thread when device discovery finishes.
 * @param devices   Array of PMDevice, or nil on error.
 * @param error     Non-nil on failure.
 */
typedef void (^PMDevicesCompletionBlock)(NSArray<PMDevice *> * _Nullable devices,
                                         NSError * _Nullable error);


@interface PMCUPSClient : NSObject

/* ── Singleton ───────────────────────────────────────────────────── */

/** Returns the shared instance.  Thread-safe via dispatch_once. */
+ (instancetype)sharedClient;

/* ── Connection ──────────────────────────────────────────────────── */

/**
 * Returns the live http_t connection to the local CUPS daemon.
 * Reconnects automatically if the previous connection was lost.
 * Never cache the returned pointer — always call -connection.
 * Returns NULL if cupsd is not reachable.
 */
- (nullable http_t *)connection;

/** Closes and discards the current http_t.  The next call to -connection
 *  will open a fresh one.  Safe to call from any thread. */
- (void)resetConnection;

/** Opens a new per-call http_t connection. Caller must httpClose() when done.
 *  Use from background threads — the shared connection is not thread-safe. */
- (nullable http_t *)newConnection;

/* ── Printers (synchronous — call from background thread) ─────────── */

/**
 * Returns the full list of configured printers as PMPrinter objects.
 * Uses cupsGetDests2() — one IPC round-trip to cupsd, no subprocess.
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

/**
 * Starts device discovery via cupsGetDevices().
 * @p completion is called on the main thread when discovery finishes.
 * Only one discovery scan runs at a time; concurrent calls share the result.
 */
- (void)loadDevicesWithCompletion:(PMDevicesCompletionBlock)completion;

/* ── Driver / PPD models (asynchronous, cached) ───────────────────── */

/**
 * Loads the PPD model list via cupsGetPPDs2().
 *
 * If a valid cached result exists it is returned immediately (fromCache=YES)
 * without hitting cupsd.  Otherwise the list streams in progressively:
 *   - @p progress is called on the main thread as batches arrive.
 *   - @p completion is called on the main thread when loading finishes.
 *
 * @p progress may be nil if the caller does not need incremental updates.
 * Safe to call from the main thread.
 */
- (void)loadModelsProgressively:(nullable PMModelsProgressBlock)progress
                     completion:(PMModelsCompletionBlock)completion;

/**
 * Starts a silent background pre-fetch of the model list if the cache is
 * empty or stale.  No-op when a valid cache exists.  Useful to call after
 * the printer list loads successfully so the Create window opens instantly.
 */
- (void)prefetchModelsIfNeeded;

/** Synchronous PPD list fetch — blocks caller; call off the main thread.
 *  Used by PMModelCatalog background refresh to populate the disk cache. */
- (nullable NSArray *)getPPDListWithError:(NSError * _Nullable * _Nullable)error;

/** Discards the cached model list.  The next -loadModelsProgressively:
 *  call will re-query cupsd. */
- (void)invalidateModelsCache;

/* ── IPP write helpers (synchronous — call from background thread) ── */
/* These are used by PMPrinterManager and PMQueueManager internals.    */
/* Controllers must never call these directly.                         */

/**
 * Sends IPP_OP_CUPS_ADD_MODIFY_PRINTER to cupsd.
 * Requires an authenticated (root) connection — used by the printmanagerd
 * daemon, which runs as root.
 */
- (BOOL)addModifyPrinterWithName:(NSString *)name
                       deviceURI:(nullable NSString *)deviceURI
                           model:(nullable NSString *)model
                        location:(nullable NSString *)location
                     description:(nullable NSString *)description
                           error:(NSError **)error;

/**
 * Sends IPP_OP_CUPS_DELETE_PRINTER.
 * Requires root.
 */
- (BOOL)deletePrinterWithName:(NSString *)name
                        error:(NSError **)error;

/**
 * Sends IPP_OP_PAUSE_PRINTER or IPP_OP_RESUME_PRINTER.
 * Requires root.
 */
- (BOOL)setPrinterName:(NSString *)name
               paused:(BOOL)paused
                error:(NSError **)error;

/**
 * Sends IPP_OP_CUPS_ACCEPT_JOBS or IPP_OP_CUPS_REJECT_JOBS.
 * Requires root.
 */
- (BOOL)setPrinterName:(NSString *)name
        acceptingJobs:(BOOL)accepting
                error:(NSError **)error;

/**
 * Sends IPP_OP_CUPS_SET_DEFAULT.
 * Requires root.
 */
- (nullable NSString *)getDefaultPaperSizeForPrinter:(NSString *)name
                                               error:(NSError **)error;

/** Returns the list of paper sizes supported by the printer.
 *  Source priority:
 *    1. PPD *PageSize choices via ppdOpen2() + ppdFindOption()
 *    2. IPP media-supported attribute
 *    3. Built-in fallback (PMPaperSize builtinPaperSizes)
 *  Always returns at least the built-in fallback — never nil. */
- (NSArray *)getPaperSizesForPrinter:(NSString *)name
                               error:(NSError **)error;

/** Fetches paper sizes for a driver key (e.g. "drv:///sample.drv/laserjet.ppd")
 *  from the CUPS PPD catalog — used in Create mode before the printer exists. */
- (NSArray *)getPaperSizesForDriverKey:(NSString *)driverKey;
- (NSArray *)getPaperSizesForInstalledDriverKey:(NSString *)driverKey;
- (BOOL)setDefaultPrinterWithName:(NSString *)name
                            error:(NSError **)error;

/**
 * Sets printer-is-shared option via lpadmin IPP request.
 * Requires root.
 */
- (BOOL)setPrinterName:(NSString *)name
                shared:(BOOL)shared
                 error:(NSError **)error;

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

NS_ASSUME_NONNULL_END

@end
