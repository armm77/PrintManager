/*
   Project: PrintManager
   Module:  PMModifyPrinterController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMModifyPrinterController.h"
#import "PMLocalization.h"
#import "PMOperationCoordinator.h"
#import "PMWindow.h"
#import "../Helpers/printmanagerd/PMPlatform.h"
#import "../Managers/PMCUPSClient.h"
#import "../Managers/PMModelCatalog.h"
#import "../Managers/PMPrinterManager.h"
#import "../Models/PMPaperSize.h"
#import "../Models/PMPrinter.h"

@interface PMModifyPrinterController ()
- (BOOL)loadWindowIfNeeded;
- (void)fillWithPrinter:(PMPrinter *)printer paper:(NSString *)paper
                  sizes:(NSArray<PMPaperSize *> *)sizes;
- (void)loadDriverOfPrinter:(NSString *)name makeAndModel:(NSString *)makeAndModel;
- (void)fillModels;
- (nullable NSString *)model;
- (void)fillPapers:(NSArray<PMPaperSize *> *)sizes selected:(NSString *)paper;
- (NSString *)paper;
- (void)fillOptions:(NSArray *)ppdOptions;
- (NSDictionary<NSString *, NSPopUpButton *> *)optionPopups;
- (NSDictionary *)selectedOptions;
- (NSString *)printerName;
- (NSString *)deviceURI;
@end

@implementation PMModifyPrinterController

/* ── Window ──────────────────────────────────────────────────────── */

- (BOOL)loadWindowIfNeeded
{
    if (modifyWindow) return YES;
    [NSBundle loadNibNamed:@"ModifyPrinter" owner:self];
    if (!modifyWindow) return NO;
    PMLocalizeWindow(modifyWindow);

    /* The address follows these fields as they are typed. */
    for (NSTextField *field in @[ modifyHostNameTextField, modifyPortTextField,
                                  modifyQueuePathTextField, modifyURITextField ])
        [field setDelegate:self];
    return YES;
}

- (void)showPrinter:(PMPrinter *)printer
{
    NSString *title = NSLocalizedString(@"Modify Printer", @"Modify printer title");
    if (!printer) {
        [self.operationCoordinator showMessage:
            NSLocalizedString(@"Select a printer before opening the modify window.",
                              @"No printer selected modify message") title:title];
        return;
    }
    if (![self loadWindowIfNeeded]) {
        [self.operationCoordinator showMessage:
            NSLocalizedString(@"The modify window could not be loaded. "
                              @"Check ModifyPrinter.gorm File Owner and outlet connections.",
                              @"Modify window load error") title:title];
        return;
    }

    /* The window appears when CUPS answers, without blocking the others. If
     * another printer is chosen meanwhile, only the last one is shown. */
    NSString *name = [printer name];
    _requested = name;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        PMCUPSClient *client = [PMCUPSClient sharedClient];
        /* If CUPS does not answer, what the list knows of it. */
        PMPrinter *current = printer;
        for (PMPrinter *p in [client getPrintersWithError:nil])
            if ([[p name] isEqualToString:name]) current = p;
        NSString *paper = [client getDefaultPaperSizeForPrinter:name error:nil];
        NSArray  *sizes = [client getPaperSizesForPrinter:name error:nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (![name isEqualToString:self->_requested]) return;
            self->_requested = nil;
            [self fillWithPrinter:current paper:paper ?: [current paperSize] ?: @"" sizes:sizes];
            PMShowWindow(self->modifyWindow);
        });
    });
}

