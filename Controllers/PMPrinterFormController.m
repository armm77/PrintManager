/*
   Project: PrintManager
   Module:  PMPrinterFormController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMPrinterFormController.h"
#import "PMOperationCoordinator.h"
#import "PMPrintersController.h"
#import "../Managers/PMModelCatalog.h"
#import "../Managers/PMPrinterManager.h"

#include <dispatch/dispatch.h>

@implementation PMPrinterFormController

@synthesize printerManager       = _printerManager;
@synthesize operationCoordinator = _operationCoordinator;
@synthesize printersController   = _printersController;

- (void)updateURI
{
    [self doesNotRecognizeSelector:_cmd];
}

- (IBAction)connectionFieldChanged:(id)sender
{
    [self updateURI];
}

/* ── Controls ────────────────────────────────────────────────────── */

- (NSString *)textOfField:(NSTextField *)field
{
    return [[field stringValue] stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

- (void)fillProtocolPopup:(NSPopUpButton *)popup
{
    [popup removeAllItems];
    [popup addItemsWithTitles:[PMDeviceURI protocolTitles]];
    [popup selectItemAtIndex:PMProtocolIPP];
}

- (void)setDefaultsOfProtocol:(PMProtocol)protocol
                    portField:(NSTextField *)portField
                   queueField:(NSTextField *)queueField
{
    [portField  setStringValue:[PMDeviceURI defaultPortForProtocol:protocol]];
    [queueField setStringValue:[PMDeviceURI defaultQueueForProtocol:protocol]];
    [queueField setEnabled:protocol != PMProtocolSocket];
}

- (void)fillMakePopup:(NSPopUpButton *)popup drivers:(NSArray<PMDriver *> *)drivers
{
    [popup removeAllItems];
    [popup addItemWithTitle:NSLocalizedString(@"All", @"Make popup all makes item")];
    [popup addItemsWithTitles:[PMModelCatalog makesOfDrivers:drivers]];
    [popup selectItemAtIndex:0];
}

- (NSArray<PMDriver *> *)drivers:(NSArray<PMDriver *> *)drivers
                     ofMakePopup:(NSPopUpButton *)popup
{
    if ([popup indexOfSelectedItem] <= 0) return drivers;      /* All */

    NSString       *make  = [popup titleOfSelectedItem];
    NSMutableArray *found = [NSMutableArray array];
    for (PMDriver *driver in drivers)
        if ([[driver make] caseInsensitiveCompare:make] == NSOrderedSame)
            [found addObject:driver];
    return found;
}

- (void)fillModelPopup:(NSPopUpButton *)popup drivers:(NSArray<PMDriver *> *)drivers
{
    [popup removeAllItems];
    /* A popup keeps only one item with each title, and moves the rest: so
     * the driver is in the item, and not in the same place of the list. */
    NSMutableSet *names = [NSMutableSet set];
    for (PMDriver *driver in drivers) {
        if ([names containsObject:[driver name]]) continue;
        [names addObject:[driver name]];
        [popup addItemWithTitle:[driver name]];
        [[popup lastItem] setRepresentedObject:driver];
    }
    [popup setEnabled:[drivers count] > 0];
    if ([drivers count] == 0)
        [popup addItemWithTitle:NSLocalizedString(@"No models found",
                                                  @"Model popup no results")];
    [popup selectItemAtIndex:0];
}

- (PMDriver *)driverOfModelPopup:(NSPopUpButton *)popup
{
    id driver = [[popup selectedItem] representedObject];
    return [driver isKindOfClass:[PMDriver class]] ? driver : nil;
}

/* ── Operations ──────────────────────────────────────────────────── */

- (NSString *)problemWithName:(NSString *)name URI:(NSString *)uri
{
    static NSCharacterSet *sForbidden = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sForbidden = [[NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-@"]
                invertedSet];
    });

    if ([name length] == 0)
        return NSLocalizedString(@"Printer name is required.",
                                 @"Printer name validation error");
    if ([name rangeOfCharacterFromSet:sForbidden].location != NSNotFound)
        return NSLocalizedString(@"Printer name contains unsupported characters. "
                                 @"Use letters, numbers, dot, underscore, dash or @.",
                                 @"Printer name characters validation error");
    if ([name length] > 127)        /* RFC 8011, 5.4.4 */
        return NSLocalizedString(@"Printer name exceeds 127 characters (CUPS limit).",
                                 @"Printer name length validation error");
    if ([uri length] == 0)
        return NSLocalizedString(@"Device URI is required.",
                                 @"Device URI validation error");
    return nil;
}

- (void)showInvalid:(NSString *)problem
{
    [_operationCoordinator showMessage:problem
                                 title:NSLocalizedString(@"Invalid Printer Configuration",
                                                         @"Invalid printer configuration title")];
}

+ (dispatch_queue_t)writeQueue
{
    static dispatch_queue_t sQueue;
    static dispatch_once_t  sOnce;
    dispatch_once(&sOnce, ^{
        sQueue = dispatch_queue_create("com.printmanager.form.write", DISPATCH_QUEUE_SERIAL);
    });
    return sQueue;
}

- (void)addFailureOfStep:(BOOL (^)(NSError **error))step
              toFailures:(NSMutableArray<NSString *> *)failures
{
    NSError *error = nil;
    if (step(&error)) return;
    [failures addObject:[error localizedDescription]
        ?: NSLocalizedString(@"The CUPS operation failed.",
                             @"Generic CUPS operation failure")];
}

- (void)setPrinter:(NSString *)name
           enabled:(BOOL)enabled
         accepting:(BOOL)accepting
            shared:(BOOL)shared
          failures:(NSMutableArray<NSString *> *)failures
{
    PMPrinterManager *manager = _printerManager;
    [self addFailureOfStep:^BOOL(NSError **error) {
        return enabled ? [manager resumePrinterWithName:name error:error]
                       : [manager pausePrinterWithName:name  error:error];
    } toFailures:failures];
    [self addFailureOfStep:^BOOL(NSError **error) {
        return [manager setPrinterWithName:name acceptingJobs:accepting error:error];
    } toFailures:failures];
    [self addFailureOfStep:^BOOL(NSError **error) {
        return [manager setPrinterWithName:name shared:shared error:error];
    } toFailures:failures];
}

- (void)finishOperation:(NSString *)operation
                 target:(NSString *)name
                command:(NSString *)command
                   done:(BOOL)done
               failures:(NSArray<NSString *> *)failures
                partial:(NSString *)partial
{
    [_operationCoordinator recordResultOfOperation:operation target:name
                                           command:command done:done failures:failures];
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([failures count] > 0) {
            NSString *text = [failures componentsJoinedByString:@"\n"];
            if (done && partial) text = [NSString stringWithFormat:partial, text];
            [self->_operationCoordinator showMessage:text title:operation];
        }
        [self->_printersController refreshPrinters:nil];
    });
}

@end
