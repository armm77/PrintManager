/*
   Project: PrintManager
   Module:  PMQueueController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMQueueController.h"
#import "PMOperationCoordinator.h"
#import "../Managers/PMQueueManager.h"
#import "../Managers/PMCUPSClient.h"
#import "../Models/PMPrinter.h"
#import "../Models/PMPrintJob.h"
#import "../Models/PMMemory.h"

/* Auto-refresh interval while the queue window is visible and has active jobs. */
#define PM_QUEUE_REFRESH_INTERVAL 8.0

@implementation PMQueueController
{
    PMPrinter *_currentPrinter;
    NSTimer   *_refreshTimer;
    BOOL       _isRefreshing;  /* guard against concurrent GCD refreshes */
}

@synthesize queueManager         = _queueManager;
@synthesize operationCoordinator = _operationCoordinator;

- (instancetype)init
{
    self = [super init];
    if (self) {
        _printJobs          = [[NSMutableArray alloc] init];
        _heldQueueJobTargets = [[NSMutableSet alloc] init];
    }
    return self;
}

/* ── Window loading ───────────────────────────────────────────────── */

- (BOOL)loadWindowIfNeeded
{
    if (queueWindow) return YES;
    NSArray *before = [NSApp windows];
    BOOL ok = [NSBundle loadNibNamed:@"Queue" owner:self];
    if (!ok) {
        NSString *path = [[NSBundle mainBundle] pathForResource:@"Queue" ofType:@"gorm"];
        if (path) {
            NSDictionary *table = [NSDictionary dictionaryWithObject:self forKey:@"NSOwner"];
            ok = [NSBundle loadNibFile:path externalNameTable:table withZone:NULL];
        }
    }
    if (!queueWindow) {
        for (NSWindow *w in [NSApp windows]) {
            if (![before containsObject:w] &&
                [[w title] rangeOfString:@"Queue" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                queueWindow = w;
                break;
            }
        }
    }
    return (queueWindow != nil);
}

- (void)resolveQueueJobsTableViewIfNeeded
{
    if (queueJobsTableView && [queueJobsTableView isKindOfClass:[NSTableView class]]) return;
    if (queueWindow) {
        NSTableView *found = [self findTableViewInView:[queueWindow contentView]];
        if (found) { queueJobsTableView = found; return; }
    }
    for (NSWindow *w in [NSApp windows]) {
        NSTableView *found = [self findTableViewInView:[w contentView]];
        if (found) { queueJobsTableView = found; return; }
    }
}

- (NSTableView *)findTableViewInView:(NSView *)view
{
    if ([view isKindOfClass:[NSTableView class]]) return (NSTableView *)view;
    for (NSView *sub in [view subviews]) {
        NSTableView *found = [self findTableViewInView:sub];
        if (found) return found;
    }
    return nil;
}

/* ── Table setup ─────────────────────────────────────────────────── */

- (void)ensureQueueTableColumnsIfNeeded
{
    if (!queueJobsTableView || ![queueJobsTableView isKindOfClass:[NSTableView class]]) return;
    if ([queueJobsTableView respondsToSelector:@selector(setHeaderView:)])
        [queueJobsTableView setHeaderView:nil];
    if ([queueJobsTableView respondsToSelector:@selector(setGridStyleMask:)])
        [queueJobsTableView setGridStyleMask:0];
    if ([queueJobsTableView respondsToSelector:@selector(setIntercellSpacing:)])
        [queueJobsTableView setIntercellSpacing:NSMakeSize(0,0)];

    if ([[queueJobsTableView tableColumns] count] == 0) {
        NSArray *idents = @[@"Name",@"Application",@"Owner",@"Pages",@"Size",@"Feed"];
        for (NSString *ident in idents) {
            NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:ident];
            [queueJobsTableView addTableColumn:col];
#if !__has_feature(objc_arc)
            [col release];
#endif
        }
    }

    NSArray *columns = [queueJobsTableView tableColumns];
    NSArray *idents  = @[@"Name",@"Application",@"Owner",@"Pages",@"Size",@"Feed"];
    CGFloat widths[] = { 172.0, 102.0, 62.0, 53.0, 65.0, 49.0 };
    NSUInteger max   = MIN([columns count], (NSUInteger)6);
    for (NSUInteger i = 0; i < max; i++) {
        NSTableColumn *col = [columns objectAtIndex:i];
        NSString *ident    = [idents objectAtIndex:i];
        [col setIdentifier:ident];
        [col setWidth:widths[i]]; [col setMinWidth:widths[i]]; [col setMaxWidth:widths[i]];
        if ([col headerCell]) [[col headerCell] setStringValue:ident];
    }
}

