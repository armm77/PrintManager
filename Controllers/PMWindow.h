/*
   Project: PrintManager
   Module:  PMWindow
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/** Brings a window to the front, in the middle of the screen when it opens. If
 *  it is already open, it stays where the user has it. */
void PMShowWindow(NSWindow *window);

NS_ASSUME_NONNULL_END
