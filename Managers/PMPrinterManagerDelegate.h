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
@class PMDevice;

/**
 * PMPrinterManagerDelegate
 *
 * Adopted by objects that want to be notified when PMPrinterManager
 * completes read or write operations.
 *
 * All methods are @optional so adopters only implement what they need.
 * The delegate is always called on the same thread that initiated the
 * operation (main thread for UI-triggered calls).
 */
@protocol PMPrinterManagerDelegate <NSObject>

@optional

/* ── Read results ────────────────────────────────────────────────── */

/**
 * Called after -availablePrintersWithError: completes.
 * @param manager  The manager that performed the operation.
 * @param printers Array of PMPrinter objects, or nil on failure.
 * @param error    Non-nil when the operation failed.
 */
- (void)printerManager:(PMPrinterManager *)manager
    didUpdatePrinters:(NSArray *)printers
                error:(NSError *)error;

/**
 * Called after -availableDevicesWithError: and
 * -availableDriverModelsWithError: complete together.
 * @param devices  Array of PMDevice objects, or nil on failure.
 * @param models   Array of NSString driver model entries, or nil.
 * @param error    Non-nil when the operation failed.
 */
- (void)printerManager:(PMPrinterManager *)manager
    didUpdateDevices:(NSArray *)devices
              models:(NSArray *)models
               error:(NSError *)error;

/* ── Write results ───────────────────────────────────────────────── */

/**
 * Called after any mutating operation (create, modify, delete,
 * pause, resume, set-enabled, set-accepting, set-shared, test page).
 * @param operation  Localized human-readable name, e.g. "Create Printer".
 * @param succeeded  YES when the CUPS command exited with status 0.
 * @param error      Non-nil when succeeded is NO.
 */
- (void)printerManager:(PMPrinterManager *)manager
   didCompleteOperation:(NSString *)operation
             succeeded:(BOOL)succeeded
                 error:(NSError *)error;


NS_ASSUME_NONNULL_END
@end
