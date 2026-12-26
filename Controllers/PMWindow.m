/*
   Project: PrintManager
   Module:  PMWindow
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMWindow.h"

void PMShowWindow(NSWindow *window)
{
    if (![window isVisible] && ![window isMiniaturized]) [window center];
    [window makeKeyAndOrderFront:nil];
}