- (void)ensureQueueTableFrameAndScrollViewIfNeeded
{
    if (!queueJobsTableView || ![queueJobsTableView isKindOfClass:[NSTableView class]]) return;
    NSRect frame = NSMakeRect(8,8,526,121);
    NSScrollView *sv = nil;
    NSView *ancestor = [queueJobsTableView superview];
    while (ancestor) {
        if ([ancestor isKindOfClass:[NSScrollView class]]) { sv = (NSScrollView *)ancestor; break; }
        ancestor = [ancestor superview];
    }
    if (sv) {
        [sv setFrame:frame]; [sv setHasVerticalScroller:YES]; [sv setHasHorizontalScroller:NO];
        [sv setAutohidesScrollers:NO]; [sv setBorderType:NSBezelBorder];
        [queueJobsTableView setFrame:NSMakeRect(0,0,frame.size.width,frame.size.height)];
        return;
    }
    NSView *sup = [queueJobsTableView superview];
    if (!sup) return;
    NSScrollView *rsv = [[NSScrollView alloc] initWithFrame:frame];
    [rsv setHasVerticalScroller:YES]; [rsv setHasHorizontalScroller:NO];
    [rsv setAutohidesScrollers:NO]; [rsv setBorderType:NSBezelBorder];
    [rsv setAutoresizingMask:[queueJobsTableView autoresizingMask]];
    PM_RETAIN(queueJobsTableView);
    [queueJobsTableView removeFromSuperview];
    [queueJobsTableView setFrame:NSMakeRect(0,0,frame.size.width,frame.size.height)];
    [queueJobsTableView setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
    [rsv setDocumentView:queueJobsTableView];
    [sup addSubview:rsv];
#if !__has_feature(objc_arc)
    [rsv release];
#endif
}

/* ── Size formatting ─────────────────────────────────────────────── */

- (NSString *)formattedSizeForBytes:(NSInteger)bytes
{
    if (bytes <= 0) return @"—";
    if (bytes < 1024) return [NSString stringWithFormat:@"%ld B", (long)bytes];
    if (bytes < 1024*1024) return [NSString stringWithFormat:@"%.1f KB", bytes/1024.0];
    return [NSString stringWithFormat:@"%.1f MB", bytes/(1024.0*1024.0)];
}

/* ── Window display ───────────────────────────────────────────────── */

- (IBAction)showQueue:(id)sender
{
    PMPrinter *printer = nil;
    if ([sender isKindOfClass:[PMPrinter class]]) printer = (PMPrinter *)sender;
    [self showQueueForPrinter:printer];
}

- (void)showQueueForAllPrinters
{
    [self showQueueForPrinter:nil];
}

- (void)showQueueForPrinter:(PMPrinter *)printer
{
    /* printer == nil means "show all printers' jobs" — pass nil to retain that. */
    _currentPrinter = printer ? [printer copy] : nil;

    if (![self loadWindowIfNeeded]) {
        [_operationCoordinator showMessage:
            NSLocalizedString(@"The queue window could not be loaded.",
                              @"Queue window load error")
                                     title:NSLocalizedString(@"Queue", @"Queue window title")];
        return;
    }
    [queueWindow makeKeyAndOrderFront:self];
    [self refreshQueue:nil];
    /* Timer starts only after first refresh — see refreshQueue: timer logic */
}

- (void)windowWillClose:(NSNotification *)notification
{
    if ([notification object] == queueWindow)
        [self stopRefreshTimer];
}

/* ── Auto-refresh timer ──────────────────────────────────────────── */

- (void)startRefreshTimer
{
    [self stopRefreshTimer];
    _refreshTimer = [NSTimer scheduledTimerWithTimeInterval:PM_QUEUE_REFRESH_INTERVAL
                                                     target:self
                                                   selector:@selector(timerRefreshQueue:)
                                                   userInfo:nil
                                                    repeats:YES];
}

- (void)stopRefreshTimer
{
    if (_refreshTimer) {
        [_refreshTimer invalidate];
        _refreshTimer = nil;
    }
}

- (void)timerRefreshQueue:(NSTimer *)timer
{
    if (!queueWindow || ![queueWindow isVisible]) return;
    [self refreshQueue:nil];
}

/* ── Refresh ─────────────────────────────────────────────────────── */

- (IBAction)refreshQueue:(id)sender
{
    /* Guard: skip if a refresh is already in flight.
     * Without this, rapid timer fires accumulate GCD blocks that
     * all call dispatch_async(main_queue) simultaneously, flooding
     * the RunLoop with performers and corrupting UI state. */
    if (_isRefreshing) return;
    _isRefreshing = YES;

    /* Copy + retain printerName for MRR safety — the block outlives this
     * stack frame.  Under ARC the compiler handles this automatically. */
#if __has_feature(objc_arc)
    NSString *capturedName = [_currentPrinter name];
#else
    NSString *capturedName = [[_currentPrinter name] copy];
#endif

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        /* Use PMCUPSClient directly to avoid PMQueueManager calling the
         * delegate from this background thread — all UI updates must happen
         * on the main thread via the dispatch_async(main_queue) below. */
        NSArray *jobs = [[PMCUPSClient sharedClient]
                         getJobsForPrinter:capturedName error:&error];
#if !__has_feature(objc_arc)
        [capturedName release];
#endif

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_isRefreshing = NO;

            [self->_printJobs removeAllObjects];
            if (jobs) [self->_printJobs addObjectsFromArray:jobs];
            [self applyRememberedQueueJobStates];
            [self updateQueueWindowForPrinter:self->_currentPrinter
                                         jobs:self->_printJobs
                                        error:error];

            /* Keep timer running only when there are active jobs */
            BOOL hasActiveJobs = NO;
            for (PMPrintJob *job in self->_printJobs) {
                NSString *st = [[job status] lowercaseString];
                if ([st isEqualToString:@"pending"] ||
                    [st isEqualToString:@"processing"] ||
                    [st isEqualToString:@"held"]) {
                    hasActiveJobs = YES; break;
                }
            }
            if (hasActiveJobs && !self->_refreshTimer)
                [self startRefreshTimer];
            else if (!hasActiveJobs && self->_refreshTimer)
                [self stopRefreshTimer];
        });
    });
}

