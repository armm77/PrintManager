#import "PrintManagerController.h"
#import "PMOperationCoordinator.h"
#import "PMPrintersController.h"
#import "PMQueueController.h"
#import "PMPrinterFormController.h"
#import "PrivilegeController.h"
#import "../Managers/PMPrinterManager.h"
#import "../Managers/PMQueueManager.h"
#import "../Managers/PMSecurityManager.h"
#import "../Managers/PMAuditLogger.h"
#import "../Managers/PMDiagnosticsManager.h"
#import "../Models/PMMemory.h"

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
        _privilegeController = [[PrivilegeController alloc] init];

        /* ── Operation coordinator ────────────────────────────────── */
        _operationCoordinator = [[PMOperationCoordinator alloc] init];
        [_operationCoordinator setSecurityManager:_securityManager];
        [_operationCoordinator setAuditLogger:_auditLogger];
        [_operationCoordinator setPrivilegeController:_privilegeController];
        [_operationCoordinator setDelegate:self];

        /* ── Sub-controllers ─────────────────────────────────────── */
        _printersController = [[PMPrintersController alloc] init];
        [_printersController setPrinterManager:_printerManager];
        [_printersController setOperationCoordinator:_operationCoordinator];
        [_printersController setSecurityManager:_securityManager];

        _queueController = [[PMQueueController alloc] init];
        [_queueController setQueueManager:_queueManager];
        [_queueController setOperationCoordinator:_operationCoordinator];

        _formController = [[PMPrinterFormController alloc] init];
        [_formController setPrinterManager:_printerManager];
        [_formController setOperationCoordinator:_operationCoordinator];
        [_formController setPrintersController:_printersController];

        /* ── Manager delegates ────────────────────────────────────── */
        [_printerManager setDelegate:_printersController];
        [_queueManager   setDelegate:_queueController];

        /* ── Inter-controller notifications ──────────────────────── */
        [[NSNotificationCenter defaultCenter]
            addObserver:_formController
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
    [self stabilizePrintersMenuItem:self];
    [self performSelector:@selector(stabilizePrintersMenuItem:)
               withObject:self afterDelay:0.5];

    /* Pre-warm button image cache in background — images ready before
     * the window opens, eliminating the ~1s delay on first show. */
    [_printersController preloadButtonImages];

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

- (void)handleShowModifyPrinterWindow:(NSNotification *)notification
{
    PMPrinter *printer = [notification object];
    if (!printer) printer = [_printersController selectedPrinter];
    [_formController showModifyWindowForPrinter:printer sender:self];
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

- (void)connectPrintersMenuItemInMenu:(NSMenu *)menu
{
    if (!menu) return;
    [menu setAutoenablesItems:NO];

    NSInteger count = [menu numberOfItems];
    for (NSInteger i = 0; i < count; i++) {
        NSMenuItem *item    = [menu itemAtIndex:i];
        NSString   *title   = [item title];
        NSMenu     *submenu = [item submenu];

        if ([title isEqualToString:@"Printers"]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self];
            [item setAction:@selector(showPrintersWindow:)];
            [item setEnabled:YES];
            _printersMenuItem = item;
        }

        /* Audit log */
        if ([self isClearAuditLogMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self]; [item setAction:@selector(clearAuditLog:)]; [item setEnabled:YES];
        } else if ([self isOpenAuditLogMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self]; [item setAction:@selector(openAuditLog:)]; [item setEnabled:YES];
        } else if ([self isRevealAuditLogMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self]; [item setAction:@selector(revealAuditLog:)]; [item setEnabled:YES];
        } else if ([self isAuditLogMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self]; [item setAction:@selector(showAuditLog:)]; [item setEnabled:YES];
        }

        /* Diagnostics */
        if ([self isDiagnosticsMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self]; [item setAction:@selector(showDiagnostics:)]; [item setEnabled:YES];
            _diagnosticsMenuItem = item;
        }

        /* Security */
        if ([self isSecurityReadinessMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            [item setTarget:self]; [item setAction:@selector(showSecurityReadiness:)]; [item setEnabled:YES];
        } else if ([self isSecurityStatusMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            NSString *norm = [[[title stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString]
                stringByReplacingOccurrencesOfString:@"..." withString:@""];
            SEL action = ([norm rangeOfString:@"setup"].location != NSNotFound ||
                          [norm rangeOfString:@"config"].location != NSNotFound)
                ? @selector(showSecuritySetup:) : @selector(showSecurityStatus:);
            [item setTarget:self]; [item setAction:action]; [item setEnabled:YES];
            _securityStatusMenuItem = item;
        }

        if ([self isSecuritySessionMenuTitle:title]) {
            if (submenu) { [item setSubmenu:nil]; submenu = nil; }
            NSString *norm = [[[title stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString]
                stringByReplacingOccurrencesOfString:@"..." withString:@""];
            SEL action = ([norm rangeOfString:@"clear"].location != NSNotFound ||
                          [norm rangeOfString:@"reset"].location != NSNotFound ||
                          [norm rangeOfString:@"limpiar"].location != NSNotFound ||
                          [norm rangeOfString:@"borrar"].location != NSNotFound)
                ? @selector(clearRememberedPrivilegeMode:) : @selector(showSecuritySession:);
            [item setTarget:self]; [item setAction:action]; [item setEnabled:YES];
            _securitySessionMenuItem = item;
        }

        if (submenu) [self connectPrintersMenuItemInMenu:submenu];
    }
}

- (void)stabilizePrintersMenuItem:(id)sender
{
    [self connectPrintersMenuItemInMenu:[NSApp mainMenu]];
    if (_printersMenuItem) {
        [_printersMenuItem setTarget:self];
        [_printersMenuItem setAction:@selector(showPrintersWindow:)];
        [_printersMenuItem setEnabled:YES];
    }
    if (_diagnosticsMenuItem) {
        [_diagnosticsMenuItem setTarget:self];
        [_diagnosticsMenuItem setAction:@selector(showDiagnostics:)];
        [_diagnosticsMenuItem setEnabled:YES];
    }
    if (_securityStatusMenuItem) {
        [_securityStatusMenuItem setTarget:self];
        if ([_securityStatusMenuItem action] != @selector(showSecuritySetup:))
            [_securityStatusMenuItem setAction:@selector(showSecurityStatus:)];
        [_securityStatusMenuItem setEnabled:YES];
    }
    if (_securitySessionMenuItem) {
        [_securitySessionMenuItem setTarget:self];
        if ([_securitySessionMenuItem action] != @selector(clearRememberedPrivilegeMode:))
            [_securitySessionMenuItem setAction:@selector(showSecuritySession:)];
        [_securitySessionMenuItem setEnabled:YES];
    }
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem
{
    return YES;
}

/* ═══════════════════════════════════════════════════════════════════
   Menu-title matchers (unchanged from original)
   ═══════════════════════════════════════════════════════════════════ */

- (NSString *)normalizedMenuTitle:(NSString *)title
{
    NSString *n = [[title stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if ([n hasSuffix:@"..."]) n = [n substringToIndex:[n length] - 3];
    if ([n hasSuffix:@"\u2026"]) n = [n substringToIndex:[n length] - 1];
    return n;
}

- (BOOL)isSecurityReadinessMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"security readiness"] ||
            [n isEqualToString:@"security readiness check"] ||
            [n isEqualToString:@"readiness"] || [n isEqualToString:@"preflight"] ||
            [n isEqualToString:@"verificacion de seguridad"] ||
            [n isEqualToString:@"verificaci\u00f3n de seguridad"] ||
            [n isEqualToString:@"listo para pruebas"]);
}

- (BOOL)isSecurityStatusMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"security status"] ||
            [n isEqualToString:@"security setup"] ||
            [n isEqualToString:@"security"] ||
            [n isEqualToString:@"estado de seguridad"] ||
            [n isEqualToString:@"configuracion de seguridad"] ||
            [n isEqualToString:@"configuraci\u00f3n de seguridad"] ||
            [n isEqualToString:@"seguridad"]);
}

- (BOOL)isSecuritySessionMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"security session"] ||
            [n isEqualToString:@"privilege session"] ||
            [n isEqualToString:@"current privilege session"] ||
            [n isEqualToString:@"clear privilege session"] ||
            [n isEqualToString:@"reset privilege session"] ||
            [n isEqualToString:@"clear remembered privilege"] ||
            [n isEqualToString:@"sesion de seguridad"] ||
            [n isEqualToString:@"sesi\u00f3n de seguridad"] ||
            [n isEqualToString:@"limpiar sesion de privilegios"] ||
            [n isEqualToString:@"limpiar sesi\u00f3n de privilegios"] ||
            [n isEqualToString:@"borrar privilegio recordado"]);
}

