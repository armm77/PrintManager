/*
   Project: PrintManager
   Module:  PrintManager_main
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>
#import "Controllers/PrintManagerController.h"
#import "Models/PMMemory.h"

int main(int argc, const char **argv)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        PrintManagerController *controller = [[PrintManagerController alloc] init];
        [app setDelegate:controller];

        BOOL loaded = [NSBundle loadNibNamed:@"PrintManager" owner:controller];
        if (!loaded) {
            NSLog(@"Unable to load PrintManager.gorm. Verify that Resources/PrintManager.gorm is installed in the application bundle.");
        }

        [app run];
        PM_RELEASE(controller);
    }
    return 0;
}
