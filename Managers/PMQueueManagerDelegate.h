/*
   Project: PrintManager
   Module:  PMQueueManagerDelegate
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class PMQueueManager;
@class PMPrintJob;

/**
 * PMQueueManagerDelegate
 *
 * Adopted by objects that want to be notified when PMQueueManager
 * completes read or write operations on the print queue.
 *
 * All methods are @optional so adopters only implement what they need.
 * The delegate is always called on the same thread that initiated the
 * operation (main thread for UI-triggered calls).
 */
@protocol PMQueueManagerDelegate <NSObject>

@optional

/* ── Read results ────────────────────────────────────────────────── */

/**
 * Called after -jobsForPrinter:error: completes.
 * @param manager      The manager that performed the operation.
 * @param jobs         Array of PMPrintJob objects, or nil on failure.
 * @param printerName  The printer whose queue was queried.
 * @param error        Non-nil when the operation failed.
 */
- (void)queueManager:(PMQueueManager *)manager
    didUpdateJobs:(NSArray *)jobs
      forPrinter:(NSString *)printerName
            error:(NSError *)error;

/* ── Write results ───────────────────────────────────────────────── */

/**
 * Called after any mutating operation (hold, resume, delete).
 * @param operation  Localized human-readable name, e.g. "Hold Print Job".
 * @param jobID      The job identifier the operation targeted.
 * @param succeeded  YES when the CUPS command exited with status 0.
 * @param error      Non-nil when succeeded is NO.
 */
- (void)queueManager:(PMQueueManager *)manager
  didCompleteOperation:(NSString *)operation
                 jobID:(NSString *)jobID
             succeeded:(BOOL)succeeded
                 error:(NSError *)error;


NS_ASSUME_NONNULL_END
@end