- (void)fillWithPrinter:(PMPrinter *)printer paper:(NSString *)paper
                  sizes:(NSArray<PMPaperSize *> *)sizes
{
    NSString *name = [printer name];
    NSString *uri  = [printer deviceURI] ?: @"";

    /* Nothing of what was done with the printer shown before. */
    _URITyped      = NO;
    _proposedQueue = nil;
    _drivers       = nil;
    _installed     = nil;
    _initialModel  = nil;

    [modifyWindow setTitle:[NSString stringWithFormat:
        NSLocalizedString(@"Modify Printer - %@", @"Modify window title"), name]];
    [modifyNameTextField        setStringValue:name];
    [modifyNameTextField        setEnabled:NO];
    [modifyLocationTextField    setStringValue:[printer location] ?: @""];
    [modifyDescriptionTextField setStringValue:[printer printerDescription] ?: @""];

    PMProtocol protocol = [PMDeviceURI protocolOfURI:uri];
    [self fillProtocolPopup:modifyCommunicationPopUpButton];
    [modifyCommunicationPopUpButton selectItemAtIndex:protocol];

    /* Others, such as "usb://" and "dnssd://", only have the address. */
    BOOL      hasHost = [PMDeviceURI URINeedsHost:uri];
    NSString *host    = hasHost ? [PMDeviceURI hostOfURI:uri]  : @"";
    NSString *queue   = hasHost ? [PMDeviceURI queueOfURI:uri] : @"";
    /* Without the first slash, which is added back on making the address. */
    if ([queue hasPrefix:@"/"]) queue = [queue substringFromIndex:1];
    [modifyHostNameTextField  setStringValue:host];
    [modifyPortTextField      setStringValue:[PMDeviceURI portOfURI:uri]];
    [modifyQueuePathTextField setStringValue:queue];
    [modifyQueuePathTextField setEnabled:protocol != PMProtocolSocket];
    [modifyURITextField       setStringValue:uri];
    [modifyIPAddressTextField setStringValue:host];

    [modifyEnabledButton       setState:[printer isPaused]         ? NSOffState : NSOnState];
    [modifyAcceptingJobsButton setState:[printer isAcceptingJobs]  ? NSOnState : NSOffState];
    [modifySharedButton        setState:[printer isShared]         ? NSOnState : NSOffState];
    [modifyDefaultCheckBox     setState:[printer isDefaultPrinter] ? NSOnState : NSOffState];
    _wasDefault = [printer isDefaultPrinter];

    [self fillPapers:sizes selected:[paper length] > 0 ? paper : @"Letter"];

    /* The controls cannot represent every address (usb://, hp:/, credentials,
     * query strings…), so what they give back may differ from the real one.
     * Keep it to know on saving whether the user has changed the address. */
    _initialURI   = [self deviceURI];
    _initialPaper = [self paper];

    /* The driver and its options arrive later: until then there are none,
     * rather than those of the printer shown before. */
    [modifyMakePopupButton  setEnabled:NO];
    [modifyModelPopUpButton removeAllItems];
    [modifyModelPopUpButton addItemWithTitle:
        NSLocalizedString(@"Loading drivers...", @"Modify model popup loading")];
    [modifyModelPopUpButton setEnabled:NO];
    [self fillOptions:@[]];

    [self loadDriverOfPrinter:name makeAndModel:[printer makeAndModel] ?: @""];
}

- (NSString *)printerName
{
    return [self textOfField:modifyNameTextField];
}

/* ── Address ─────────────────────────────────────────────────────── */

/* What a field lacks is taken from the address on show. */
- (NSString *)deviceURI
{
    NSString *uri   = [self textOfField:modifyURITextField];
    NSString *host  = [self textOfField:modifyHostNameTextField];
    NSString *port  = [self textOfField:modifyPortTextField];
    NSString *queue = [self textOfField:modifyQueuePathTextField];
    if (_URITyped && [uri length] > 0) return uri;

    BOOL hasHost = [PMDeviceURI URINeedsHost:uri];
    if ([host length] == 0 && hasHost) host = [PMDeviceURI hostOfURI:uri];
    if ([host length] == 0) return uri;
    if ([port length] == 0) port = [PMDeviceURI portOfURI:uri];
    if ([queue length] == 0)
        queue = [_proposedQueue length] > 0 ? _proposedQueue
              : hasHost                     ? [PMDeviceURI queueOfURI:uri] : @"";
    return [PMDeviceURI URIWithHost:host port:port queue:queue
                           protocol:[modifyCommunicationPopUpButton indexOfSelectedItem]];
}

