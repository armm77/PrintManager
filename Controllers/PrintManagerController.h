/*
   Project: PrintManager
   Module:  PrintManagerController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>
#import "PMOperationCoordinator.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPrinterManager;
@class PMQueueManager;
@class PMPrintersController;
@class PMQueueController;
@class PMCreatePrinterController;
@class PMModifyPrinterController;
@class PMSecurityManager;
@class PMAuditLogger;
@class PMDiagnosticsManager;

/**
 * PrintManagerController — application coordinator (app delegate).
 *
 * Responsibilities :
 *   - NSApp delegate (applicationDidFinishLaunching:, windowWillClose:)
 *   - Menu validation and menu-item state
 *   - Security / privilege window actions
 *   - Audit log actions
 *   - Diagnostics action
 *   - Owns and injects dependencies into the three sub-controllers
 *
 * All printer-list, queue, and form logic has been moved to:
 *   PMPrintersController, PMQueueController, PMCreatePrinterController,
 *   PMModifyPrinterController.
 */
@interface PrintManagerController : NSObject
    <NSApplicationDelegate, NSWindowDelegate>
{
    IBOutlet NSMenuItem *_printersMenuItem;

@private
    /* ── Managers (owned here, injected into sub-controllers) ───── */
    PMPrinterManager  *_printerManager;
    PMQueueManager    *_queueManager;
    PMSecurityManager *_securityManager;
    PMAuditLogger     *_auditLogger;
    PMDiagnosticsManager *_diagnosticsManager;

    /* ── Sub-controllers ─────────────────────────────────────────── */
    PMOperationCoordinator  *_operationCoordinator;
    PMPrintersController    *_printersController;
    PMQueueController       *_queueController;
    PMCreatePrinterController *_createController;
    PMModifyPrinterController *_modifyController;

}

/* ── NSApplicationDelegate ───────────────────────────────────────── */
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (void)applicationWillTerminate:(NSNotification *)notification;

/* ── NSWindowDelegate ────────────────────────────────────────────── */
- (void)windowWillClose:(NSNotification *)notification;

/* ── Menu wiring ─────────────────────────────────────────────────── */
- (void)wireMenuActionsInMenu:(NSMenu *)menu;
- (void)stabilizePrintersMenuItem:(id)sender;
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;

/* ── Security actions ────────────────────────────────────────────── */
- (IBAction)showSecurityStatus:(id)sender;

/* ── Audit log actions ───────────────────────────────────────────── */
- (IBAction)showAuditLog:(id)sender;
- (IBAction)clearAuditLog:(id)sender;
- (IBAction)openAuditLog:(id)sender;
- (IBAction)revealAuditLog:(id)sender;

/* ── Diagnostics ─────────────────────────────────────────────────── */
- (IBAction)showDiagnostics:(id)sender;

/* ── Notification handlers (inter-controller routing) ────────────── */
- (void)handleShowCreatePrinterWindow:(NSNotification *)notification;
- (void)handleShowModifyPrinterWindow:(NSNotification *)notification;
- (void)handleShowQueueForPrinter:(NSNotification *)notification;

/* ── Printers window shortcut ─────────────────────────────────────── */
- (IBAction)showPrintersWindow:(id)sender;



@end

NS_ASSUME_NONNULL_END
