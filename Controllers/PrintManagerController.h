#import <AppKit/AppKit.h>
#import "../Managers/PMCommandRunner.h"
#import "../Managers/PMWritableManager.h"
#import "PMOperationCoordinator.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPrinterManager;
@class PMQueueManager;
@class PMPrintersController;
@class PMQueueController;
@class PMPrinterFormController;
@class PrivilegeController;
@class PMSecurityManager;
@class PMAuditLogger;
@class PMDiagnosticsManager;

/**
 * PrintManagerController — application coordinator (app delegate).
 *
 * Responsibilities after Fase 4 refactoring:
 *   - NSApp delegate (applicationDidFinishLaunching:, windowWillClose:)
 *   - Menu validation and menu-item state
 *   - Security / privilege window actions
 *   - Audit log actions
 *   - Diagnostics action
 *   - Owns and injects dependencies into the three sub-controllers
 *
 * All printer-list, queue, and form logic has been moved to:
 *   PMPrintersController, PMQueueController, PMPrinterFormController.
 */
@interface PrintManagerController : NSObject
    <NSApplicationDelegate, NSWindowDelegate, PMOperationCoordinatorDelegate>
{
    /* ── Menu items wired in MainMenu.gorm ──────────────────────── */
    IBOutlet NSMenuItem *_printersMenuItem;
    IBOutlet NSMenuItem *_securityStatusMenuItem;
    IBOutlet NSMenuItem *_securitySessionMenuItem;
    IBOutlet NSMenuItem *_diagnosticsMenuItem;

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
    PMPrinterFormController *_formController;

    /* ── Legacy privilege plumbing (forwarded to coordinator) ────── */
    PrivilegeController *_privilegeController;
}

/* ── NSApplicationDelegate ───────────────────────────────────────── */
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (void)applicationWillTerminate:(NSNotification *)notification;

/* ── NSWindowDelegate ────────────────────────────────────────────── */
- (void)windowWillClose:(NSNotification *)notification;

/* ── Menu wiring ─────────────────────────────────────────────────── */
- (void)connectPrintersMenuItemInMenu:(NSMenu *)menu;
- (void)stabilizePrintersMenuItem:(id)sender;
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;

/* ── Security actions ────────────────────────────────────────────── */
- (IBAction)showSecurityStatus:(id)sender;
- (IBAction)showSecuritySetup:(id)sender;
- (IBAction)showSecurityReadiness:(id)sender;
- (IBAction)showSecuritySession:(id)sender;
- (IBAction)clearRememberedPrivilegeMode:(id)sender;

/* ── Audit log actions ───────────────────────────────────────────── */
- (IBAction)showAuditLog:(id)sender;
- (IBAction)clearAuditLog:(id)sender;
- (IBAction)openAuditLog:(id)sender;
- (IBAction)revealAuditLog:(id)sender;

/* ── Diagnostics ─────────────────────────────────────────────────── */
- (IBAction)showDiagnostics:(id)sender;

/* ── Notification handlers (inter-controller routing) ────────────── */
- (void)handleShowModifyPrinterWindow:(NSNotification *)notification;
- (void)handleShowQueueForPrinter:(NSNotification *)notification;

/* ── Printers window shortcut ─────────────────────────────────────── */
- (IBAction)showPrintersWindow:(id)sender;

/* ── PMWritableManager sync ──────────────────────────────────────── */
- (void)setWritePrivilegeModeOnAllManagers:(PMCommandPrivilegeMode)mode;


NS_ASSUME_NONNULL_END
@end
