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
#import "../Managers/PMPrinterManager.h"
#import "../Managers/PMCUPSClient.h"
#import "../Managers/PMSecurityManager.h"
#import "../Models/PMPrinter.h"
#import "../Models/PMMemory.h"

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
    return (printersWindow != nil);
}

- (void)openWindowAfterLaunch:(id)sender
{
    @try { [self showPrintersWindow:sender]; }
    @catch (NSException *e) {
        NSLog(@"Unable to open Printers window: %@ — %@", [e name], [e reason]);
    }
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
    /* Load images before showing — avoids the ~1s delay where
     * buttons appear without images after the window becomes visible */
    [self setupButtonImages];
    [printersWindow makeKeyAndOrderFront:sender];
    [printersWindow setDelegate:self];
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
    /* Only fetch when the window is actually visible. */
    if (!printersWindow || ![printersWindow isVisible]) return;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        /* Fetch directly from the CUPS client (not via the manager), so the
         * poll does NOT notify the manager delegate. The delegate callback
         * reloads the table unconditionally — and would do so here on this
         * background queue — which is exactly the per-tick flicker we want to
         * remove. The conditional reload happens on the main thread below. */
        NSError *error    = nil;
        NSArray *printers = [[PMCUPSClient sharedClient] getPrintersWithError:&error];
        NSArray *result   = printers ? printers : [NSArray array];

        dispatch_async(dispatch_get_main_queue(), ^{
            [self _applyBackgroundFetchResult:result];
        });
    });
}

- (void)_applyBackgroundFetchResult:(NSArray *)printers
{
    /* Called on main thread — safe to touch UI. */
    if (![printersWindow isVisible]) return;

    /* Reload only if the visible content actually changed. The signature
       covers every field shown in the table and details panel, so a state
       change (idle→printing, paused, default, accepting, URI) is detected
       even when the set of printer names is unchanged — which plain
       -isEqualToArray: (PMPrinter compares by name only) would have missed. */
    NSString *signature = [self listSignatureForPrinters:printers];
    if ([signature isEqualToString:(_lastListSignature ? _lastListSignature : @"")])
        return;

    NSInteger previousRow = printersTableView ? [printersTableView selectedRow] : -1;
    NSString *previousName = nil;
    if (previousRow >= 0 && previousRow < (NSInteger)[_printers count])
        previousName = [[_printers objectAtIndex:(NSUInteger)previousRow] name];

    [_printers removeAllObjects];
    [_printers addObjectsFromArray:printers];

#if !__has_feature(objc_arc)
    [signature retain];
    [_lastListSignature release];
#endif
    _lastListSignature = signature;

    /* Reload only the NSTableView — nothing else. */
    if (printersTableView && [printersTableView isKindOfClass:[NSTableView class]]) {
        [printersTableView reloadData];

        /* Restore selection by printer name if possible. */
        NSInteger newRow = -1;
        if ([previousName length] > 0) {
            for (NSUInteger i = 0; i < [_printers count]; i++) {
                if ([[[_printers objectAtIndex:i] name] isEqualToString:previousName]) {
                    newRow = (NSInteger)i;
                    break;
                }
            }
        }
        if (newRow >= 0)
            [printersTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)newRow]
                             byExtendingSelection:NO];
        else if ([_printers count] > 0 && [printersTableView selectedRow] < 0)
            [printersTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0]
                             byExtendingSelection:NO];
    }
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
        [sig appendFormat:@"%@\n%@\n%@\n%@\n%@\n%d|%d|%d\n----\n",
            [p name]         ? [p name]         : @"",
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

/* ── Table setup ─────────────────────────────────────────────────── */

- (void)ensurePrintersTableColumnsIfNeeded
{
    if (!printersTableView ||
        ![printersTableView isKindOfClass:[NSTableView class]]) return;

    /* Always wire dataSource and delegate to self — critical after GORM
       owner change, because the nib connection may have been lost. */
    [printersTableView setDataSource:self];
    [printersTableView setDelegate:self];

    if ([printersTableView respondsToSelector:@selector(setHeaderView:)])
        [printersTableView setHeaderView:nil];
    if ([printersTableView respondsToSelector:@selector(setGridStyleMask:)])
        [printersTableView setGridStyleMask:0];
    if ([printersTableView respondsToSelector:@selector(setIntercellSpacing:)])
        [printersTableView setIntercellSpacing:NSMakeSize(0.0, 0.0)];

    if ([[printersTableView tableColumns] count] == 0) {
        NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"Name"];
        [printersTableView addTableColumn:nameColumn];
#if !__has_feature(objc_arc)
        [nameColumn release];
#endif
        NSTableColumn *typeColumn = [[NSTableColumn alloc] initWithIdentifier:@"Type"];
        [printersTableView addTableColumn:typeColumn];
#if !__has_feature(objc_arc)
        [typeColumn release];
#endif
        NSTableColumn *hostColumn = [[NSTableColumn alloc] initWithIdentifier:@"Host"];
        [printersTableView addTableColumn:hostColumn];
#if !__has_feature(objc_arc)
        [hostColumn release];
#endif
    }

    NSArray *columns     = [printersTableView tableColumns];
    NSArray *identifiers = [NSArray arrayWithObjects:@"Name", @"Type", @"Host", nil];
    CGFloat  widths[]    = { 148.0, 131.0, 103.0 };
    NSUInteger max       = MIN([columns count], (NSUInteger)3);

    for (NSUInteger i = 0; i < max; i++) {
        NSTableColumn *col = [columns objectAtIndex:i];
        NSString      *ident = [identifiers objectAtIndex:i];
        [col setIdentifier:ident];
        [col setWidth:widths[i]];
        [col setMinWidth:widths[i]];
        [col setMaxWidth:widths[i]];
        if ([col headerCell]) [[col headerCell] setStringValue:ident];
    }
}

