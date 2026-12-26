/*
   Project: PrintManager
   Module:  PMCreatePrinterController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMCreatePrinterController.h"
#import "PMLocalization.h"
#import "PMOperationCoordinator.h"
#import "PMPrintersController.h"
#import "PMWindow.h"
#import "../Managers/PMCUPSClient.h"
#import "../Managers/PMModelCatalog.h"
#import "../Managers/PMPrinterManager.h"
#import "../Models/PMPaperSize.h"
#import "../Models/PMPrinter.h"

@interface PMCreatePrinterController ()
- (BOOL)loadWindowIfNeeded;
- (void)resetForm;
- (void)fillModels;
- (void)fillPapers;
- (void)showPapers:(NSArray<PMPaperSize *> *)sizes;
- (NSString *)deviceURI;
- (NSString *)printerName;
- (nullable NSString *)problem;
@end

@implementation PMCreatePrinterController

/* ── Window ──────────────────────────────────────────────────────── */

- (BOOL)loadWindowIfNeeded
{
    if (createPrinterWindow) return YES;
    [NSBundle loadNibNamed:@"CreatePrinter" owner:self];
    if (!createPrinterWindow) return NO;
    PMLocalizeWindow(createPrinterWindow);

    /* The address follows these fields as they are typed. */
    for (NSTextField *field in @[ createHostTextField, createPortTextField,
                                  createQueuePathTextField, createDeviceURITextField ])
        [field setDelegate:self];
    return YES;
}

- (void)showWindow
{
    if (![self loadWindowIfNeeded]) {
        [self.operationCoordinator showMessage:
            NSLocalizedString(@"The new printer window could not be loaded. "
                              @"Check CreatePrinter.gorm File Owner and outlet connections.",
                              @"New printer window load error")
                                         title:NSLocalizedString(@"Create Printer",
                                                                 @"Create printer title")];
        return;
    }
    [self resetForm];
    PMShowWindow(createPrinterWindow);
}

- (void)resetForm
{
    [createPrinterWindow setTitle:
        NSLocalizedString(@"Create New Printer", @"Create printer window title")];
    for (NSTextField *field in @[ createNameTextField, createDescriptionTextField,
                                  createLocationTextField, createHostTextField,
                                  createDeviceURITextField ])
        [field setStringValue:@""];
    [createEnabledCheckBox       setState:NSOnState];
    [createAcceptingJobsCheckBox setState:NSOnState];
    [createSharedCheckBox        setState:NSOffState];
    [createDefaultCheckBox       setState:NSOffState];

    [self fillProtocolPopup:createProtocolPopupButton];
    [self protocolPopupChanged:nil];

    _drivers = [PMModelCatalog drivers];
    [createPaperPopupButton removeAllItems];
    _paper = nil;
    [self fillMakePopup:createMakePopupButton drivers:_drivers];
    if ([createMakePopupButton indexOfItemWithTitle:@"Generic"] >= 0)
        [createMakePopupButton selectItemWithTitle:@"Generic"];
    [self fillModels];
}

/* The models of the chosen make, with a PostScript one, if any, selected. */
- (void)fillModels
{
    [self fillModelPopup:createModelPopupButton
                 drivers:[self drivers:_drivers ofMakePopup:createMakePopupButton]];
    for (NSMenuItem *item in [createModelPopupButton itemArray])
        if ([[item title] rangeOfString:@"PostScript"
                                options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [createModelPopupButton selectItem:item];
            break;
        }
    [self fillPapers];
}

/* ── Paper ───────────────────────────────────────────────────────── */

/* CUPS takes a while to give the papers of a model. */
- (void)fillPapers
{
    NSString *model = [[self driverOfModelPopup:createModelPopupButton] key];
    if ([createPaperPopupButton numberOfItems] > 1)
        _paper = [[createPaperPopupButton selectedItem] representedObject];
    [self showPapers:@[]];
    if ([model length] == 0) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSArray *sizes = [[PMCUPSClient sharedClient] getPaperSizesForDriverKey:model];
        dispatch_async(dispatch_get_main_queue(), ^{
            /* Another model may have been chosen meanwhile. */
            if ([[[self driverOfModelPopup:self->createModelPopupButton] key]
                    isEqualToString:model])
                [self showPapers:sizes];
        });
    });
}

