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

/**
 * PMQueueManagerDelegate
 *
 * Adopted by objects that want to be notified when PMQueueManager
 * completes write operations on the print queue.
 *
 * All methods are @optional so adopters only implement what they need.
 * The delegate is always called on the main thread.
 */
@protocol PMQueueManagerDelegate <NSObject>

@optional

/* ── Write results ───────────────────────────────────────────────── */

/**
 * Called after any mutating operation (hold, resume, delete).
 * @param operation  Localized human-readable name, e.g. "Hold Print Job".
 * @param jobID      The job identifier the operation targeted.
 * @param succeeded  YES when it was done.
 * @param error      Non-nil when succeeded is NO.
 */
- (void)queueManager:(PMQueueManager *)manager
  didCompleteOperation:(NSString *)operation
                 jobID:(NSString *)jobID
             succeeded:(BOOL)succeeded
                 error:(NSError *)error;

@end

NS_ASSUME_NONNULL_END