- (void)ensurePrintersTableFrameAndScrollViewIfNeeded
{
    if (!printersTableView ||
        ![printersTableView isKindOfClass:[NSTableView class]]) return;

    NSRect frame = NSMakeRect(8.0, 7.0, 406.0, 127.0);
    NSScrollView *scrollView = nil;
    NSView *ancestor = [printersTableView superview];
    while (ancestor) {
        if ([ancestor isKindOfClass:[NSScrollView class]]) {
            scrollView = (NSScrollView *)ancestor; break;
        }
        ancestor = [ancestor superview];
    }

    if (scrollView) {
        [scrollView setFrame:frame];
        [scrollView setHasVerticalScroller:YES];
        [scrollView setHasHorizontalScroller:NO];
        [scrollView setAutohidesScrollers:NO];
        [scrollView setBorderType:NSBezelBorder];
        [printersTableView setFrame:NSMakeRect(0,0,frame.size.width,frame.size.height)];
        return;
    }

    NSView *superview = [printersTableView superview];
    if (!superview) return;

    NSScrollView *runtimeScrollView = [[NSScrollView alloc] initWithFrame:frame];
    [runtimeScrollView setHasVerticalScroller:YES];
    [runtimeScrollView setHasHorizontalScroller:NO];
    [runtimeScrollView setAutohidesScrollers:NO];
    [runtimeScrollView setBorderType:NSBezelBorder];
    [runtimeScrollView setAutoresizingMask:[printersTableView autoresizingMask]];
    PM_RETAIN(printersTableView);
    [printersTableView removeFromSuperview];
    [printersTableView setFrame:NSMakeRect(0,0,frame.size.width,frame.size.height)];
    [printersTableView setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
    [runtimeScrollView setDocumentView:printersTableView];
    [superview addSubview:runtimeScrollView];
}

/* ── Button images ───────────────────────────────────────────────── */

- (NSString *)findResourceImageNamed:(NSString *)name inDirectory:(NSString *)dir
{
    NSArray *exts = [NSArray arrayWithObjects:@"tiff", @"png", nil];
    NSBundle *bundle = [NSBundle mainBundle];
    for (NSString *ext in exts) {
        NSString *path = [bundle pathForResource:name ofType:ext inDirectory:dir];
        if (path) return path;
    }
    return nil;
}

- (NSString *)pathForButtonImageNamed:(NSString *)imageName
{
    if ([imageName length] == 0) return nil;
    NSMutableArray *candidates = [NSMutableArray arrayWithObject:imageName];
    if ([imageName isEqualToString:@"modify"])
        [candidates addObjectsFromArray:@[@"Modify"]];
    else if ([imageName isEqualToString:@"create"])
        [candidates addObjectsFromArray:@[@"Create"]];
    else if ([imageName isEqualToString:@"test"])
        [candidates addObjectsFromArray:@[@"Test"]];
    else if ([imageName isEqualToString:@"queue"])
        [candidates addObjectsFromArray:@[@"Queue"]];

    NSArray *dirs = @[@"", @"Printers.gorm", @"Resources", @"Resources/Printers.gorm"];
    for (NSString *cand in candidates) {
        for (NSString *dir in dirs) {
            NSString *path = [self findResourceImageNamed:cand inDirectory:dir];
            if (path) return path;
        }
    }
    return nil;
}

- (NSImage *)buttonImageNamed:(NSString *)imageName
{
    if ([imageName length] == 0) return nil;

    /* Cache keyed by image name — avoids repeated disk I/O for the same image.
     * Protected by sCacheLock: preloadButtonImages writes from a background
     * thread, buttonImageNamed: reads from the main thread. */
    static NSMutableDictionary *sCache     = nil;
    static NSLock              *sCacheLock = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sCache     = [NSMutableDictionary dictionary];
        sCacheLock = [[NSLock alloc] init];
    });

    [sCacheLock lock];
    NSImage *cached = [sCache objectForKey:imageName];
    [sCacheLock unlock];
    if (cached) return cached;

    NSString *path = [self pathForButtonImageNamed:imageName];
    NSImage *img = nil;
    if (path) {
        img = [[NSImage alloc] initWithContentsOfFile:path];
        if (img && [img respondsToSelector:@selector(setName:)])
            [img setName:[NSString stringWithFormat:@"PMPrinterBtn_%@", imageName]];
    }
    if (!img) img = [NSImage imageNamed:imageName];
    if (!img) img = [NSImage imageNamed:[imageName stringByAppendingString:@".tiff"]];

    if (img) {
        [sCacheLock lock];
        [sCache setObject:img forKey:imageName];
        [sCacheLock unlock];
    }
    return img;
}

