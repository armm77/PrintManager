/*
   Project: PrintManager
   Module:  PMModelCatalog
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>
#import "../Models/PMDriver.h"
#import "../Models/PMFoundPrinter.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * PMModelCatalog
 *
 * The drivers to choose from in Create and Modify.
 *
 * CUPS may take 30 s to list them, so nobody waits for it: the last list is
 * kept in memory and in ~/.cache/printmanager/ppd-catalog.json, and is renewed
 * in the background when it is older than 24 h. The first time, and until CUPS
 * answers, there is a short built-in one.
 */
@interface PMModelCatalog : NSObject

/** The drivers, sorted by name. From any thread; it never waits for CUPS. */
+ (NSArray<PMDriver *> *)drivers;

/** The makes of some drivers, sorted. */
+ (NSArray<NSString *> *)makesOfDrivers:(NSArray<PMDriver *> *)drivers;

/** The make of the driver that a printer has, to propose it: by its name, by
 *  the file it says it comes from or by the address. nil if not known. */
+ (nullable NSString *)makeOfDriverNamed:(NSString *)name
                                    file:(NSString *)file
                                     URI:(NSString *)uri
                               inDrivers:(NSArray<PMDriver *> *)drivers;

/** The driver of a printer that has been found: the one for its model or, if
 *  there is none, a generic one of a language it understands. nil if there is
 *  neither. */
+ (nullable PMDriver *)driverForPrinter:(PMFoundPrinter *)printer
                              inDrivers:(NSArray<PMDriver *> *)drivers;

@end


NS_ASSUME_NONNULL_END