/* "Automatic", which has no keyword, and the papers. */
- (void)showPapers:(NSArray<PMPaperSize *> *)sizes
{
    [createPaperPopupButton removeAllItems];
    [createPaperPopupButton addItemWithTitle:
        NSLocalizedString(@"Automatic", @"Paper: the one that the printer says")];
    for (PMPaperSize *size in sizes) {
        [createPaperPopupButton addItemWithTitle:size.displayName];
        [[createPaperPopupButton lastItem] setRepresentedObject:size.keyword];
        if ([size.keyword isEqualToString:_paper])
            [createPaperPopupButton selectItem:[createPaperPopupButton lastItem]];
    }
}

/* ── Address ─────────────────────────────────────────────────────── */

- (NSString *)deviceURI
{
    NSString *uri  = [self textOfField:createDeviceURITextField];
    NSString *host = [self textOfField:createHostTextField];
    if ([host length] == 0 || (_URITyped && [uri length] > 0)) return uri;
    return [PMDeviceURI URIWithHost:host
                               port:[self textOfField:createPortTextField]
                              queue:[self textOfField:createQueuePathTextField]
                           protocol:[createProtocolPopupButton indexOfSelectedItem]];
}

- (void)updateURI
{
    [createDeviceURITextField setStringValue:[self deviceURI]];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
    _URITyped = ([notification object] == createDeviceURITextField);
    if (_URITyped) return;
    /* Without a host there is no address: not that of the last letter left. */
    if ([notification object] == createHostTextField
        && [[self textOfField:createHostTextField] length] == 0)
        [createDeviceURITextField setStringValue:@""];
    [self updateURI];
}

/* ── Name ────────────────────────────────────────────────────────── */