- (void)updateQueueWindowForPrinter:(PMPrinter *)printer
                              jobs:(NSArray *)jobs
                             error:(NSError *)error
{
    /* printer == nil means we are showing jobs for ALL printers. */
    NSString *name  = nil;
    NSString *state = nil;

    if (printer) {
        name  = ([printer displayName] ? [printer displayName] : [printer name]);
        state = ([printer stateMessage] ? [printer stateMessage] : [printer state]);
    } else {
        name  = NSLocalizedString(@"All Printers", @"Queue all printers title");
        state = NSLocalizedString(@"CUPS Printer", @"Queue all printers type");
    }

    if (queueWindow)
        [queueWindow setTitle:[NSString stringWithFormat:
            NSLocalizedString(@"Printer Queue - %@", @"Queue window title"), name]];
    if (queuePrinterNameTextField) [queuePrinterNameTextField setStringValue:(name  ? name  : @"")];
    if (queueTypeTextField)        [queueTypeTextField        setStringValue:(state ? state : @"")];

    [self resolveQueueJobsTableViewIfNeeded];
    if (queueJobsTableView && [queueJobsTableView isKindOfClass:[NSTableView class]]) {
        [self ensureQueueTableColumnsIfNeeded];
        [self ensureQueueTableFrameAndScrollViewIfNeeded];
        [queueJobsTableView setDelegate:self];
        [queueJobsTableView setDataSource:self];
        [queueJobsTableView reloadData];
        if ([_printJobs count] > 0 && [queueJobsTableView selectedRow] < 0)
            [queueJobsTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0]
                             byExtendingSelection:NO];
    }

    [self updateQueueButtonsForSelectedJob];

    if (error)
        [_operationCoordinator showMessage:[error localizedDescription]
                                     title:NSLocalizedString(@"Queue Error",
                                                             @"Queue error title")];
}

/* ── Job state helpers ───────────────────────────────────────────── */

- (PMPrintJob *)selectedQueueJob
{
    if ([_printJobs count] == 0) return nil;
    if (queueJobsTableView && [queueJobsTableView isKindOfClass:[NSTableView class]]) {
        NSInteger row = [queueJobsTableView selectedRow];
        if (row >= 0 && row < (NSInteger)[_printJobs count])
            return [_printJobs objectAtIndex:(NSUInteger)row];
    }
    return [_printJobs objectAtIndex:0];
}

