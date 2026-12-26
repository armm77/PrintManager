/*
   Project: PrintManager
   Module:  PMFoundPrinter
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMFoundPrinter
 *
 * A printer that CUPS has found, on the network or on a port of the computer,
 * and that may be created.
 */
@interface PMFoundPrinter : NSObject

@property (nonatomic, copy, readonly) NSString *URI;
/** Make and model: "HP LaserJet M1536dnf MFP". */
@property (nonatomic, copy, readonly) NSString *model;
@property (nonatomic, copy, readonly) NSString *location;
/** The languages it understands, such as "POSTSCRIPT", in capitals. */
@property (nonatomic, copy, readonly) NSArray<NSString *> *languages;

/** One of those of the reply of printmanagerd to find-printers; nil if it has
 *  no address. */
+ (nullable instancetype)printerWithDictionary:(NSDictionary *)dictionary;

/** Where it is: its host, or "USB" or "Bonjour" for those without one. */
@property (nonatomic, readonly) NSString *place;

/** A name for it that CUPS takes: "HP_LaserJet_M1536dnf_MFP". */
@property (nonatomic, readonly) NSString *proposedName;

@end

NS_ASSUME_NONNULL_END
