/*
   Project: PrintManager
   Module:  PMPrintersController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPrintersController.h"
#import "PMOperationCoordinator.h"
#import "PMLocalization.h"
#import "../Managers/PMPrinterManager.h"
#import "../Managers/PMCUPSClient.h"
#import "../Managers/PMSecurityManager.h"
#import "../Models/PMPrinter.h"

@interface PMPrintersController ()
- (void)setupButtonImages;
- (void)setupPrintersTable;
- (void)updateButtons;
- (void)updateDetailsForSelectedPrinter;
- (void)startRefreshTimer;
- (void)stopRefreshTimer;
- (void)_refreshPrintersInBackground;
- (void)_applyBackgroundFetchResult:(nullable NSArray *)printers
                              error:(nullable NSError *)error;
- (NSString *)listSignatureForPrinters:(NSArray *)printers;
@end

@implementation PMPrintersController

@synthesize printerManager       = _printerManager;
@synthesize operationCoordinator = _operationCoordinator;
@synthesize securityManager      = _securityManager;

- (NSArray *)printers { return [NSArray arrayWithArray:_printers]; }

- (instancetype)init
{
    self = [super init];
    if (self) {
        _printers = [[NSMutableArray alloc] init];
    }
    return self;
}

/* ── Window loading ───────────────────────────────────────────────── */

- (BOOL)loadWindowIfNeeded
{
    if (printersWindow) return YES;

    NSArray *before = [NSApp windows];

    [NSBundle loadNibNamed:@"Printers" owner:self];
    if (!printersWindow)
        [NSBundle loadNibNamed:@"Printers.gorm" owner:self];

    /* Fallback: find newly created window by title if outlet is still nil. */
    if (!printersWindow) {
        for (NSWindow *w in [NSApp windows]) {
            if ([before containsObject:w]) continue;
            NSString *t = [[w title] lowercaseString];
            if ([t rangeOfString:@"printer"].location != NSNotFound ||
                [t rangeOfString:@"impresora"].location != NSNotFound) {
                printersWindow = w;
                break;
            }
        }
    }

    if (!printersWindow) {
        NSLog(@"PMPrintersController: loaded Printers.gorm but printersWindow outlet "
              @"is still nil. Set File's Owner to PMPrintersController in Gorm.app "
              @"and connect the window to the 'printersWindow' outlet.");
    }
    PMLocalizeWindow(printersWindow);
    [printersWindow setDelegate:self];
    [self setupButtonImages];
    [self setupPrintersTable];
    [self updateButtons];
    return (printersWindow != nil);
}

- (IBAction)showPrintersWindow:(id)sender
{
    if (![self loadWindowIfNeeded]) {
        [_operationCoordinator
            showMessage:NSLocalizedString(
                @"The printers window could not be loaded. "
                @"Check Printers.gorm File Owner and outlet connections.",
                @"Printers window load error")
                  title:NSLocalizedString(@"Printers", @"Printers window title")];
        return;
    }
    [printersWindow makeKeyAndOrderFront:sender];
    [self refreshPrinters:nil];
    [self startRefreshTimer];
}

/* ── Auto-refresh timer ──────────────────────────────────────────── */

- (void)startRefreshTimer
{
    if (_refreshTimer && [_refreshTimer isValid]) return;
    _refreshTimer = [NSTimer scheduledTimerWithTimeInterval:3.0
                                                     target:self
                                                   selector:@selector(timerRefreshPrinters:)
                                                   userInfo:nil
                                                    repeats:YES];
}

- (void)stopRefreshTimer
{
    if ([_refreshTimer isValid]) [_refreshTimer invalidate];
    _refreshTimer = nil;
}

- (void)timerRefreshPrinters:(NSTimer *)timer
{
    /* Nobody is looking at a closed or miniaturized window. */
    if ([printersWindow isVisible]) [self _refreshPrintersInBackground];
}

/* Main thread only. One query at a time: modifying a printer completes half a
 * dozen operations in a row, and each one asks for the list. A request that
 * arrives during a query is attended when it ends, as its data may be older. */
- (void)_refreshPrintersInBackground
{

    if (_isFetching) { _fetchAgain = YES; return; }
    _isFetching = YES;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{

        NSError *error    = nil;
        NSArray *printers = [[PMCUPSClient sharedClient] getPrintersWithError:&error];

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_isFetching = NO;
            [self _applyBackgroundFetchResult:printers error:error];
            if (self->_fetchAgain) {
                self->_fetchAgain = NO;
                [self _refreshPrintersInBackground];
            }
        });
    });
}