- (void)updateURI
{
    NSString *uri = [self deviceURI];
    if ([uri length] > 0) [modifyURITextField setStringValue:uri];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
    _URITyped = ([notification object] == modifyURITextField);
    if (!_URITyped) [self updateURI];
}

- (IBAction)modifyProtocolPopupChanged:(id)sender
{
    PMProtocol protocol = [modifyCommunicationPopUpButton indexOfSelectedItem];
    _URITyped      = NO;
    _proposedQueue = [PMDeviceURI defaultQueueForProtocol:protocol];
    [self setDefaultsOfProtocol:protocol portField:modifyPortTextField
                     queueField:modifyQueuePathTextField];
    [self updateURI];
}

/* ── Driver ──────────────────────────────────────────────────────── */

/* The driver of the printer and its options, which printmanagerd reads, and
 * the list of drivers. The options go last: if they take long, or fail, the
 * make and the model are already there. */
- (void)loadDriverOfPrinter:(NSString *)name makeAndModel:(NSString *)makeAndModel
{
    PMPrinterManager *manager = self.printerManager;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        BOOL hasPPD = [[NSFileManager defaultManager] fileExistsAtPath:
            [NSString stringWithFormat:@PM_CUPS_CONFDIR "/ppd/%@.ppd", name]];
        NSDictionary *ppd = hasPPD ? [manager readPPDForPrinterName:name] : nil;

        /* What CUPS says, in case the PPD cannot be read (printmanagerd
         * stopped). Empty if not known: never the name of another driver. */
        NSString *driver = makeAndModel;
        if ([[ppd objectForKey:@"NickName"] length] > 0)
            driver = [ppd objectForKey:@"NickName"];
        else if ([[ppd objectForKey:@"ModelName"] length] > 0)
            driver = [ppd objectForKey:@"ModelName"];
        NSString *file    = [ppd objectForKey:@"PCFileName"] ?: @"";
        NSArray  *drivers = [PMModelCatalog drivers];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (![[self printerName] isEqualToString:name]) return;
            self->_drivers    = drivers;
            self->_driverName = driver;
            self->_driverFile = [PMDriver baseNameOfFile:file];
            self->_installed  = [PMDriver installedDriverWithTitle:[driver length] > 0
                ? [NSString stringWithFormat:NSLocalizedString(@"Current driver: %@",
                      @"First item of the models"), driver]
                : NSLocalizedString(@"Current driver: unchanged",
                      @"First item of the models, driver not known")];

            [self fillMakePopup:self->modifyMakePopupButton drivers:drivers];
            [self->modifyMakePopupButton setEnabled:YES];
            NSString *make = [PMModelCatalog makeOfDriverNamed:driver file:file
                URI:[self textOfField:self->modifyURITextField] inDrivers:drivers];
            if (make) [self->modifyMakePopupButton selectItemWithTitle:make];
            [self fillModels];
            self->_initialModel = [self model];
        });

        NSArray *options = hasPPD ? [manager readPPDOptionsForPrinterName:name] : @[];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([[self printerName] isEqualToString:name]) [self fillOptions:options];
        });
    });
}

/* "Current driver: …" and the models of the chosen make.
 *
 * The model of the printer is selected only if it is in the list for sure: by
 * its name or, if the name is not known, by the file of its PPD. Otherwise
 * "Current driver: …" is, which changes nothing on saving. */
