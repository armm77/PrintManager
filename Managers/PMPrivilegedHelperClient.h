/*
   Project: PrintManager
   Module:  PMPrivilegedHelperClient
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * PMPrivilegedHelperClient
 *
 * Client-side proxy for privileged printer-administration operations. Every
 * call is dispatched to the printmanagerd daemon over its Unix domain socket
 * (PMHelperConnection); the daemon authenticates the caller via SO_PEERCRED
 * (lpadmin group) and re-validates every argument before touching CUPS.
 *
 * There is no in-process privilege escalation here: no sudo, no pkexec, no
 * setuid helper. The daemon is the single privileged backend.
 */
@interface PMPrivilegedHelperClient : NSObject
{
@private
    /* PMHelperConnection — typed as id to avoid importing it in the header.
     * Allocated lazily on first use. */
    id _connection;
}

/** Reads key=value pairs from a printer's PPD file (runs as root in the
 *  daemon). Returns a dictionary with keys such as NickName, ModelName,
 *  PCFileName, DefaultPageSize; empty on error. */
- (NSDictionary *)readPPDForPrinter:(NSString *)name
                              error:(NSError * _Nullable * _Nullable)error;

/** Generic dispatch for daemon actions that have no dedicated wrapper
 *  (e.g. set-paper-size, set-default). Arguments use the form
 *  @[action, @"--name", name, @"--flag", value, ...]; they are translated
 *  to the daemon's JSON request and sent over the socket. */
- (BOOL)dispatchArguments:(NSArray *)arguments
                    error:(NSError * _Nullable * _Nullable)error;

- (BOOL)createPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError * _Nullable * _Nullable)error;

- (BOOL)modifyPrinterWithName:(NSString *)name
                    deviceURI:(NSString *)deviceURI
                        model:(NSString *)model
                     location:(NSString *)location
           printerDescription:(NSString *)printerDescription
                        error:(NSError * _Nullable * _Nullable)error;

- (BOOL)deletePrinterWithName:(NSString *)name
                        error:(NSError * _Nullable * _Nullable)error;

- (BOOL)pausePrinterWithName:(NSString *)name
                       error:(NSError * _Nullable * _Nullable)error;

- (BOOL)resumePrinterWithName:(NSString *)name
                        error:(NSError * _Nullable * _Nullable)error;

- (BOOL)setPrinterWithName:(NSString *)name
             acceptingJobs:(BOOL)accepting
                     error:(NSError * _Nullable * _Nullable)error;

- (BOOL)setPrinterWithName:(NSString *)name
                    shared:(BOOL)shared
                     error:(NSError * _Nullable * _Nullable)error;

- (BOOL)printTestPageForPrinter:(NSString *)name
                       filePath:(NSString *)filePath
                          error:(NSError * _Nullable * _Nullable)error;

- (BOOL)deleteJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error;
- (BOOL)holdJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error;
- (BOOL)resumeJobWithID:(NSString *)jobID error:(NSError * _Nullable * _Nullable)error;

/** Reads the full set of user-selectable PPD options for a printer
 *  (sends read-ppd with keys "options"; runs as root in the daemon).
 *  Returns an array of { keyword, label, default, choices:[{keyword,label}] }
 *  dictionaries; empty on error. */
- (NSArray *)readPPDOptionsForPrinter:(NSString *)name
                                error:(NSError * _Nullable * _Nullable)error;

/** Applies a set of PPD option defaults in one modify-printer request.
 *  options maps PPD option keyword → choice keyword
 *  (e.g. @{ @"Resolution": @"600dpi", @"Duplex": @"DuplexNoTumble" }). */
- (BOOL)setPrinterOptions:(NSDictionary *)options
               forPrinter:(NSString *)name
                    error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