/** Pre-warm the image cache in a background thread.
 *  Call this at app launch so images are ready before the window opens. */
- (void)preloadButtonImages
{
    NSArray *names = @[@"queue", @"create", @"modify", @"test"];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        for (NSString *name in names) {
            NSString *path = [self pathForButtonImageNamed:name];
            if (!path) continue;
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
            if (!img) continue;
            if ([img respondsToSelector:@selector(setName:)])
                [img setName:[NSString stringWithFormat:@"PMPrinterBtn_%@", name]];
            /* Store in cache on main thread to avoid data races */
            dispatch_async(dispatch_get_main_queue(), ^{
                (void)[self buttonImageNamed:name]; /* warms the static cache */
            });
        }
    });
}

- (void)setupButtonImages
{
    /* Each entry: button ivar → { image name, localized title } */
    NSArray *configs = @[
        @[queueButton  ? queueButton  : [NSNull null], @"queue",
          NSLocalizedString(@"Queue",  @"Printers toolbar Queue button")],
        @[createButton ? createButton : [NSNull null], @"create",
          NSLocalizedString(@"Create", @"Printers toolbar Create button")],
        @[modifyButton ? modifyButton : [NSNull null], @"modify",
          NSLocalizedString(@"Modify", @"Printers toolbar Modify button")],
        @[testButton   ? testButton   : [NSNull null], @"test",
          NSLocalizedString(@"Test",   @"Printers toolbar Test button")],
    ];

    for (NSArray *cfg in configs) {
        id buttonObj = cfg[0];
        if ([buttonObj isKindOfClass:[NSNull class]]) continue;
        NSButton *button = (NSButton *)buttonObj;
        NSString *imgName = cfg[1];
        NSString *title   = cfg[2];

        /* Title below image — same layout as the original Printers.gorm buttons */
        [button setTitle:title];
        [button setImagePosition:NSImageAbove];
        if ([button respondsToSelector:@selector(setBezelStyle:)])
            [button setBezelStyle:NSNeXTBezelStyle];

        NSImage *img = [self buttonImageNamed:imgName];
        if (img) [button setImage:img];

        if ([button respondsToSelector:@selector(setNeedsDisplay:)])
            [button setNeedsDisplay:YES];
    }
}

