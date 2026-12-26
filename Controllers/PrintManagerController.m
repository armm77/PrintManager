/*
   Project: PrintManager
   Module:  PrintManagerController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PrintManagerController.h"
#import "PMOperationCoordinator.h"
#import "PMLocalization.h"
#import "PMPrintersController.h"
#import "PMQueueController.h"
#import "PMCreatePrinterController.h"
#import "PMModifyPrinterController.h"
#import "../Managers/PMPrinterManager.h"
#import "../Managers/PMQueueManager.h"
#import "../Managers/PMSecurityManager.h"
#import "../Managers/PMAuditLogger.h"
#import "../Managers/PMDiagnosticsManager.h"

/* Menu item identity. Set each item's `tag` to one of these values in
 * MainMenu.gorm; the code wires target/action by tag (see
 * wireMenuActionsInMenu:). A stable integer tag — not the localized title —
 * keeps menu dispatch language-independent. */
typedef NS_ENUM(NSInteger, PMMenuTag) {
    PMMenuTagPrinters       = 3001,
    PMMenuTagShowAuditLog   = 3002,
    PMMenuTagOpenAuditLog   = 3003,
    PMMenuTagRevealAuditLog = 3004,
    PMMenuTagClearAuditLog  = 3005,
    PMMenuTagSecurityStatus = 3006,
    PMMenuTagDiagnostics    = 3007,
};

@implementation PrintManagerController

/* ═══════════════════════════════════════════════════════════════════
   Init — create all objects, wire delegates and inject dependencies
   ═══════════════════════════════════════════════════════════════════ */

- (instancetype)init
{
    self = [super init];
    if (self) {
        /* ── Managers ─────────────────────────────────────────────── */
        _printerManager   = [[PMPrinterManager alloc] init];
        _queueManager     = [[PMQueueManager alloc] init];
        _securityManager  = [[PMSecurityManager alloc] init];
        _auditLogger      = [[PMAuditLogger alloc] init];
        _diagnosticsManager = [[PMDiagnosticsManager alloc] init];

        /* ── Operation coordinator ────────────────────────────────── */
        _operationCoordinator = [[PMOperationCoordinator alloc] init];
        [_operationCoordinator setSecurityManager:_securityManager];
        [_operationCoordinator setAuditLogger:_auditLogger];

        /* ── Sub-controllers ─────────────────────────────────────── */
        _printersController = [[PMPrintersController alloc] init];
        [_printersController setPrinterManager:_printerManager];
        [_printersController setOperationCoordinator:_operationCoordinator];
        [_printersController setSecurityManager:_securityManager];

        _queueController = [[PMQueueController alloc] init];
        [_queueController setQueueManager:_queueManager];
        [_queueController setOperationCoordinator:_operationCoordinator];

        _createController = [[PMCreatePrinterController alloc] init];
        _modifyController = [[PMModifyPrinterController alloc] init];
        for (PMPrinterFormController *form in @[ _createController, _modifyController ]) {
            [form setPrinterManager:_printerManager];
            [form setOperationCoordinator:_operationCoordinator];
            [form setPrintersController:_printersController];
        }

        /* ── Manager delegates ────────────────────────────────────── */
        [_printerManager setDelegate:_printersController];
        [_queueManager   setDelegate:_queueController];

        /* ── Inter-controller notifications ──────────────────────── */
        [[NSNotificationCenter defaultCenter]
            addObserver:self
               selector:@selector(handleShowCreatePrinterWindow:)
                   name:@"PMShowCreatePrinterWindow"
                 object:nil];

        [[NSNotificationCenter defaultCenter]
            addObserver:self
               selector:@selector(handleShowModifyPrinterWindow:)
                   name:@"PMShowModifyPrinterWindow"
                 object:nil];

        [[NSNotificationCenter defaultCenter]
            addObserver:self
               selector:@selector(handleShowQueueForPrinter:)
                   name:@"PMShowQueueForPrinter"
                 object:nil];
    }
    return self;
}

/* ═══════════════════════════════════════════════════════════════════
   NSApplicationDelegate
   ═══════════════════════════════════════════════════════════════════ */