- (void)fillModels
{
    if (!_installed) return;
    [self fillModelPopup:modifyModelPopUpButton
                 drivers:[@[ _installed ] arrayByAddingObjectsFromArray:
                             [self drivers:_drivers ofMakePopup:modifyMakePopupButton]]];

    for (NSMenuItem *item in [modifyModelPopUpButton itemArray]) {
        PMDriver *driver = [item representedObject];
        if (driver == _installed) continue;
        if ([_driverName length] > 0
                ? [[driver name] caseInsensitiveCompare:_driverName] == NSOrderedSame
                : [_driverFile length] > 0
                    && [[PMDriver baseNameOfFile:[driver key]]
                           caseInsensitiveCompare:_driverFile] == NSOrderedSame) {
            [modifyModelPopUpButton selectItem:item];
            break;
        }
    }
    [modifyModelPopUpButton synchronizeTitleAndSelectedItem];
}

/* The key of the chosen model; nil for the one that the printer has. */
- (NSString *)model
{
    NSString *key = [[self driverOfModelPopup:modifyModelPopUpButton] key];
    return [key length] > 0 ? key : nil;
}

- (IBAction)modifyMakePopupChanged:(id)sender
{
    [self fillModels];
}

/* The papers are those of the new driver. */
- (IBAction)modifyModelPopupChanged:(id)sender
{
    NSString *model = [self model];
    NSString *name  = [self printerName];
    if (!model) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSArray *sizes = [[PMCUPSClient sharedClient] getPaperSizesForDriverKey:model];
        dispatch_async(dispatch_get_main_queue(), ^{
            /* Another model or printer may have been chosen meanwhile. */
            if ([sizes count] > 0 && [[self printerName] isEqualToString:name]
                && [[self model] isEqualToString:model])
                [self fillPapers:sizes selected:[self paper]];
        });
    });
}

/* ── Paper ───────────────────────────────────────────────────────── */

- (void)fillPapers:(NSArray<PMPaperSize *> *)sizes selected:(NSString *)paper
{
    NSMenuItem *exact = nil, *similar = nil;
    [modifyPaperSizePopupButton removeAllItems];
    for (PMPaperSize *size in sizes) {
        [modifyPaperSizePopupButton addItemWithTitle:size.displayName];
        NSMenuItem *item = (NSMenuItem *)[modifyPaperSizePopupButton lastItem];
        [item setRepresentedObject:size.keyword];
        if ([size.keyword caseInsensitiveCompare:paper] == NSOrderedSame)
            exact = item;
        else if (!similar && [paper length] > 0
                 && [size.keyword rangeOfString:paper
                         options:NSCaseInsensitiveSearch].location != NSNotFound)
            similar = item;
    }
    if (exact || similar)
        [modifyPaperSizePopupButton selectItem:exact ?: similar];
    else if ([modifyPaperSizePopupButton numberOfItems] > 0)
        [modifyPaperSizePopupButton selectItemAtIndex:0];
}

- (NSString *)paper
{
    return [[modifyPaperSizePopupButton selectedItem] representedObject] ?: @"Letter";
}

/* ── Driver options ──────────────────────────────────────────────── */

/* PPD keyword → its popup. To offer another option, add its popup to the
 * .gorm, its outlet and a line here. PageSize is not one of them: the paper
 * has its own popup. */
- (NSDictionary<NSString *, NSPopUpButton *> *)optionPopups
{
    return @{ @"Resolution" : modifyResolutionPopup,
              @"Duplex"     : modifyDuplexPopup,
              @"InputSlot"  : modifyInputSlotPopup };
}

