/*
   Project: PrintManager
   Module:  PMPrinterFormController
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <AppKit/AppKit.h>
#import "../Models/PMDeviceURI.h"
#import "../Models/PMDriver.h"

NS_ASSUME_NONNULL_BEGIN

@class PMPrinterManager;
@class PMOperationCoordinator;
@class PMPrintersController;

/**
 * PMPrinterFormController
 *
 * What the windows to create and to modify a printer have in common: the
 * protocol, make and model popups, the checks of what is typed, and how the
 * changes are sent. See PMCreatePrinterController and
 * PMModifyPrinterController, which own the windows.
 */
@interface PMPrinterFormController : NSObject <NSTextFieldDelegate>
{
@protected
    /* The address was typed in its own field, so it is used as it is, instead
     * of the one made with the host, port and queue. */
    BOOL _URITyped;
}

/** Injected by PrintManagerController. */
@property (nonatomic, assign) PMPrinterManager       *printerManager;
@property (nonatomic, assign) PMOperationCoordinator *operationCoordinator;
@property (nonatomic, assign) PMPrintersController   *printersController;

/** For the subclasses: shows the address that the other fields make. */
- (void)updateURI;

/** The host, the port or the queue has changed. */
- (IBAction)connectionFieldChanged:(nullable id)sender;

/* ── Controls ────────────────────────────────────────────────────── */

/** The text of a field without the blanks around it. */
- (NSString *)textOfField:(NSTextField *)field;

- (void)fillProtocolPopup:(NSPopUpButton *)popup;

/** Puts the port and the queue proposed for a protocol. */
- (void)setDefaultsOfProtocol:(PMProtocol)protocol
                    portField:(NSTextField *)portField
                   queueField:(NSTextField *)queueField;

/** "All" and then the makes of the drivers. */
- (void)fillMakePopup:(NSPopUpButton *)popup drivers:(NSArray<PMDriver *> *)drivers;

/** The drivers of the make chosen in its popup. */
- (NSArray<PMDriver *> *)drivers:(NSArray<PMDriver *> *)drivers
                     ofMakePopup:(NSPopUpButton *)popup;

/** The names of the drivers; each item keeps its own. */
- (void)fillModelPopup:(NSPopUpButton *)popup drivers:(NSArray<PMDriver *> *)drivers;

- (nullable PMDriver *)driverOfModelPopup:(NSPopUpButton *)popup;

/* ── Operations ──────────────────────────────────────────────────── */

/** What is wrong with a name and an address, or nil. */
- (nullable NSString *)problemWithName:(NSString *)name URI:(NSString *)uri;

/** Tells the user that what is typed is not valid. */
- (void)showInvalid:(NSString *)problem;

/** The changes of both windows go here, one after another: none is lost or
 *  mixed with the next one, whatever window is opened meanwhile. */
+ (dispatch_queue_t)writeQueue;

/** Does a step and, if it fails, adds the reason to `failures`. */
- (void)addFailureOfStep:(BOOL (^)(NSError **error))step
              toFailures:(NSMutableArray<NSString *> *)failures;

/** Enabled, accepting jobs and shared, which both windows set. */
- (void)setPrinter:(NSString *)name
           enabled:(BOOL)enabled
         accepting:(BOOL)accepting
            shared:(BOOL)shared
          failures:(NSMutableArray<NSString *> *)failures;

/** Writes down the result, tells the user what has failed and refreshes the
 *  list. `partial` is the format for the failures of something done. From
 *  any thread. */
- (void)finishOperation:(NSString *)operation
                 target:(NSString *)name
                command:(NSString *)command
                   done:(BOOL)done
               failures:(NSArray<NSString *> *)failures
                partial:(nullable NSString *)partial;

@end

NS_ASSUME_NONNULL_END