- (void)awakeFromNib
{
    [self stabilizePrintersMenuItem:self];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    /* The menu and the Info panel, which come in PrintManager.gorm. The other
     * windows are translated when they are loaded. */
    PMLocalizeMenu([NSApp mainMenu]);
    for (NSWindow *window in [NSApp windows])
        if ([window styleMask] & NSTitledWindowMask) PMLocalizeWindow(window);

    [self stabilizePrintersMenuItem:self];
    [self performSelector:@selector(stabilizePrintersMenuItem:)
               withObject:self afterDelay:0.5];


    [self performSelector:@selector(openPrintersWindowAfterLaunch:)
               withObject:self afterDelay:0.0];
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

/* ═══════════════════════════════════════════════════════════════════
   NSWindowDelegate
   ═══════════════════════════════════════════════════════════════════ */

- (void)windowWillClose:(NSNotification *)notification
{
    if (_printersMenuItem) [_printersMenuItem setEnabled:YES];
}

/* ═══════════════════════════════════════════════════════════════════
   Notification handlers (inter-controller routing)
   ═══════════════════════════════════════════════════════════════════ */

- (void)handleShowCreatePrinterWindow:(NSNotification *)notification
{
    [_createController showWindow];
}

- (void)handleShowModifyPrinterWindow:(NSNotification *)notification
{
    PMPrinter *printer = [notification object];
    if (!printer) printer = [_printersController selectedPrinter];
    [_modifyController showPrinter:printer];
}

- (void)handleShowQueueForPrinter:(NSNotification *)notification
{
    PMPrinter *printer = [notification object];
    if (!printer) printer = [_printersController selectedPrinter];
    [_queueController showQueueForPrinter:printer];
}

/* ═══════════════════════════════════════════════════════════════════
   Printers window shortcut
   ═══════════════════════════════════════════════════════════════════ */

- (void)openPrintersWindowAfterLaunch:(id)sender
{
    @try { [_printersController showPrintersWindow:sender]; }
    @catch (NSException *e) {
        NSLog(@"Unable to open Printers window after launch: %@ — %@",
              [e name], [e reason]);
    }
}

- (IBAction)showPrintersWindow:(id)sender
{
    [self stabilizePrintersMenuItem:self];
    [_printersController showPrintersWindow:sender];
    if (_printersMenuItem) [_printersMenuItem setEnabled:YES];
    [self stabilizePrintersMenuItem:self];
}

/* ═══════════════════════════════════════════════════════════════════
   Menu wiring
   ═══════════════════════════════════════════════════════════════════ */

- (void)wireMenuActionsInMenu:(NSMenu *)menu
{
    if (!menu) return;
    [menu setAutoenablesItems:NO];

    NSInteger count = [menu numberOfItems];
    for (NSInteger i = 0; i < count; i++) {
        NSMenuItem *item    = [menu itemAtIndex:i];
        NSMenu     *submenu = [item submenu];

        /* Identify each item by its tag (set in MainMenu.gorm), never by its
         * localized title, and wire the matching action. */
        SEL action = NULL;
        switch ([item tag]) {
            case PMMenuTagPrinters:       action = @selector(showPrintersWindow:); break;
            case PMMenuTagShowAuditLog:   action = @selector(showAuditLog:);       break;
            case PMMenuTagOpenAuditLog:   action = @selector(openAuditLog:);       break;
            case PMMenuTagRevealAuditLog: action = @selector(revealAuditLog:);     break;
            case PMMenuTagClearAuditLog:  action = @selector(clearAuditLog:);      break;
            case PMMenuTagSecurityStatus: action = @selector(showSecurityStatus:); break;
            case PMMenuTagDiagnostics:    action = @selector(showDiagnostics:);    break;
            default:                      break;
        }

        if (action) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self];
            [item setAction:action];
            [item setEnabled:YES];
            if ([item tag] == PMMenuTagPrinters) _printersMenuItem = item;
        }

        if (submenu) [self wireMenuActionsInMenu:submenu];
    }
}

