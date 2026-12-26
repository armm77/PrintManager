/*
   Project: PrintManager
   Module:  PMDriver
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMDriver
 *
 * A driver that a printer may use.
 */
@interface PMDriver : NSObject

/** "key TAB make TAB name", as printmanagerd and the saved list have it. */
@property (nonatomic, copy, readonly) NSString *entry;

/** What CUPS calls it, such as "drv:///sample.drv/laserjet.ppd". Empty for
 *  the one that a printer already has, which need not be sent. */
@property (nonatomic, copy, readonly) NSString *key;

@property (nonatomic, copy, readonly) NSString *make;
@property (nonatomic, copy, readonly) NSString *name;

/** nil if the entry has no key. */
+ (nullable instancetype)driverWithEntry:(NSString *)entry;

/** The one that a printer already has, with the text to show for it. */
+ (instancetype)installedDriverWithTitle:(NSString *)title;

/** The file of a key or path, without folder or extension: "laserjet". */
+ (NSString *)baseNameOfFile:(nullable NSString *)file;

@end

NS_ASSUME_NONNULL_END
