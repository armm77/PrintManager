/*
   Project: PrintManager
   Module:  PMPrinterManagerDelegate
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class PMPrinterManager;
@class PMPrinter;

/**
 * PMPrinterManagerDelegate
 *
 * Adopted by objects that want to be notified when PMPrinterManager
 * completes write operations.
 *
 * All methods are @optional so adopters only implement what they need.
 * The delegate is always called on the main thread.
 */
@protocol PMPrinterManagerDelegate <NSObject>

@optional

/* ── Write results ───────────────────────────────────────────────── */

/**
 * Called after any mutating operation (create, modify, delete,
 * pause, resume, set-enabled, set-accepting, set-shared, test page).
 * @param operation  Localized human-readable name, e.g. "Create Printer".
 * @param succeeded  YES when it was done.
 * @param error      Non-nil when succeeded is NO.
 */
- (void)printerManager:(PMPrinterManager *)manager
   didCompleteOperation:(NSString *)operation
             succeeded:(BOOL)succeeded
                 error:(NSError *)error;

@end

NS_ASSUME_NONNULL_END
