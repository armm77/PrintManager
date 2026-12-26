/*
   Project: PrintManager
   Module:  PMLocalization
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

/* PMLocalization.h
 *
 * The windows and the menu have a single .gorm file each, in English. Their
 * texts are translated after loading them, with the Windows.strings table of
 * the language in use; the texts of the code are in Localizable.strings.
 */

#import <AppKit/AppKit.h>

@class PMPrinter;

NS_ASSUME_NONNULL_BEGIN

/** Translates the title, labels, boxes and buttons of a window just loaded. */
void PMLocalizeWindow(NSWindow * _Nullable window);

/** Translates a menu and its submenus. */
void PMLocalizeMenu(NSMenu * _Nullable menu);

/** What a printer is doing and why, to show: "Paused, out of paper". */
NSString *PMPrinterStatusText(PMPrinter *printer);

/** The state of a print job ("pending", "held"…), to show. */
NSString *PMJobStatusText(NSString * _Nullable status);

NS_ASSUME_NONNULL_END