- (BOOL)isAuditLogMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"audit log"] || [n isEqualToString:@"operation log"] ||
            [n isEqualToString:@"admin log"] ||
            [n isEqualToString:@"registro de auditor\u00eda"] ||
            [n isEqualToString:@"registro de auditoria"] ||
            [n isEqualToString:@"log de auditor\u00eda"] ||
            [n isEqualToString:@"log de auditoria"]);
}

- (BOOL)isClearAuditLogMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"clear audit log"] || [n isEqualToString:@"clear admin log"] ||
            [n isEqualToString:@"limpiar auditor\u00eda"] ||
            [n isEqualToString:@"limpiar auditoria"] ||
            [n isEqualToString:@"borrar auditor\u00eda"] ||
            [n isEqualToString:@"borrar auditoria"]);
}

- (BOOL)isOpenAuditLogMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"open audit log"] || [n isEqualToString:@"open admin log"] ||
            [n isEqualToString:@"abrir auditor\u00eda"] ||
            [n isEqualToString:@"abrir auditoria"] ||
            [n isEqualToString:@"abrir log de auditor\u00eda"] ||
            [n isEqualToString:@"abrir log de auditoria"]);
}

- (BOOL)isRevealAuditLogMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"reveal audit log"] ||
            [n isEqualToString:@"show audit log in folder"] ||
            [n isEqualToString:@"show audit log folder"] ||
            [n isEqualToString:@"mostrar auditor\u00eda"] ||
            [n isEqualToString:@"mostrar auditoria"] ||
            [n isEqualToString:@"mostrar carpeta de auditor\u00eda"] ||
            [n isEqualToString:@"mostrar carpeta de auditoria"]);
}