/* An option that the driver does not have leaves its popup disabled. */
- (void)fillOptions:(NSArray *)ppdOptions
{
    NSMutableDictionary *options  = [NSMutableDictionary dictionary];
    NSMutableDictionary *defaults = [NSMutableDictionary dictionary];
    for (NSDictionary *option in ppdOptions) {
        if (![option isKindOfClass:[NSDictionary class]]) continue;
        NSString *keyword = [option objectForKey:@"keyword"];
        if ([keyword length] == 0) continue;
        [options setObject:option forKey:keyword];
        id value = [option objectForKey:@"default"];
        if ([value isKindOfClass:[NSString class]]) [defaults setObject:value forKey:keyword];
    }

    /* What the user saved (lpoptions) goes before the default of the PPD. */
    NSDictionary *saved  = [options count] > 0
        ? [[PMCUPSClient sharedClient] savedOptionsForPrinter:[self printerName]] : nil;
    NSDictionary *popups = [self optionPopups];
    for (NSString *keyword in popups) {
        NSPopUpButton *popup    = [popups objectForKey:keyword];
        NSMenuItem    *byUser   = nil, *byDriver = nil;
        [popup removeAllItems];
        for (NSDictionary *choice in [[options objectForKey:keyword] objectForKey:@"choices"]) {
            NSString *value = [choice objectForKey:@"keyword"];
            NSString *label = [choice objectForKey:@"label"];
            if ([value length] == 0) continue;
            [popup addItemWithTitle:[label length] > 0 ? label : value];
            [[popup lastItem] setRepresentedObject:value];
            if ([value isEqualToString:[saved objectForKey:keyword]])
                byUser = (NSMenuItem *)[popup lastItem];
            if ([value isEqualToString:[defaults objectForKey:keyword]])
                byDriver = (NSMenuItem *)[popup lastItem];
        }
        BOOL available = ([popup numberOfItems] > 0);
        if (!available)
            [popup addItemWithTitle:NSLocalizedString(@"Not available",
                                                      @"Driver option not available")];
        [popup setEnabled:available];
        if (byUser || byDriver) [popup selectItem:byUser ?: byDriver];
        else                    [popup selectItemAtIndex:0];
    }
    _initialOptions = [self selectedOptions];
    _driverDefaults = defaults;
}

- (NSDictionary *)selectedOptions
{
    NSMutableDictionary *selected = [NSMutableDictionary dictionary];
    NSDictionary        *popups   = [self optionPopups];
    for (NSString *keyword in popups) {
        id value = [[[popups objectForKey:keyword] selectedItem] representedObject];
        if (value) [selected setObject:value forKey:keyword];
    }
    return selected;
}

- (IBAction)modifyResolutionPopupChanged:(id)sender { }
- (IBAction)modifyDuplexPopupChanged:(id)sender     { }
- (IBAction)modifyInputSlotPopupChanged:(id)sender  { }

/* ── Saving ──────────────────────────────────────────────────────── */

