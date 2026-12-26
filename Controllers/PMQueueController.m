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
#import "PMLocalization.h"
#import "../Managers/PMQueueManager.h"
#import "../Managers/PMCUPSClient.h"
#import "../Models/PMPrinter.h"
#import "../Models/PMPrintJob.h"

/* Auto-refresh interval while the queue window is visible. */
#define PM_QUEUE_REFRESH_INTERVAL 8.0

@interface PMQueueController ()
- (void)setupQueueTable;
- (void)updateQueueWindowForPrinter:(nullable PMPrinter *)printer
                              jobs:(NSArray *)jobs
                             error:(nullable NSError *)error;
- (void)_selectJobWithID:(nullable NSString *)jobID;
@end

@implementation PMQueueController
{
    PMPrinter *_currentPrinter;
    NSTimer   *_refreshTimer;
    BOOL       _isRefreshing;  /* guard against concurrent GCD refreshes */
    BOOL       _refreshAgain;  /* asked for while one was in flight */
    BOOL       _errorShown;    /* since the last refresh that worked */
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
    PMLocalizeWindow(queueWindow);
    [self setupQueueTable];
    return (queueWindow != nil);
}



- (void)setupQueueTable
{
    [queueJobsTableView setDelegate:self];
    [queueJobsTableView setDataSource:self];
    [queueJobsTableView setHeaderView:nil];
    [queueJobsTableView setGridStyleMask:0];
    [queueJobsTableView setIntercellSpacing:NSMakeSize(0, 0)];

    NSArray *idents  = @[@"Name",@"Application",@"Owner",@"Pages",@"Size",@"Feed"];
    CGFloat widths[] = { 172.0, 102.0, 62.0, 53.0, 65.0, 49.0 };
    for (NSUInteger i = 0; i < [idents count]; i++) {
        NSArray       *columns = [queueJobsTableView tableColumns];
        NSString      *ident   = [idents objectAtIndex:i];
        NSTableColumn *col;
        if (i < [columns count])
            col = [columns objectAtIndex:i];
        else {
            col = [[NSTableColumn alloc] initWithIdentifier:ident];
            [queueJobsTableView addTableColumn:col];
        }
        [col setIdentifier:ident];
        [col setWidth:widths[i]];
        [col setMinWidth:widths[i]];
        [col setMaxWidth:widths[i]];
    }

    NSRect frame = NSMakeRect(8, 8, 526, 121);
    /* The table of the .gorm has no scroll view. */
    NSView       *superview  = [queueJobsTableView superview];
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:frame];
    [scrollView setHasVerticalScroller:YES];
    [scrollView setHasHorizontalScroller:NO];
    [scrollView setAutohidesScrollers:NO];
    [scrollView setBorderType:NSBezelBorder];
    [scrollView setAutoresizingMask:[queueJobsTableView autoresizingMask]];
    [queueJobsTableView removeFromSuperview];
    [queueJobsTableView setFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    [queueJobsTableView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    [scrollView setDocumentView:queueJobsTableView];
    [superview addSubview:scrollView];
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
    /* The jobs on show may be another printer's. */
    [_printJobs removeAllObjects];
    _errorShown = NO;
    [self updateQueueWindowForPrinter:_currentPrinter jobs:_printJobs error:nil];
    [queueWindow makeKeyAndOrderFront:self];
    [self refreshQueue:nil];
    [self startRefreshTimer];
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
    if (![queueWindow isVisible]) {
        [self stopRefreshTimer];
        return;
    }
    [self refreshQueue:nil];
}

/* ── Refresh ─────────────────────────────────────────────────────── */

- (IBAction)refreshQueue:(id)sender
{
    /* Guard: skip if a refresh is already in flight.
     * Without this, rapid timer fires accumulate GCD blocks that
     * all call dispatch_async(main_queue) simultaneously, flooding
     * the RunLoop with performers and corrupting UI state. */
    if (_isRefreshing) {
        _refreshAgain = YES;
        return;
    }
    _isRefreshing = YES;

    NSString *capturedName = [_currentPrinter name];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;

        NSArray *jobs = [[PMCUPSClient sharedClient]
                         getJobsForPrinter:capturedName error:&error];

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_isRefreshing = NO;

            /* These jobs may be old, or of the printer shown before. */
            if (self->_refreshAgain) {
                self->_refreshAgain = NO;
                [self refreshQueue:nil];
                return;
            }

            if (!jobs) {
                /* The list stays, as the jobs are still there, and the error
                 * is told once, not every time the timer fires. */
                if (self->_errorShown) return;
                self->_errorShown = YES;
                [self updateQueueWindowForPrinter:self->_currentPrinter
                                             jobs:self->_printJobs
                                            error:error];
                return;
            }
            self->_errorShown = NO;

            /* Keep the selection on its job, not on its row: Delete acts on
             * the selected one. */
            NSString *selected = [[self selectedQueueJob] jobID];
            [self->_printJobs removeAllObjects];
            [self->_printJobs addObjectsFromArray:jobs];
            [self applyRememberedQueueJobStates];
            [self updateQueueWindowForPrinter:self->_currentPrinter
                                         jobs:self->_printJobs
                                        error:nil];
            [self _selectJobWithID:selected];
        });
    });
}

