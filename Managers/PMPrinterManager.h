/*
   Project: PrintManager
   Module:  PMPrinterManager
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>
#import "PMPrinterManagerDelegate.h"

NS_ASSUME_NONNULL_BEGIN

@class PMFoundPrinter;
@class PMPrinter;
@class PMPrivilegedHelperClient;

@interface PMPrinterManager : NSObject
{
@private
    PMPrivilegedHelperClient *_privilegedHelperClient;
}

/**
 * Delegate that receives notifications after read and write operations.
 * Weak reference — the delegate is typically the owning controller.
 */
@property (nonatomic, assign) id<PMPrinterManagerDelegate> delegate;


/* ── Write operations ────────────────────────────────────────────── */

- (BOOL)createPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
                   printerDescription:(NSString *)printerDescription
                         error:(NSError * _Nullable * _Nullable)error;
- (BOOL)modifyPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
                   printerDescription:(NSString *)printerDescription
                         error:(NSError * _Nullable * _Nullable)error;
- (BOOL)deletePrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;
- (BOOL)pausePrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;
- (BOOL)resumePrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name acceptingJobs:(BOOL)accepting error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name shared:(BOOL)shared error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name paperSize:(NSString *)mediaFlag error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setDefaultPrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;

/** The printers that CUPS finds, to create one of them. It takes several
 *  seconds, so not from the main thread. nil on error. */
- (nullable NSArray<PMFoundPrinter *> *)findPrintersWithError:
    (NSError * _Nullable * _Nullable)error;

/** Reads PPD keys for a printer via the daemon (can read root-owned PPD files).
 *  Returns dict with keys: NickName, ModelName, PCFileName, DefaultPageSize */
- (NSDictionary *)readPPDForPrinterName:(NSString *)name;
/** Any user may print it: it goes straight to CUPS. */
- (BOOL)printTestPageForPrinter:(PMPrinter *)printer error:(NSError * _Nullable * _Nullable)error;

/** Reads the full PPD option set for a printer via the daemon.
 *  Returns an array of { keyword, label, default, choices } dictionaries. */
- (NSArray *)readPPDOptionsForPrinterName:(NSString *)name;

/** Applies PPD option defaults (keyword → choice keyword) to a printer. */
- (BOOL)setPrinterWithName:(NSString *)name
                   options:(NSDictionary *)options
                     error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