- (IBAction)okModifyPrinter:(id)sender
{
    NSString *name    = [self printerName];
    NSString *uri     = [self deviceURI];
    NSString *problem = [self problemWithName:name URI:uri];
    if (problem) {
        [self showInvalid:problem];
        return;
    }

    /* An address nobody has changed is not sent, and CUPS keeps its own. */
    if ([uri isEqualToString:_initialURI]) uri = @"";
    /* The model on show is a guess from the name of the installed driver:
     * sending it back would reinstall it, or replace it by another. */
    NSString *model = [self model];
    if ([model isEqualToString:_initialModel]) model = nil;
    /* The paper is sent if it is not the driver's default yet, or for the new
     * driver to keep it. */
    NSString *paper = [self paper];
    if (!model && [paper isEqualToString:
            [_driverDefaults objectForKey:@"PageSize"] ?: _initialPaper]) paper = @"";
    /* Only the options that are not the driver's defaults yet. If the driver
     * is a new one, only those the user has changed: it may lack the rest. */
    NSDictionary        *selected = [self selectedOptions];
    NSDictionary        *before   = model ? _initialOptions : _driverDefaults;
    NSMutableDictionary *options  = [NSMutableDictionary dictionary];
    for (NSString *keyword in selected) {
        NSString *value = [selected objectForKey:keyword];
        if (![value isEqualToString:[before objectForKey:keyword]])
            [options setObject:value forKey:keyword];
    }

    NSString *operation   = NSLocalizedString(@"Modify Printer",
                                              @"Privilege operation modify printer");
    NSString *location    = [self textOfField:modifyLocationTextField];
    NSString *description = [self textOfField:modifyDescriptionTextField];
    BOOL      enabled     = [modifyEnabledButton       state] == NSOnState;
    BOOL      accepting   = [modifyAcceptingJobsButton state] == NSOnState;
    BOOL      shared      = [modifySharedButton        state] == NSOnState;
    BOOL      isDefault   = [modifyDefaultCheckBox     state] == NSOnState;
    BOOL      wasDefault  = _wasDefault;

    if (![self.operationCoordinator confirmPrivilegeForOperation:operation
                                                          target:name
                                                         command:@"lpadmin"]) return;

    /* The window closes at once; the writes go in the background. */
    PMPrinterManager *manager = self.printerManager;
    dispatch_async([PMPrinterFormController writeQueue], ^{
        NSMutableArray *failures = [NSMutableArray array];
        [self addFailureOfStep:^BOOL(NSError **error) {
            return [manager modifyPrinterWithName:name deviceURI:uri model:model
                                         location:location printerDescription:description
                                            error:error];
        } toFailures:failures];
        BOOL done = ([failures count] == 0);

        if (done) {
            [self setPrinter:name enabled:enabled accepting:accepting shared:shared
                    failures:failures];
            [self addFailureOfStep:^BOOL(NSError **error) {
                return [manager setPrinterWithName:name paperSize:paper error:error];
            } toFailures:failures];
            [self addFailureOfStep:^BOOL(NSError **error) {
                return [manager setPrinterWithName:name options:options error:error];
            } toFailures:failures];

            /* CUPS cannot be left without a default printer: if this one no
             * longer is, the first of the others becomes it. If there is no
             * other, this one still is. */
            NSString *newDefault = isDefault ? name : nil;
            if (!isDefault && wasDefault)
                for (PMPrinter *p in [[PMCUPSClient sharedClient] getPrintersWithError:nil])
                    if (!newDefault && ![[p name] isEqualToString:name]) newDefault = [p name];
            if (newDefault)
                [self addFailureOfStep:^BOOL(NSError **error) {
                    return [manager setDefaultPrinterWithName:newDefault error:error];
                } toFailures:failures];
        }
        [self finishOperation:operation target:name command:@"lpadmin" done:done
                     failures:failures
                      partial:NSLocalizedString(@"Printer was modified, but some settings "
                                                @"could not be applied:\n%@",
                                                @"Partial modify error")];
    });
    [modifyWindow orderOut:sender];
}

- (IBAction)cancelModifyPrinter:(id)sender
{
    [modifyWindow orderOut:sender];
}

- (IBAction)deleteModifiedPrinter:(id)sender
{
    NSString *name      = [self printerName];
    NSString *operation = NSLocalizedString(@"Delete Printer",
                                            @"Privilege operation delete printer");
    NSInteger choice = NSRunAlertPanel(operation,
        [NSString stringWithFormat:
            NSLocalizedString(@"Delete printer '%@'? This action cannot be undone.",
                              @"Delete printer confirmation"), name],
        NSLocalizedString(@"Delete", @"Delete button"),
        NSLocalizedString(@"Cancel", @"Cancel button"), nil);
    if (choice != NSAlertDefaultReturn) return;
    if (![self.operationCoordinator confirmPrivilegeForOperation:operation
                                                          target:name
                                                         command:@"lpadmin -x"]) return;

    /* After the changes still on their way, and without blocking the windows. */
    PMPrinterManager *manager = self.printerManager;
    dispatch_async([PMPrinterFormController writeQueue], ^{
        NSMutableArray *failures = [NSMutableArray array];
        [self addFailureOfStep:^BOOL(NSError **error) {
            return [manager deletePrinterWithName:name error:error];
        } toFailures:failures];
        [self finishOperation:operation target:name command:@"lpadmin -x"
                         done:[failures count] == 0 failures:failures partial:nil];
    });
    [modifyWindow orderOut:sender];
}

@end