/* ── Printer selection ───────────────────────────────────────────── */

- (PMPrinter *)selectedPrinter
{
    if (!printersTableView ||
        ![printersTableView isKindOfClass:[NSTableView class]]) return nil;
    NSInteger row = [printersTableView selectedRow];
    if (row < 0 || row >= (NSInteger)[_printers count]) return nil;
    return [_printers objectAtIndex:(NSUInteger)row];
}

/* ── Administrative buttons ──────────────────────────────────────── */

- (void)setAdministrativeButtonsEnabled:(BOOL)enabled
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
    if (![uri length]) return @"Local";
    NSURL    *url  = [NSURL URLWithString:uri];
    NSString *host = [url host];
    if ([host length] > 0) return host;
    if ([uri hasPrefix:@"dnssd://"])    return @"Bonjour";
    if ([uri hasPrefix:@"usb://"])      return @"USB";
    if ([uri hasPrefix:@"parallel://"]) return @"Parallel";
    if ([uri hasPrefix:@"serial://"])   return @"Serial";
    if ([uri hasPrefix:@"file://"])     return @"File";
    NSRange sr = [uri rangeOfString:@"://"];
    if (sr.location != NSNotFound) {
        NSString *rest = [uri substringFromIndex:sr.location + sr.length];
        NSRange slash = [rest rangeOfString:@"/"];
        if (slash.location != NSNotFound) rest = [rest substringToIndex:slash.location];
        NSRange colon = [rest rangeOfString:@":"];
        if (colon.location != NSNotFound) rest = [rest substringToIndex:colon.location];
        if ([rest length] > 0) return rest;
    }
    return @"Local";
}

/* ── Refresh ─────────────────────────────────────────────────────── */

- (IBAction)refreshPrinters:(id)sender
{
    /* If the tableView outlet is nil (GORM not yet reconnected),
       search for it inside the printers window. */
    if ((!printersTableView || ![printersTableView isKindOfClass:[NSTableView class]])
        && printersWindow) {
        NSView *content = [printersWindow contentView];
        for (NSView *sub in [content subviews]) {
            if ([sub isKindOfClass:[NSScrollView class]]) {
                NSView *doc = [(NSScrollView *)sub documentView];
                if ([doc isKindOfClass:[NSTableView class]]) {
                    printersTableView = (NSTableView *)doc;
                    break;
                }
            }
            if ([sub isKindOfClass:[NSTableView class]]) {
                printersTableView = (NSTableView *)sub;
                break;
            }
        }
    }

    NSError  *error    = nil;
    NSArray  *printers = [_printerManager availablePrintersWithError:&error];
    [_printers removeAllObjects];
    if (printers) [_printers addObjectsFromArray:printers];

    /* Pre-fetch PPD model list in background if printers exist.
     * When the user opens the Create window, models will already be
     * cached — the popup appears instantly with no loading delay.
     * No-op when cache is still valid (TTL = PM_MODELS_CACHE_TTL_SECONDS). */
    if ([printers count] > 0)
        [[PMCUPSClient sharedClient] prefetchModelsIfNeeded];

    if (printersTableView && [printersTableView isKindOfClass:[NSTableView class]]) {
        [self ensurePrintersTableColumnsIfNeeded];
        [self ensurePrintersTableFrameAndScrollViewIfNeeded];
        [printersTableView reloadData];
        if ([_printers count] > 0 && [printersTableView selectedRow] < 0)
            [printersTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0]
                             byExtendingSelection:NO];
    }

    if (error)
        [_operationCoordinator
            showMessage:[error localizedDescription]
                  title:NSLocalizedString(@"CUPS Error", @"CUPS error alert title")];

    [self updateDetailsForSelectedPrinter];
    [self setAdministrativeButtonsEnabled:YES];
}

