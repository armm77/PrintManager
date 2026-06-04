/*
   Project: PrintManager
   Module:  PMOperationCoordinator
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMOperationCoordinator.h"
#import <AppKit/AppKit.h>
#import "../Managers/PMSecurityManager.h"
#import "../Managers/PMAuditLogger.h"
#import "../Models/PMMemory.h"

@implementation PMOperationCoordinator

@synthesize securityManager = _securityManager;
@synthesize auditLogger     = _auditLogger;

- (BOOL)confirmPrivilegeForOperation:(NSString *)operation
                              target:(NSString *)target
                             command:(NSString *)command
{
    return [self _authorizeOperation:operation target:target command:command];
}

- (BOOL)confirmPrivilegeForDestructiveOperation:(NSString *)operation
                                         target:(NSString *)target
                                        command:(NSString *)command
{
    return [self _authorizeOperation:operation target:target command:command];
}

- (BOOL)_authorizeOperation:(NSString *)operation
                     target:(NSString *)target
                    command:(NSString *)command
{
    /* The daemon performs the real authorization (SO_PEERCRED / lpadmin)
     * and validation. Here we only confirm the backend is available and
     * record the audit entry; the operation itself follows immediately. */
    if (![_securityManager writeOperationsEnabled]) {
        [_auditLogger logOperation:operation
                            target:target
                           command:command
                            status:@"blocked"
                           message:@"Privileged write backend is unavailable."];
        [self showMessage:NSLocalizedString(
                @"Printer administration is unavailable on this system.",
                @"Writes unavailable")
                    title:NSLocalizedString(@"Security", @"Security title")];
        return NO;
    }

    [_auditLogger logOperation:operation
                        target:target
                       command:command
                        status:@"authorized"
                       message:@"Operation dispatched to printmanagerd."];
    return YES;
}

- (void)showOperationResultWithSuccessMessage:(NSString *)successMessage
                                        error:(NSError *)error
                                        title:(NSString *)title
{
    if (error) {
        [self showMessage:[error localizedDescription] title:title];
    } else if ([successMessage length] > 0) {
        [self showMessage:successMessage title:title];
    }
}

- (void)showMessage:(NSString *)message title:(NSString *)title
{
    NSAlert *alert = [[NSAlert alloc] init];
    [alert setMessageText:(title ? title : @"PrintManager")];
    [alert setInformativeText:(message ? message : @"")];
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK button")];
    [alert runModal];
}

- (void)showScrollableText:(NSString *)text title:(NSString *)title
{
    /* NSAlert's informative text uses a non-scrolling NSTextField, which
     * smears/ghosts when the content is taller than the panel. For long
     * content (e.g. the audit log) we use a real NSTextView inside an
     * NSScrollView, which redraws correctly while scrolling. */
    NSRect frame = NSMakeRect(0, 0, 660, 440);
    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:(NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    [win setTitle:(title ? title : @"PrintManager")];
    [win setReleasedWhenClosed:NO];
    [win setMinSize:NSMakeSize(360, 240)];

    NSView  *content = [win contentView];
    NSRect   cb      = [content bounds];
    CGFloat  barH    = 44.0;

    /* OK button (bottom-right) closes the modal session. */
    NSButton *ok = [[NSButton alloc]
        initWithFrame:NSMakeRect(cb.size.width - 96, 8, 84, 28)];
    [ok setTitle:NSLocalizedString(@"OK", @"OK button")];
    if ([ok respondsToSelector:@selector(setBezelStyle:)])
        [ok setBezelStyle:NSNeXTBezelStyle];
    [ok setKeyEquivalent:@"\r"];
    [ok setAutoresizingMask:(NSViewMinXMargin | NSViewMaxYMargin)];
    [ok setTarget:NSApp];
    [ok setAction:@selector(stopModal)];
    [content addSubview:ok];

    /* Scroll view + text view fill the area above the button bar. */
    NSScrollView *scroll = [[NSScrollView alloc]
        initWithFrame:NSMakeRect(8, barH, cb.size.width - 16, cb.size.height - barH - 8)];
    [scroll setHasVerticalScroller:YES];
    [scroll setHasHorizontalScroller:NO];
    [scroll setBorderType:NSBezelBorder];
    [scroll setAutoresizingMask:(NSViewWidthSizable | NSViewHeightSizable)];

    NSSize      csize = [scroll contentSize];
    NSTextView *tv    = [[NSTextView alloc]
        initWithFrame:NSMakeRect(0, 0, csize.width, csize.height)];
    [tv setEditable:NO];
    [tv setSelectable:YES];           /* let the user copy log lines */
    [tv setRichText:NO];
    [tv setVerticallyResizable:YES];
    [tv setHorizontallyResizable:NO];
    [tv setAutoresizingMask:NSViewWidthSizable];
    [[tv textContainer] setContainerSize:NSMakeSize(csize.width, CGFLOAT_MAX)];
    [[tv textContainer] setWidthTracksTextView:YES];
    [tv setFont:[NSFont userFixedPitchFontOfSize:0.0]];
    [tv setString:(text ? text : @"")];

    [scroll setDocumentView:tv];
    [content addSubview:scroll];

    [win center];
    [NSApp runModalForWindow:win];
    [win orderOut:nil];

#if !__has_feature(objc_arc)
    [ok release];
    [tv release];
    [scroll release];
    [win release];
#endif
}

/* ── Spinning wait cursor ──────────────────────────────────────────── */

- (void)beginSpinner
{
    NSAssert([NSThread isMainThread], @"beginSpinner must be called on main thread");
    _spinnerCount++;
    if (_spinnerCount == 1)
        [NSCursor hide];
}

- (void)endSpinner
{
    NSAssert([NSThread isMainThread], @"endSpinner must be called on main thread");
    if (_spinnerCount > 0) _spinnerCount--;
    if (_spinnerCount == 0)
        [NSCursor unhide];
}

@end
