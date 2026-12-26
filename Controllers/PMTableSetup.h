/*
   Project: PrintManager
   Module:  PMTableSetup
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/** Prepares a table of a window just loaded: its columns, with these
 *  identifiers and widths, and a scroll view in `frame`, which the one of the
 *  .gorm does not have. The titles are labels of the window. */
void PMSetupTable(NSTableView *table, NSArray<NSString *> *identifiers,
                  const CGFloat *widths, NSRect frame);

NS_ASSUME_NONNULL_END