- (void)_selectJobWithID:(nullable NSString *)jobID
{
    if (![queueJobsTableView isKindOfClass:[NSTableView class]]) return;
    if ([_printJobs count] == 0) {
        [queueJobsTableView deselectAll:nil];
        return;
    }
    NSUInteger row = 0;
    for (NSUInteger i = 0; i < [_printJobs count]; i++)
        if ([[[_printJobs objectAtIndex:i] jobID] isEqualToString:jobID]) row = i;
    [queueJobsTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row]
                    byExtendingSelection:NO];
    [self updateQueueButtonsForSelectedJob];
}

- (void)updateQueueWindowForPrinter:(PMPrinter *)printer
                              jobs:(NSArray *)jobs
                             error:(NSError *)error
{
    /* printer == nil means we are showing jobs for ALL printers. */
    NSString *name = nil;
    NSString *type = nil;
    NSString *note = @"";

    if (printer) {
        name = ([printer displayName] ? [printer displayName] : [printer name]);
        type = [printer makeAndModel];
        /* CUPS gives the name as the description of those without one. */
        NSMutableArray *notes = [NSMutableArray array];
        if ([[printer printerDescription] length]
            && ![[printer printerDescription] isEqualToString:[printer name]])
            [notes addObject:[printer printerDescription]];
        if ([[printer location] length]) [notes addObject:[printer location]];
        note = [notes componentsJoinedByString:@" - "];
    } else {
        name = NSLocalizedString(@"All Printers", @"Queue all printers title");
        type = NSLocalizedString(@"CUPS Printer", @"Queue all printers type");
    }

    if (queueWindow)
        [queueWindow setTitle:[NSString stringWithFormat:
            NSLocalizedString(@"Printer Queue - %@", @"Queue window title"), name]];
    if (queuePrinterNameTextField) [queuePrinterNameTextField setStringValue:(name  ? name  : @"")];
    if (queueTypeTextField)        [queueTypeTextField        setStringValue:(type  ? type  : @"")];
    if (queueNoteTextField)        [queueNoteTextField        setStringValue:note];

    [queueJobsTableView reloadData];
    if ([_printJobs count] > 0 && [queueJobsTableView selectedRow] < 0)
        [queueJobsTableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0]
                        byExtendingSelection:NO];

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
        NSImage  *img       = [NSImage imageNamed:imageName];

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

    if (queueDeleteButton) {
        [queueDeleteButton setEnabled:canManage];
        [queueDeleteButton setTitle:NSLocalizedString(@"Delete", @"Delete queue job button")];
        [queueDeleteButton setImage:[NSImage imageNamed:@"delete"]];
        [queueDeleteButton setImagePosition:NSImageAbove];
    }
    if (queueStatusTextField) {
        if (!hasJob)
            [queueStatusTextField setStringValue:NSLocalizedString(@"No queued jobs.",
                                                                   @"No queued jobs status")];
        else if (paused)
            [queueStatusTextField setStringValue:NSLocalizedString(@"Printing is paused",
                                                                   @"Selected print job paused status")];
        else
            [queueStatusTextField setStringValue:PMJobStatusText([job status])];
    }
}

- (IBAction)toggleQueueJobPause:(id)sender
{
    PMPrintJob *job = [self selectedQueueJob];
    if (!job) return;
    BOOL      hold   = ![self isQueueJobPaused:job];
    NSString *target = [self queueCommandTargetForJob:job];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        BOOL ok = hold ? [self->_queueManager holdJobWithID:target error:&error]
                       : [self->_queueManager resumeJobWithID:target error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) {
                [self->_operationCoordinator
                    showOperationResultWithSuccessMessage:nil error:error
                        title:hold ? NSLocalizedString(@"Hold Job", @"Hold job title")
                                   : NSLocalizedString(@"Resume Job", @"Resume job title")];
                return;
            }
            [self setQueueJob:job paused:hold];
            [self->queueJobsTableView reloadData];
            [self updateQueueButtonsForSelectedJob];
        });
    });
}



- (IBAction)deleteQueueJob:(id)sender
{
    PMPrintJob *job = [self selectedQueueJob];
    if (!job) return;
    NSString *target = [self queueCommandTargetForJob:job];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        BOOL ok = [self->_queueManager deleteJobWithID:target error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok)
                [self->_heldQueueJobTargets removeObject:target];
            else
                [self->_operationCoordinator
                    showOperationResultWithSuccessMessage:nil error:error
                        title:NSLocalizedString(@"Delete Job", @"Delete job title")];
        });
    });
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
    if ([ident isEqualToString:@"Feed"])
        return NSLocalizedStringFromTable([job feed] ?: @"", @"Windows", nil);
    return @"";
}

/* ── NSTableViewDelegate ─────────────────────────────────────────── */

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [self updateQueueButtonsForSelectedJob];
}

/* ── PMQueueManagerDelegate ──────────────────────────────────────── */

- (void)queueManager:(PMQueueManager *)manager
  didCompleteOperation:(NSString *)operation
                 jobID:(NSString *)jobID
             succeeded:(BOOL)succeeded
                 error:(NSError *)error
{
    /* The action that started the operation has already shown any error. */
    [self refreshQueue:nil];
}

/* ── Dealloc ─────────────────────────────────────────────────────── */

- (void)dealloc
{
    [self stopRefreshTimer];
}

@end
