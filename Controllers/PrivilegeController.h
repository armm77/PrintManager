/*
   Project: PrintManager
   Module:  PrivilegeController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>
#import "../Managers/PMCommandRunner.h"

@interface PrivilegeController : NSObject
{
    IBOutlet NSWindow *privilegeWindow;
    IBOutlet NSTextField *titleTextField;
    IBOutlet NSTextField *messageTextField;
    IBOutlet NSTextField *operationTextField;
    IBOutlet NSTextField *targetTextField;
    IBOutlet NSTextField *commandTextField;
    IBOutlet NSPopUpButton *methodPopUpButton;
    IBOutlet NSButton *rememberForSessionButton;
    IBOutlet NSButton *cancelButton;
    IBOutlet NSButton *continueButton;

@private
    NSInteger _modalResult;
    PMCommandPrivilegeMode _selectedPrivilegeMode;
    BOOL _rememberForSession;
}

- (NSInteger)runModalForOperation:(NSString *)operation
                           target:(NSString *)target
                          command:(NSString *)command
                    defaultMode:(PMCommandPrivilegeMode)defaultMode;

- (PMCommandPrivilegeMode)selectedPrivilegeMode;
- (BOOL)rememberForSession;

- (IBAction)cancelPrivilegeRequest:(id)sender;
- (IBAction)continuePrivilegeRequest:(id)sender;

@end