- (BOOL)isDiagnosticsMenuTitle:(NSString *)title
{
    NSString *n = [self normalizedMenuTitle:title];
    return ([n isEqualToString:@"diagnostics"] ||
            [n isEqualToString:@"printmanager diagnostics"] ||
            [n isEqualToString:@"environment diagnostics"] ||
            [n isEqualToString:@"diagn\u00f3stico"] ||
            [n isEqualToString:@"diagnostico"] ||
            [n isEqualToString:@"diagn\u00f3stico de entorno"] ||
            [n isEqualToString:@"diagnostico de entorno"]);
}

/* ═══════════════════════════════════════════════════════════════════
   Security actions
   ═══════════════════════════════════════════════════════════════════ */

- (IBAction)showSecurityStatus:(id)sender
{
    [_operationCoordinator showMessage:[_securityManager privilegeStatusSummary]
                                 title:NSLocalizedString(@"Security Status",
                                                         @"Security status title")];
}

- (IBAction)showSecuritySetup:(id)sender
{
    [_operationCoordinator showMessage:[_securityManager privilegeSetupInstructions]
                                 title:NSLocalizedString(@"Security Setup",
                                                         @"Security setup title")];
}

- (IBAction)showSecurityReadiness:(id)sender
{
    [_operationCoordinator showMessage:[_securityManager controlledTestingReadinessSummary]
                                 title:NSLocalizedString(@"Security Readiness",
                                                         @"Security readiness title")];
}

- (IBAction)showSecuritySession:(id)sender
{
    NSMutableString *summary = [NSMutableString string];
    [summary appendString:NSLocalizedString(@"PrintManager privilege session\n",
                                            @"Security session summary heading")];
    [summary appendString:@"\n"];
    [summary appendFormat:@"Default privilege mode: %@\n",
        [_securityManager defaultPrivilegeModeName]];
    [summary appendFormat:@"Last authorized privilege mode: %@\n",
        [_securityManager nameForPrivilegeMode:[_operationCoordinator lastPrivilegeMode]]];
    [summary appendString:NSLocalizedString(
        @"No passwords are stored by PrintManager.\n",
        @"Privilege session password note")];

    [_operationCoordinator showMessage:summary
                                 title:NSLocalizedString(@"Security Session",
                                                         @"Security session title")];
}

- (IBAction)clearRememberedPrivilegeMode:(id)sender
{
    PMCommandPrivilegeMode defaultMode = [_securityManager defaultPrivilegeMode];
    [_operationCoordinator clearRememberedPrivilegeMode];
    [self setWritePrivilegeModeOnAllManagers:defaultMode];

    [_auditLogger logOperation:@"Clear Privilege Session"
                        target:@"PrintManager"
                       command:@"session"
                 privilegeMode:defaultMode
                        status:@"success"
                       message:@"Remembered privilege mode cleared."];

    [_operationCoordinator showMessage:
        NSLocalizedString(@"The remembered privilege method for this session was cleared.",
                          @"Privilege session cleared message")
                                 title:NSLocalizedString(@"Security Session",
                                                         @"Security session title")];
}

/* ═══════════════════════════════════════════════════════════════════
   Audit log actions
   ═══════════════════════════════════════════════════════════════════ */

- (IBAction)showAuditLog:(id)sender
{
    NSString *tail = [_auditLogger tailWithMaximumLines:40];
    NSString *message;
    if ([tail length] > 0) {
        message = [NSString stringWithFormat:
            @"Audit log path:\n%@\n\nLast entries:\n%@",
            [_auditLogger logFilePath], tail];
    } else {
        message = [NSString stringWithFormat:
            @"Audit log path:\n%@\n\nNo administrative operations have been logged yet.",
            [_auditLogger logFilePath]];
    }
    [_operationCoordinator showMessage:message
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
                 privilegeMode:PMCommandPrivilegeModeNone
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
        showMessage:[_diagnosticsManager environmentDiagnosticsSummary]
              title:NSLocalizedString(@"Diagnostics", @"Diagnostics title")];
}

/* ═══════════════════════════════════════════════════════════════════
   PMWritableManager sync
   ═══════════════════════════════════════════════════════════════════ */

- (void)setWritePrivilegeModeOnAllManagers:(PMCommandPrivilegeMode)mode
{
    NSArray *managers = @[_printerManager, _queueManager];
    for (id<PMWritableManager> manager in managers)
        [manager setWritePrivilegeModeOverride:mode];
}

/* ═══════════════════════════════════════════════════════════════════
   PMOperationCoordinatorDelegate
   ═══════════════════════════════════════════════════════════════════ */

- (void)operationCoordinator:(id)coordinator
    didChangePrivilegeMode:(PMCommandPrivilegeMode)mode
{
    [self setWritePrivilegeModeOnAllManagers:mode];
}

/* ═══════════════════════════════════════════════════════════════════
   Dealloc
   ═══════════════════════════════════════════════════════════════════ */

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
