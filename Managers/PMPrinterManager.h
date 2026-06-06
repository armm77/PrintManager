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
#import "PMWritableManager.h"
#import "PMPrinterManagerDelegate.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPrivilegedHelperClient;

@interface PMPrinterManager : NSObject <PMWritableManager>
{
@private
    PMPrivilegedHelperClient *_privilegedHelperClient;
}

/**
 * Delegate that receives notifications after read and write operations.
 * Weak reference — the delegate is typically the owning controller.
 */
@property (nonatomic, assign) id<PMPrinterManagerDelegate> delegate;

/* ── Read operations ─────────────────────────────────────────────── */

- (NSArray *)availablePrintersWithError:(NSError * _Nullable * _Nullable)error;
- (NSString *)defaultPrinterNameWithError:(NSError * _Nullable * _Nullable)error;
- (NSArray *)availableDevicesWithError:(NSError * _Nullable * _Nullable)error;
- (NSArray *)availableDriverModelsWithError:(NSError * _Nullable * _Nullable)error;

/* ── PMWritableManager ───────────────────────────────────────────── */

- (BOOL)writeOperationsEnabled;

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
- (BOOL)setPrinterWithName:(NSString *)name enabled:(BOOL)enabled error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name acceptingJobs:(BOOL)accepting error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name shared:(BOOL)shared error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name paperSize:(NSString *)mediaFlag error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setDefaultPrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;

/** Reads PPD keys for a printer via the daemon (can read root-owned PPD files).
 *  Returns dict with keys: NickName, ModelName, PCFileName, DefaultPageSize */
- (NSDictionary *)readPPDForPrinterName:(NSString *)name;
- (BOOL)printTestPageForPrinter:(NSString *)name error:(NSError * _Nullable * _Nullable)error;

/** Reads the full PPD option set for a printer via the daemon.
 *  Returns an array of { keyword, label, default, choices } dictionaries. */
- (NSArray *)readPPDOptionsForPrinterName:(NSString *)name;

/** Applies PPD option defaults (keyword → choice keyword) to a printer. */
- (BOOL)setPrinterWithName:(NSString *)name
                   options:(NSDictionary *)options
                     error:(NSError * _Nullable * _Nullable)error;

NS_ASSUME_NONNULL_END
@end