- (void)stabilizePrintersMenuItem:(id)sender
{
    /* Re-assert the menu wiring. GNUstep can rebuild the main menu (for
     * example after a window opens), dropping the target/action connections,
     * so we re-apply them on launch and whenever the Printers window shows. */
    [self wireMenuActionsInMenu:[NSApp mainMenu]];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem
{
    return YES;
}

/* ═══════════════════════════════════════════════════════════════════
   Security actions
   ═══════════════════════════════════════════════════════════════════ */

- (IBAction)showSecurityStatus:(id)sender
{
    [_operationCoordinator showScrollableText:[_securityManager securityStatusSummary]
                                 title:NSLocalizedString(@"Security Status",
                                                         @"Security status title")];
}

/* ═══════════════════════════════════════════════════════════════════
   Audit log actions
   ═══════════════════════════════════════════════════════════════════ */

- (IBAction)showAuditLog:(id)sender
{
    NSString *tail = [_auditLogger tailWithMaximumLines:500];
    NSString *message;
    if ([tail length] > 0) {
        message = [NSString stringWithFormat:
            NSLocalizedString(
                @"Audit log path:\n%@\n\nMost recent entries (newest last):\n\n%@",
                @"Audit log contents"),
            [_auditLogger logFilePath], tail];
    } else {
        message = [NSString stringWithFormat:
            NSLocalizedString(
                @"Audit log path:\n%@\n\nNo administrative operations have been logged yet.",
                @"Empty audit log"),
            [_auditLogger logFilePath]];
    }
    [_operationCoordinator showScrollableText:message
                                 title:NSLocalizedString(@"Audit Log", @"Audit log title")];
}

- (IBAction)clearAuditLog:(id)sender
{
    NSError *error = nil;
    if (![_auditLogger clearLogWithError:&error]) {
        [_operationCoordinator showMessage:(error
            ? [error localizedDescription]
            : NSLocalizedString(@"Unable to clear audit log.", @"Clear audit log failure"))
                                     title:NSLocalizedString(@"Audit Log", @"Audit log title")];
        return;
    }
    [_auditLogger logOperation:@"Clear Audit Log"
                        target:[_auditLogger logFilePath]
                       command:@"clear-audit-log"
                        status:@"success"
                       message:@"Audit log was cleared by user request."];
    [_operationCoordinator
        showMessage:NSLocalizedString(@"The audit log was cleared.",
                                      @"Audit log cleared message")
              title:NSLocalizedString(@"Audit Log", @"Audit log title")];
}

- (IBAction)openAuditLog:(id)sender
{
    NSError *error = nil;
    if (![_auditLogger ensureLogDirectoryWithError:&error]) {
        [_operationCoordinator showMessage:(error
            ? [error localizedDescription]
            : NSLocalizedString(@"Unable to prepare the audit log directory.",
                                @"Audit log directory failure"))
                                     title:NSLocalizedString(@"Audit Log",
                                                             @"Audit log title")];
        return;
    }
    NSString *path = [_auditLogger logFilePath];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) {
        NSData *empty = [@"" dataUsingEncoding:NSUTF8StringEncoding];
        if (![fm createFileAtPath:path contents:empty attributes:nil]) {
            [_operationCoordinator
                showMessage:NSLocalizedString(@"Unable to create the audit log file.",
                                              @"Audit log create failure")
                      title:NSLocalizedString(@"Audit Log", @"Audit log title")];
            return;
        }
    }
    if (![[NSWorkspace sharedWorkspace] openFile:path])
        [_operationCoordinator showMessage:
            [NSString stringWithFormat:
                NSLocalizedString(@"Unable to open the audit log file.\n\nPath:\n%@",
                                  @"Audit log open failure"), path]
                                     title:NSLocalizedString(@"Audit Log",
                                                             @"Audit log title")];
}

- (IBAction)revealAuditLog:(id)sender
{
    NSError *error = nil;
    if (![_auditLogger ensureLogDirectoryWithError:&error]) {
        [_operationCoordinator showMessage:(error
            ? [error localizedDescription]
            : NSLocalizedString(@"Unable to prepare the audit log directory.",
                                @"Audit log directory failure"))
                                     title:NSLocalizedString(@"Audit Log",
                                                             @"Audit log title")];
        return;
    }
    NSString *dir = [_auditLogger logDirectoryPath];
    if (![[NSWorkspace sharedWorkspace] openFile:dir])
        [_operationCoordinator showMessage:
            [NSString stringWithFormat:
                NSLocalizedString(@"Unable to open the audit log folder.\n\nPath:\n%@",
                                  @"Audit log folder open failure"), dir]
                                     title:NSLocalizedString(@"Audit Log",
                                                             @"Audit log title")];
}

/* ═══════════════════════════════════════════════════════════════════
   Diagnostics
   ═══════════════════════════════════════════════════════════════════ */

- (IBAction)showDiagnostics:(id)sender
{
    [_operationCoordinator
        showScrollableText:[_diagnosticsManager environmentDiagnosticsSummary]
              title:NSLocalizedString(@"Diagnostics", @"Diagnostics title")];
}

/* ═══════════════════════════════════════════════════════════════════
   Dealloc
   ═══════════════════════════════════════════════════════════════════ */

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
