/*
   Project: PrintManager
   Module:  PMTestPage
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

@class PMPrinter;

NS_ASSUME_NONNULL_BEGIN

/**
 * PMTestPage
 *
 * The page to test a printer: its details followed by Resources/TestPage.ps.
 * It is PostScript, which a PostScript printer takes without the filters of
 * cups-filters.
 */
@interface PMTestPage : NSObject

/** Writes the page in a new temporary file, for the caller to delete, and
 *  returns its path; nil if it could not. `paper` is its size in points;
 *  with NSZeroSize the printer uses its own. */
+ (nullable NSString *)writePageForPrinter:(PMPrinter *)printer
                                     paper:(NSSize)paper;

@end

NS_ASSUME_NONNULL_END