- (void)updateDetailsForSelectedPrinter
{
    PMPrinter *printer = [self selectedPrinter];
    if (!printer) {
        [statusTextField       setStringValue:NSLocalizedString(@"No printer selected",
                                                                @"No printer selected")];
        [defaultPrinterTextField setStringValue:@""];
        [deviceURITextField    setStringValue:@""];
        return;
    }
    [statusTextField  setStringValue:([printer stateMessage]
        ? [printer stateMessage] : [printer state])];
    [defaultPrinterTextField setStringValue:([printer isDefaultPrinter]
        ? NSLocalizedString(@"Default", @"Default printer label") : @"")];
    [deviceURITextField setStringValue:([printer deviceURI] ? [printer deviceURI] : @"")];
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
    PMPrinter *printer = [self selectedPrinter];
    if (!printer) return;
    NSString *name = [printer name];
    NSError *error = nil;
    BOOL ok = [_printerManager printTestPageForPrinter:name error:&error];
    if (!ok)
        [_operationCoordinator
            showOperationResultWithSuccessMessage:nil
                                            error:error
                                            title:NSLocalizedString(@"Print Test Page",
                                                                    @"Test page title")];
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
        return ([printer state] ? [printer state] : @"");
    if ([ident isEqualToString:@"Host"])
        return [self hostDisplayNameForPrinter:printer];
    return @"";
}

/* ── NSTableViewDelegate ─────────────────────────────────────────── */

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [self updateDetailsForSelectedPrinter];
    [self setAdministrativeButtonsEnabled:YES];
}

/* ── PMPrinterManagerDelegate ────────────────────────────────────── */

- (void)printerManager:(PMPrinterManager *)manager
    didUpdatePrinters:(NSArray *)printers
                error:(NSError *)error
{
    [_printers removeAllObjects];
    if (printers) [_printers addObjectsFromArray:printers];

    if (printersTableView && [printersTableView isKindOfClass:[NSTableView class]]) {
        [self ensurePrintersTableColumnsIfNeeded];
        [self ensurePrintersTableFrameAndScrollViewIfNeeded];
        [printersTableView reloadData];
        if ([_printers count] > 0 && [printersTableView selectedRow] < 0)
            [printersTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0]
                             byExtendingSelection:NO];
    }
    if (error)
        [_operationCoordinator
            showMessage:[error localizedDescription]
                  title:NSLocalizedString(@"CUPS Error", @"CUPS error alert title")];
    [self updateDetailsForSelectedPrinter];
    [self setAdministrativeButtonsEnabled:YES];
}

- (void)printerManager:(PMPrinterManager *)manager
    didUpdateDevices:(NSArray *)devices
              models:(NSArray *)models
               error:(NSError *)error { /* handled by PMPrinterFormController */ }

- (void)printerManager:(PMPrinterManager *)manager
   didCompleteOperation:(NSString *)operation
             succeeded:(BOOL)succeeded
                 error:(NSError *)error
{
    /* PMPrinterFormController handles its own success/failure messaging
     * for Create and Modify flows. Here we only surface errors so they
     * are never silently swallowed, and refresh the printer list on success. */
    if (!succeeded && error) {
        [_operationCoordinator
            showOperationResultWithSuccessMessage:nil
                                            error:error
                                            title:operation];
    }
    if (succeeded) [self refreshPrinters:nil];
}

/* ── Dealloc ─────────────────────────────────────────────────────── */

- (void)dealloc
{
    [self stopRefreshTimer];
#if !__has_feature(objc_arc)
    [_lastListSignature release];
    [_printers release];
    [super dealloc];
#endif
}

@end
