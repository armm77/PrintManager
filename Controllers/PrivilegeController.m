/*
   Project: PrintManager
   Module:  PrivilegeController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PrivilegeController.h"
#import "../Models/PMMemory.h"

@implementation PrivilegeController

- (instancetype)init
{
    self = [super init];
    if (self) {
        _modalResult = NSCancelButton;
        _selectedPrivilegeMode = PMCommandPrivilegeModeNone;
        _rememberForSession = NO;
    }
    return self;
}

- (BOOL)loadPrivilegePanelIfNeeded
{
    if (privilegeWindow) return YES;

    NSArray *beforeWindows = [NSApp windows];
    BOOL loadedPrivilege = [NSBundle loadNibNamed:@"Privilege" owner:self];
    if (!loadedPrivilege) {
        NSLog(@"Unable to load Privilege.gorm with +loadNibNamed:. Trying explicit bundle path.");
        NSString *path = [[NSBundle mainBundle] pathForResource:@"Privilege" ofType:@"gorm"];
        if (path) {
            NSDictionary *externalNameTable = [NSDictionary dictionaryWithObject:self forKey:@"NSOwner"];
            loadedPrivilege = [NSBundle loadNibFile:path externalNameTable:externalNameTable withZone:NULL];
        }
    }

    if (!loadedPrivilege) {
        NSLog(@"Unable to load Privilege.gorm. Verify that Resources/Privilege.gorm is installed in the application resources.");
        return NO;
    }

    if (!privilegeWindow) {
        NSArray *afterWindows = [NSApp windows];
        NSEnumerator *enumerator = [afterWindows objectEnumerator];
        NSWindow *window = nil;
        while ((window = [enumerator nextObject])) {
            if (![beforeWindows containsObject:window] &&
                ([[window title] rangeOfString:@"Privilege"].location != NSNotFound ||
                 [[window title] rangeOfString:@"Authentication"].location != NSNotFound ||
                 [[window title] rangeOfString:@"Authorization"].location != NSNotFound)) {
                privilegeWindow = window;
                break;
            }
        }
    }

    if (!privilegeWindow) {
        NSLog(@"Privilege.gorm loaded, but privilegeWindow is not connected and no privilege window was found.");
        return NO;
    }

    [privilegeWindow setReleasedWhenClosed:NO];

    if (methodPopUpButton && [methodPopUpButton numberOfItems] == 0) {
        [methodPopUpButton addItemWithTitle:NSLocalizedString(@"Current user", @"Privilege current user")];
        [methodPopUpButton addItemWithTitle:@"sudo"];
        [methodPopUpButton addItemWithTitle:@"pkexec"];
    }

    return YES;
}

- (void)selectPrivilegeMode:(PMCommandPrivilegeMode)mode
{
    _selectedPrivilegeMode = mode;
    if (!methodPopUpButton) return;

    NSString *title = @"Current user";
    if (mode == PMCommandPrivilegeModeSudo) title = @"sudo";
    else if (mode == PMCommandPrivilegeModePkexec) title = @"pkexec";

    if ([methodPopUpButton indexOfItemWithTitle:title] >= 0) {
        [methodPopUpButton selectItemWithTitle:title];
    } else if ([methodPopUpButton numberOfItems] > 0) {
        [methodPopUpButton selectItemAtIndex:0];
    }
}

- (PMCommandPrivilegeMode)privilegeModeFromPopup
{
    if (!methodPopUpButton) return _selectedPrivilegeMode;

    NSString *title = [[methodPopUpButton selectedItem] title];
    if ([title caseInsensitiveCompare:@"sudo"] == NSOrderedSame) return PMCommandPrivilegeModeSudo;
    if ([title caseInsensitiveCompare:@"pkexec"] == NSOrderedSame) return PMCommandPrivilegeModePkexec;
    return PMCommandPrivilegeModeNone;
}

- (NSInteger)runModalForOperation:(NSString *)operation
                           target:(NSString *)target
                          command:(NSString *)command
                      defaultMode:(PMCommandPrivilegeMode)defaultMode
{
    if (![self loadPrivilegePanelIfNeeded]) return NSCancelButton;

    _modalResult = NSCancelButton;
    _rememberForSession = NO;
    [self selectPrivilegeMode:defaultMode];

    if (titleTextField) {
        [titleTextField setStringValue:NSLocalizedString(@"Authentication Required", @"Privilege dialog title")];
    }
    if (messageTextField) {
        [messageTextField setStringValue:NSLocalizedString(@"This operation requires administrator privileges.", @"Privilege dialog message")];
    }
    if (operationTextField) {
        [operationTextField setStringValue:(operation ? operation : @"")];
    }
    if (targetTextField) {
        [targetTextField setStringValue:(target ? target : @"")];
    }
    if (commandTextField) {
        [commandTextField setStringValue:(command ? command : @"")];
    }
    if (rememberForSessionButton) {
        [rememberForSessionButton setState:NSOffState];
    }

    [privilegeWindow center];
    [privilegeWindow makeKeyAndOrderFront:self];
    [NSApp runModalForWindow:privilegeWindow];
    [privilegeWindow orderOut:self];

    return _modalResult;
}

- (PMCommandPrivilegeMode)selectedPrivilegeMode
{
    return _selectedPrivilegeMode;
}

- (BOOL)rememberForSession
{
    return _rememberForSession;
}

- (IBAction)cancelPrivilegeRequest:(id)sender
{
    _modalResult = NSCancelButton;
    [NSApp stopModal];
}

- (IBAction)continuePrivilegeRequest:(id)sender
{
    _selectedPrivilegeMode = [self privilegeModeFromPopup];
    _rememberForSession = (rememberForSessionButton && [rememberForSessionButton state] == NSOnState);
    _modalResult = NSOKButton;
    [NSApp stopModal];
}

@end