- (void)_applyBackgroundFetchResult:(nullable NSArray *)printers
                              error:(nullable NSError *)error
{
    /* Called on main thread — safe to touch UI. */
    BOOL alert = _alertIfFails;
    _alertIfFails = NO;

    /* CUPS does not answer: the list stays as it was, with the reason in the
     * note, until it answers again. */
    if (!printers) {
        [statusTextField setStringValue:[error localizedDescription] ?: @""];
        _lastListSignature = nil;
        [self updateButtons];
        if (alert)
            [_operationCoordinator
                showMessage:[error localizedDescription]
                      title:NSLocalizedString(@"CUPS Error", @"CUPS error alert title")];
        return;
    }

    /* Reload only if something of what is shown has changed. */
    NSString *signature = [self listSignatureForPrinters:printers];
    if ([signature isEqualToString:_lastListSignature]) return;
    _lastListSignature = signature;

    NSString *selected = [[self selectedPrinter] name];
    [_printers setArray:printers];
    [printersTableView reloadData];

    /* The selection stays on its printer, not on its row. */
    if ([_printers count] > 0) {
        NSUInteger row = 0;
        for (NSUInteger i = 0; i < [_printers count]; i++)
            if ([[[_printers objectAtIndex:i] name] isEqualToString:selected]) row = i;
        [printersTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row]
                       byExtendingSelection:NO];
    }

    /* The selected printer may be another one now, or the same one in
     * another state. */
    [self updateDetailsForSelectedPrinter];
    [self updateButtons];
}

/* Fingerprint of everything shown in the table (Name/Type/Host) and the
 * details panel (state, message, default, URI). The list arrives sorted by
 * name from PMCUPSClient, so a stable set of printers yields a stable string. */
- (NSString *)listSignatureForPrinters:(NSArray *)printers
{
    NSMutableString *sig =
        [NSMutableString stringWithFormat:@"count=%lu\n",
                                          (unsigned long)[printers count]];
    for (PMPrinter *p in printers) {
        [sig appendFormat:@"%@\n%@\n%@\n%@\n%@\n%@\n%d|%d|%d\n----\n",
            [p name]         ? [p name]         : @"",
            [p makeAndModel] ? [p makeAndModel] : @"",
            [p displayName]  ? [p displayName]  : @"",
            [p state]        ? [p state]        : @"",
            [p stateMessage] ? [p stateMessage] : @"",
            [p deviceURI]    ? [p deviceURI]    : @"",
            [p isDefaultPrinter] ? 1 : 0,
            [p isPaused]         ? 1 : 0,
            [p isAcceptingJobs]  ? 1 : 0];
    }
    return sig;
}

/* ── NSWindowDelegate ────────────────────────────────────────────── */

- (void)windowWillClose:(NSNotification *)notification
{
    [self stopRefreshTimer];
}

- (void)setupPrintersTable
{
    [printersTableView setDataSource:self];
    [printersTableView setDelegate:self];
    [printersTableView setHeaderView:nil];
    [printersTableView setGridStyleMask:0];
    [printersTableView setIntercellSpacing:NSMakeSize(0.0, 0.0)];

    NSArray *identifiers = @[ @"Name", @"Type", @"Host" ];
    CGFloat  widths[]    = { 148.0, 131.0, 103.0 };
    for (NSUInteger i = 0; i < [identifiers count]; i++) {
        NSArray       *columns = [printersTableView tableColumns];
        NSString      *ident   = [identifiers objectAtIndex:i];
        NSTableColumn *col;
        if (i < [columns count])
            col = [columns objectAtIndex:i];
        else {
            col = [[NSTableColumn alloc] initWithIdentifier:ident];
            [printersTableView addTableColumn:col];
        }
        [col setIdentifier:ident];
        [col setWidth:widths[i]];
        [col setMinWidth:widths[i]];
        [col setMaxWidth:widths[i]];
    }

    NSRect frame = NSMakeRect(8.0, 7.0, 406.0, 127.0);
    /* The table of the .gorm has no scroll view. */
    NSView       *superview  = [printersTableView superview];
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:frame];
    [scrollView setHasVerticalScroller:YES];
    [scrollView setHasHorizontalScroller:NO];
    [scrollView setAutohidesScrollers:NO];
    [scrollView setBorderType:NSBezelBorder];
    [scrollView setAutoresizingMask:[printersTableView autoresizingMask]];
    [printersTableView removeFromSuperview];
    [printersTableView setFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    [printersTableView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [scrollView setDocumentView:printersTableView];
    [superview addSubview:scrollView];
}


- (void)setupButton:(NSButton *)button image:(NSString *)image title:(NSString *)title
{
    /* The title goes below the image. */
    [button setTitle:title];
    [button setImagePosition:NSImageAbove];
    [button setBezelStyle:NSNeXTBezelStyle];
    [button setImage:[NSImage imageNamed:image]];
}

- (void)setupButtonImages
{
    [self setupButton:queueButton image:@"queue"
                title:NSLocalizedString(@"Queue",  @"Printers toolbar Queue button")];
    [self setupButton:createButton image:@"create"
                title:NSLocalizedString(@"Create", @"Printers toolbar Create button")];
    [self setupButton:modifyButton image:@"modify"
                title:NSLocalizedString(@"Modify", @"Printers toolbar Modify button")];
    [self setupButton:testButton image:@"test"
                title:NSLocalizedString(@"Test",   @"Printers toolbar Test button")];
}

/* ── Printer selection ───────────────────────────────────────────── */

- (PMPrinter *)selectedPrinter
{
    NSInteger row = [printersTableView selectedRow];
    if (row < 0 || row >= (NSInteger)[_printers count]) return nil;
    return [_printers objectAtIndex:(NSUInteger)row];
}

- (void)updateButtons
{
    BOOL hasSelected = ([self selectedPrinter] != nil);
    BOOL isAdmin     = [_securityManager currentUserCanAdministerPrinters];

    /* Admin — all buttons active based on selection.
     * Normal user — only Queue (view jobs) and Test (print test page). */
    [createButton setEnabled:isAdmin];
    [modifyButton setEnabled:(isAdmin && hasSelected)];
    [queueButton  setEnabled:hasSelected];
    [testButton   setEnabled:hasSelected];
}

/* ── Host display name ───────────────────────────────────────────── */

- (NSString *)hostDisplayNameForPrinter:(PMPrinter *)printer
{
    NSString *uri = [printer deviceURI];
    if (![uri length]) return NSLocalizedString(@"Local", @"Host of a local printer");
    NSURL    *url  = [NSURL URLWithString:uri];
    NSString *host = [url host];
    if ([host length] > 0) return host;
    if ([uri hasPrefix:@"dnssd://"])    return @"Bonjour";
    if ([uri hasPrefix:@"usb://"])      return @"USB";
    if ([uri hasPrefix:@"parallel:"])
        return NSLocalizedString(@"Parallel", @"Host of a printer in the parallel port");
    if ([uri hasPrefix:@"serial:"])
        return NSLocalizedString(@"Serial", @"Host of a printer in a serial port");
    if ([uri hasPrefix:@"file:"])
        return NSLocalizedString(@"File", @"Host of a printer that is a file");
    NSRange sr = [uri rangeOfString:@"://"];
    if (sr.location != NSNotFound) {
        NSString *rest = [uri substringFromIndex:sr.location + sr.length];
        NSRange slash = [rest rangeOfString:@"/"];
        if (slash.location != NSNotFound) rest = [rest substringToIndex:slash.location];
        NSRange colon = [rest rangeOfString:@":"];
        if (colon.location != NSNotFound) rest = [rest substringToIndex:colon.location];
        if ([rest length] > 0) return rest;
    }
    return NSLocalizedString(@"Local", @"Host of a local printer");
}

- (IBAction)refreshPrinters:(id)sender
{
    _alertIfFails = YES;
    [self _refreshPrintersInBackground];
}

- (void)updateDetailsForSelectedPrinter
{
    PMPrinter *printer = [self selectedPrinter];
    [statusTextField setStringValue:printer ? PMPrinterStatusText(printer)
        : NSLocalizedString(@"No printer selected", @"No printer selected")];
}

/* ── IBActions ───────────────────────────────────────────────────── */

- (IBAction)createPrinter:(id)sender
{
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"PMShowCreatePrinterWindow" object:self];
}