- (NSString *)queueCommandTargetForJob:(PMPrintJob *)job
{
    if (!job) return @"";
    /* IPP operations require the numeric job ID — never the title.
     * The old shell-based cancel accepted job titles, but cupsDoRequest
     * (IPP_OP_HOLD_JOB / CANCEL_JOB / RELEASE_JOB) needs the integer ID. */
    NSString *jobID = [[job jobID] stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return ([jobID length] > 0) ? jobID : @"";
}

- (BOOL)isQueueJobPaused:(PMPrintJob *)job
{
    if (!job) return NO;

    /* Primary source: job status from cupsGetJobs2 (authoritative).
     * After each refresh the status reflects the real CUPS state. */
    NSString *status = [[job status] lowercaseString];
    if ([status rangeOfString:@"hold"].location  != NSNotFound ||
        [status rangeOfString:@"held"].location  != NSNotFound ||
        [status rangeOfString:@"pause"].location != NSNotFound)
        return YES;

    /* Secondary source: local optimistic state set before CUPS confirms.
     * This ensures the button updates immediately after a hold action,
     * before the next auto-refresh arrives. */
    NSString *target = [self queueCommandTargetForJob:job];
    return ([target length] > 0 && [_heldQueueJobTargets containsObject:target]);
}

- (void)setQueueJob:(PMPrintJob *)job paused:(BOOL)paused
{
    NSString *target = [self queueCommandTargetForJob:job];
    if ([target length] == 0) return;
    if (paused) { [_heldQueueJobTargets addObject:target]; [job setStatus:@"held"];   }
    else        { [_heldQueueJobTargets removeObject:target]; [job setStatus:@"queued"]; }
}

- (void)applyRememberedQueueJobStates
{
    /* Reconcile local optimistic state with CUPS authoritative state.
     * If CUPS says a job is no longer held, remove it from our local set
     * so isQueueJobPaused: stays in sync after multiple hold/resume cycles. */
    NSMutableSet *toRemove = [NSMutableSet set];
    for (PMPrintJob *job in _printJobs) {
        NSString *target = [self queueCommandTargetForJob:job];
        if ([target length] == 0) continue;

        NSString *status = [[job status] lowercaseString];
        BOOL cupsHeld = ([status rangeOfString:@"hold"].location != NSNotFound ||
                         [status rangeOfString:@"held"].location != NSNotFound ||
                         [status rangeOfString:@"pause"].location != NSNotFound);

        if (cupsHeld) {
            /* CUPS confirms held — keep in local set */
            [_heldQueueJobTargets addObject:target];
            [job setStatus:@"held"];
        } else if ([_heldQueueJobTargets containsObject:target]) {
            /* Local set says held but CUPS says not — CUPS wins, remove */
            [toRemove addObject:target];
        }
    }
    [_heldQueueJobTargets minusSet:toRemove];
}

/* ── Button images ───────────────────────────────────────────────── */

- (NSString *)findResourceImageNamed:(NSString *)name inDirectory:(NSString *)dir
{
    NSBundle *b = [NSBundle mainBundle];
    for (NSString *ext in @[@"tiff",@"png",@"jpg"]) {
        NSString *path = [b pathForResource:name ofType:ext inDirectory:dir];
        if (path) return path;
    }
    NSString *rp = [[b resourcePath] stringByAppendingPathComponent:dir];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:rp isDirectory:&isDir] || !isDir) return nil;
    NSArray *entries = [fm contentsOfDirectoryAtPath:rp error:nil];
    for (NSString *entry in entries) {
        NSString *le = [entry lowercaseString];
        if ([le isEqualToString:[[name stringByAppendingString:@".tiff"] lowercaseString]] ||
            [le isEqualToString:[[name stringByAppendingString:@".tif"]  lowercaseString]])
            return [rp stringByAppendingPathComponent:entry];
    }
    return nil;
}