/* CUPS takes no spaces in a name: "HP Laser" becomes "HP_Laser". */
- (NSString *)printerName
{
    NSArray *words = [[self textOfField:createNameTextField]
        componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    words = [words filteredArrayUsingPredicate:
                [NSPredicate predicateWithFormat:@"length > 0"]];
    return [words componentsJoinedByString:@"_"];
}

/* ── Checks ──────────────────────────────────────────────────────── */

- (NSString *)problem
{
    NSString *name    = [self printerName];
    NSString *uri     = [self deviceURI];
    NSString *problem = [self problemWithName:name URI:uri];
    if (problem) return problem;

    /* An address such as "usb://…" is typed in its own field and has no host
     * to check. */
    if ([PMDeviceURI URINeedsHost:uri] && [[PMDeviceURI hostOfURI:uri] length] == 0)
        return NSLocalizedString(
            @"Host address is required. Enter an IP address or hostname.",
            @"Host required validation error");

    NSCharacterSet *forbidden = [[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_[]:"]
            invertedSet];
    if ([[self textOfField:createHostTextField]
            rangeOfCharacterFromSet:forbidden].location != NSNotFound)
        return NSLocalizedString(
            @"Host address contains invalid characters. "
            @"Enter a valid IP address (e.g. 192.168.1.10) or hostname (e.g. printer.local).",
            @"Host invalid characters validation error");

    NSString *normalized = [PMDeviceURI normalizedURI:uri];
    for (PMPrinter *printer in [self.printersController printers]) {
        if ([[printer name] isEqualToString:name])
            return [NSString stringWithFormat:
                NSLocalizedString(@"A printer named \"%@\" already exists. "
                                  @"Choose a different name.",
                                  @"Duplicate printer name error"), name];
        if ([[PMDeviceURI normalizedURI:[printer deviceURI]] isEqualToString:normalized])
            return [NSString stringWithFormat:
                NSLocalizedString(@"The device \"%@\" is already configured as printer \"%@\". "
                                  @"Each device address must be unique.",
                                  @"Duplicate device URI error"), uri, [printer name]];
    }
    return nil;
}

/* ── Actions ─────────────────────────────────────────────────────── */

- (IBAction)protocolPopupChanged:(id)sender
{
    _URITyped = NO;
    [self setDefaultsOfProtocol:[createProtocolPopupButton indexOfSelectedItem]
                      portField:createPortTextField
                     queueField:createQueuePathTextField];
    [self updateURI];
}

- (IBAction)makePopupChanged:(id)sender
{
    [self fillModels];
}

- (IBAction)createModelPopupChanged:(id)sender
{
    [self fillPapers];
}

- (IBAction)cancelCreatePrinter:(id)sender
{
    [createPrinterWindow orderOut:sender];
}

- (IBAction)okCreatePrinter:(id)sender
{
    NSString *problem = [self problem];
    if (problem) {
        [self showInvalid:problem];
        return;
    }

    NSString *operation   = NSLocalizedString(@"Create Printer",
                                              @"Privilege operation create printer");
    NSString *name        = [self printerName];
    NSString *uri         = [self deviceURI];
    NSString *location    = [self textOfField:createLocationTextField];
    NSString *description = [self textOfField:createDescriptionTextField];
    /* The name as it was typed is not lost. */
    if ([description length] == 0 && ![name isEqualToString:[self textOfField:createNameTextField]])
        description = [self textOfField:createNameTextField];
    NSString *model       = [[self driverOfModelPopup:createModelPopupButton] entry] ?: @"";
    NSString *modelKey    = [[self driverOfModelPopup:createModelPopupButton] key] ?: @"";
    NSString *chosenPaper = [[createPaperPopupButton selectedItem] representedObject];
    BOOL      enabled     = [createEnabledCheckBox       state] == NSOnState;
    BOOL      accepting   = [createAcceptingJobsCheckBox state] == NSOnState;
    BOOL      shared      = [createSharedCheckBox        state] == NSOnState;
    BOOL      isDefault   = [createDefaultCheckBox       state] == NSOnState;

    if (![self.operationCoordinator confirmPrivilegeForOperation:operation
                                                          target:name
                                                         command:@"lpadmin"]) return;

    /* The window closes at once; the writes go in the background. */
    PMPrinterManager *manager = self.printerManager;
    dispatch_async([PMPrinterFormController writeQueue], ^{
        NSMutableArray *failures = [NSMutableArray array];
        [self addFailureOfStep:^BOOL(NSError **error) {
            return [manager createPrinterWithName:name deviceURI:uri model:model
                                         location:location printerDescription:description
                                            error:error];
        } toFailures:failures];

        /* CUPS sometimes gives an error, such as a warning about the driver,
         * for a printer that it has created. */
        BOOL done = ([failures count] == 0);
        if (!done)
            for (PMPrinter *printer in [[PMCUPSClient sharedClient] getPrintersWithError:nil])
                if ([[printer name] isEqualToString:name]) done = YES;

        if (done) {
            /* Always: CUPS creates them paused and rejecting jobs. */
            [self setPrinter:name enabled:enabled accepting:accepting shared:shared
                    failures:failures];
            /* Without one, the paper would be that of the driver, almost always
             * Letter, whatever the printer has. */
            PMCUPSClient *client = [PMCUPSClient sharedClient];
            NSString *paper = chosenPaper;
            if (!paper) {
                paper = [client getPaperSizeOfDeviceURI:uri];
                if (![[[client getPaperSizesForDriverKey:modelKey] valueForKey:@"keyword"]
                        containsObject:paper ?: @""]) paper = nil;
            }
            if (paper)
                [self addFailureOfStep:^BOOL(NSError **error) {
                    return [manager setPrinterWithName:name paperSize:paper error:error];
                } toFailures:failures];
            if (isDefault)
                [self addFailureOfStep:^BOOL(NSError **error) {
                    return [manager setDefaultPrinterWithName:name error:error];
                } toFailures:failures];
        }
        [self finishOperation:operation target:name command:@"lpadmin" done:done
                     failures:failures
                      partial:NSLocalizedString(@"Printer was created, but some settings "
                                                @"could not be applied:\n%@",
                                                @"Partial create error")];
    });
    [createPrinterWindow orderOut:sender];
}

@end