- (IBAction)modifyPrinter:(id)sender
{
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"PMShowModifyPrinterWindow" object:[self selectedPrinter]];
}

- (IBAction)printTestPage:(id)sender
{
    NSString *name = [[self selectedPrinter] name];
    if (!name) return;
    PMPrinterManager       *manager     = _printerManager;
    PMOperationCoordinator *coordinator = _operationCoordinator;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        if ([manager printTestPageForPrinter:name error:&error]) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [coordinator showOperationResultWithSuccessMessage:nil
                                                         error:error
                                                         title:NSLocalizedString(
                                                             @"Print Test Page",
                                                             @"Test page title")];
        });
    });
}

- (IBAction)queuePrinter:(id)sender
{
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"PMShowQueueForPrinter" object:[self selectedPrinter]];
}

/* ── NSTableViewDataSource ───────────────────────────────────────── */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)[_printers count];
}

- (id)tableView:(NSTableView *)tableView
    objectValueForTableColumn:(NSTableColumn *)column
                          row:(NSInteger)row
{
    if (row < 0 || row >= (NSInteger)[_printers count]) return @"";
    PMPrinter *printer = [_printers objectAtIndex:(NSUInteger)row];
    NSString *ident = [column identifier];
    if ([ident isEqualToString:@"Name"])
        return ([printer displayName] ? [printer displayName] : [printer name]);
    if ([ident isEqualToString:@"Type"])
        return ([printer makeAndModel] ? [printer makeAndModel] : @"");
    if ([ident isEqualToString:@"Host"])
        return [self hostDisplayNameForPrinter:printer];
    return @"";
}

/* ── NSTableViewDelegate ─────────────────────────────────────────── */

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [self updateDetailsForSelectedPrinter];
    [self updateButtons];
}

/* ── PMPrinterManagerDelegate ────────────────────────────────────── */

- (void)printerManager:(PMPrinterManager *)manager
   didCompleteOperation:(NSString *)operation
             succeeded:(BOOL)succeeded
                 error:(NSError *)error
{
    /* Whoever started the operation shows its errors: showing them here too
     * would present every one of them twice. */
    if (succeeded) [self _refreshPrintersInBackground];
}

/* ── Dealloc ─────────────────────────────────────────────────────── */

- (void)dealloc
{
    [self stopRefreshTimer];
}

@end