- (NSImage *)queueButtonImageNamed:(NSString *)name
{
    if ([name length] == 0) return nil;
    NSMutableArray *cands = [NSMutableArray arrayWithObject:name];
    if ([name isEqualToString:@"continue"])
        [cands addObjectsFromArray:@[@"continueD",@"resume",@"resumeD",@"play",@"start"]];
    else if ([name isEqualToString:@"pause"])
        [cands addObjectsFromArray:@[@"pauseD",@"hold",@"holdD"]];
    else if ([name isEqualToString:@"delete"])
        [cands addObjectsFromArray:@[@"deleteD",@"remove",@"stop"]];
    NSArray *dirs = @[@"",@"Queue.gorm",@"Resources",@"Resources/Queue.gorm"];
    for (NSString *cand in cands) {
        for (NSString *dir in dirs) {
            NSString *path = [self findResourceImageNamed:cand inDirectory:dir];
            if (path) {
                NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
                if (img) {
                    if ([img respondsToSelector:@selector(setName:)])
                        [img setName:[NSString stringWithFormat:@"PMQueueBtn_%@", name]];
                    return img;
                }
            }
        }
    }
    NSImage *img = [NSImage imageNamed:name];
    if (!img) img = [NSImage imageNamed:[name stringByAppendingString:@".tiff"]];
    return img;
}

- (void)updateQueueButtonsForSelectedJob
{
    PMPrintJob *job = [self selectedQueueJob];
    BOOL hasJob    = (job != nil);
    BOOL paused    = [self isQueueJobPaused:job];

    /* Any user can hold, resume or delete their own jobs.
     * Pause/Continue and Delete buttons are always enabled when a job is selected. */
    BOOL canManage = hasJob;

    if (queuePauseButton) {
        [queuePauseButton setEnabled:canManage];
        NSString *label = paused
            ? NSLocalizedString(@"Continue", @"Continue queue job button")
            : NSLocalizedString(@"Pause",    @"Pause queue job button");
        NSString *imageName = paused ? @"continue" : @"pause";
        NSImage  *img       = [self queueButtonImageNamed:imageName];

        /* GNUstep NSButton can cache the alternate image independently of
         * the normal image.  After multiple hold/resume cycles the button
         * may display the old image.  Setting both normal and alternate to
         * the same new image, then calling display, forces a consistent redraw. */
        [queuePauseButton setTitle:label];
        [queuePauseButton setImage:img];
        [queuePauseButton setAlternateImage:img];
        [queuePauseButton setImagePosition:NSImageAbove];
        [queuePauseButton setNeedsDisplay:YES];
    }
    if (queueContinueButton) {
        [queueContinueButton setEnabled:(canManage && paused)];
        if ([queueContinueButton respondsToSelector:@selector(setHidden:)])
            [queueContinueButton setHidden:YES];
    }
    if (queueDeleteButton) {
        [queueDeleteButton setEnabled:canManage];
        [queueDeleteButton setTitle:NSLocalizedString(@"Delete", @"Delete queue job button")];
        [queueDeleteButton setImage:[self queueButtonImageNamed:@"delete"]];
        [queueDeleteButton setImagePosition:NSImageAbove];
    }
    if (queueStatusTextField) {
        if (!hasJob)
            [queueStatusTextField setStringValue:NSLocalizedString(@"No queued jobs.",
                                                                   @"No queued jobs status")];
        else if (paused)
            [queueStatusTextField setStringValue:NSLocalizedString(@"Printing is paused",
                                                                   @"Selected print job paused status")];
        else {
            NSString *status = [job status];
            if ([status length] == 0 || [status isEqualToString:@"queued"])
                status = NSLocalizedString(@"Printing", @"Selected print job printing status");
            [queueStatusTextField setStringValue:status];
        }
    }
}

/* ── IBActions ───────────────────────────────────────────────────── */

- (IBAction)toggleQueueJobPause:(id)sender
{
    if ([self isQueueJobPaused:[self selectedQueueJob]])
        [self continueQueueJob:sender];
    else
        [self pauseQueueJob:sender];
}

- (IBAction)pauseQueueJob:(id)sender
{
    PMPrintJob *job = [self selectedQueueJob];
    if (!job) {
        [_operationCoordinator showMessage:
            NSLocalizedString(@"There are no queued jobs to hold.", @"No queued jobs hold message")
                                     title:NSLocalizedString(@"Hold Job", @"Hold job title")];
        return;
    }
    NSString *target = [self queueCommandTargetForJob:job];
    [_operationCoordinator beginSpinner];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        BOOL ok = [self->_queueManager holdJobWithID:target error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_operationCoordinator endSpinner];
            if (!ok) {
                [self->_operationCoordinator
                    showOperationResultWithSuccessMessage:nil error:error
                                                    title:NSLocalizedString(@"Hold Job",
                                                                            @"Hold job title")];
                return;
            }
            [self setQueueJob:job paused:YES];
            if (self->queueJobsTableView) [self->queueJobsTableView reloadData];
            [self updateQueueButtonsForSelectedJob];
        });
    });
}

- (IBAction)continueQueueJob:(id)sender
{
    PMPrintJob *job = [self selectedQueueJob];
    if (!job) {
        [_operationCoordinator showMessage:
            NSLocalizedString(@"There are no queued jobs to resume.",
                              @"No queued jobs resume message")
                                     title:NSLocalizedString(@"Resume Job", @"Resume job title")];
        return;
    }
    NSString *target = [self queueCommandTargetForJob:job];
    [_operationCoordinator beginSpinner];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        BOOL ok = [self->_queueManager resumeJobWithID:target error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_operationCoordinator endSpinner];
            if (!ok) {
                [self->_operationCoordinator
                    showOperationResultWithSuccessMessage:nil error:error
                                                    title:NSLocalizedString(@"Resume Job",
                                                                            @"Resume job title")];
                return;
            }
            [self setQueueJob:job paused:NO];
            if (self->queueJobsTableView) [self->queueJobsTableView reloadData];
            [self updateQueueButtonsForSelectedJob];
        });
    });
}

- (IBAction)deleteQueueJob:(id)sender
{
    PMPrintJob *job = [self selectedQueueJob];
    if (!job) return;
    NSString *target = [self queueCommandTargetForJob:job];
    [_operationCoordinator beginSpinner];
    NSError *error = nil;
    BOOL ok = [_queueManager deleteJobWithID:target error:&error];
    if (!ok) {
        [_operationCoordinator endSpinner];
        [_operationCoordinator
            showOperationResultWithSuccessMessage:nil error:error
                                            title:NSLocalizedString(@"Delete Job",
                                                                    @"Delete job title")];
        return;
    }
    [_operationCoordinator endSpinner];
    if ([target length] > 0) [_heldQueueJobTargets removeObject:target];
    [self refreshQueue:nil];
}

/* ── NSTableViewDataSource ───────────────────────────────────────── */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)[_printJobs count];
}

- (id)tableView:(NSTableView *)tableView
    objectValueForTableColumn:(NSTableColumn *)column
                          row:(NSInteger)row
{
    if (row < 0 || row >= (NSInteger)[_printJobs count]) return @"";
    PMPrintJob *job = [_printJobs objectAtIndex:(NSUInteger)row];
    NSString *ident = [column identifier];
    if ([ident isEqualToString:@"Name"])        return ([job title] ?: @"");
    if ([ident isEqualToString:@"Application"]) return ([job applicationName] ?: @"");
    if ([ident isEqualToString:@"Owner"])       return ([job owner] ?: @"");
    if ([ident isEqualToString:@"Pages"])       return ([job pages] ?: @"-");
    if ([ident isEqualToString:@"Size"])        return [self formattedSizeForBytes:[job sizeBytes]];
    if ([ident isEqualToString:@"Feed"])        return ([job feed] ?: @"");
    return @"";
}

/* ── NSTableViewDelegate ─────────────────────────────────────────── */

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [self updateQueueButtonsForSelectedJob];
}

/* ── PMQueueManagerDelegate ──────────────────────────────────────── */

- (void)queueManager:(PMQueueManager *)manager
    didUpdateJobs:(NSArray *)jobs
      forPrinter:(NSString *)printerName
            error:(NSError *)error
{
    [_printJobs removeAllObjects];
    if (jobs) [_printJobs addObjectsFromArray:jobs];
    [self applyRememberedQueueJobStates];
    [self updateQueueWindowForPrinter:_currentPrinter jobs:_printJobs error:error];
}

- (void)queueManager:(PMQueueManager *)manager
  didCompleteOperation:(NSString *)operation
                 jobID:(NSString *)jobID
             succeeded:(BOOL)succeeded
                 error:(NSError *)error
{
    if (!succeeded)
        [_operationCoordinator showOperationResultWithSuccessMessage:nil
                                                               error:error title:operation];
    [self refreshQueue:nil];
}

/* ── Dealloc ─────────────────────────────────────────────────────── */

- (void)dealloc
{
    [self stopRefreshTimer];
#if !__has_feature(objc_arc)
    [_printJobs           release];
    [_heldQueueJobTargets release];
    [_currentPrinter      release];
    [super dealloc];
#endif
}

@end
