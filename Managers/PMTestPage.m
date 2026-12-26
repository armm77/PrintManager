/*
   Project: PrintManager
   Module:  PMTestPage
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMTestPage.h"
#import "../Models/PMDeviceURI.h"
#import "../Models/PMPrinter.h"

#include <stdlib.h>
#include <unistd.h>

@implementation PMTestPage

/* A PostScript string. What ISO Latin 1 does not have becomes something
 * similar or "?". */
+ (NSString *)stringWithText:(NSString *)text
{
    NSData *data = [text dataUsingEncoding:NSISOLatin1StringEncoding
                      allowLossyConversion:YES];
    const unsigned char *bytes = [data bytes];
    NSMutableString *string = [NSMutableString stringWithString:@"("];
    for (NSUInteger i = 0; i < [data length]; i++) {
        unsigned char c = bytes[i];
        if (c == '(' || c == ')' || c == '\\')
            [string appendFormat:@"\\%c", c];
        else if (c < 32 || c > 126)
            [string appendFormat:@"\\%03o", c];
        else
            [string appendFormat:@"%c", c];
    }
    [string appendString:@")"];
    return string;
}

+ (NSString *)pageForPrinter:(PMPrinter *)printer paper:(NSSize)paper
{
    NSString *file = [[NSBundle mainBundle] pathForResource:@"TestPage" ofType:@"ps"];
    NSString *body = file ? [NSString stringWithContentsOfFile:file
                                                      encoding:NSASCIIStringEncoding
                                                         error:NULL] : nil;
    if ([body length] == 0) return nil;

    /* Of the address, only the host: the rest may have a password. */
    NSString *date = [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                    dateStyle:NSDateFormatterMediumStyle
                                                    timeStyle:NSDateFormatterShortStyle];
    /* The space before "AM" is a narrow one, which Latin 1 does not have. */
    date = [date stringByReplacingOccurrencesOfString:@" " withString:@" "];
    NSArray *rows = @[
        @[ NSLocalizedString(@"Printer:",  @"Test page"), [printer name] ?: @"" ],
        @[ NSLocalizedString(@"Model:",    @"Test page"), [printer makeAndModel] ?: @"" ],
        @[ NSLocalizedString(@"Location:", @"Test page"), [printer location] ?: @"" ],
        @[ NSLocalizedString(@"Host:",     @"Test page"),
           [PMDeviceURI hostOfURI:[printer deviceURI]] ],
        @[ NSLocalizedString(@"Date:",     @"Test page"), date ?: @"" ] ];

    NSMutableString *page = [NSMutableString stringWithFormat:
        @"%%!PS-Adobe-3.0\n%%%%Pages: 1\n%%%%EndComments\n%%%%Page: 1 1\n"];
    /* CUPS does not tell the printer the size of the paper: the document has to.
     * A printer that refuses it goes on with its own. */
    if (paper.width > 0 && paper.height > 0)
        [page appendFormat:@"[ { << /PageSize [%.0f %.0f] >> setpagedevice } stopped cleartomark\n",
                           paper.width, paper.height];
    [page appendFormat:@"/Title %@ def\n/Rows [\n",
        [self stringWithText:NSLocalizedString(@"PrintManager Test Page", @"Test page title")]];
    for (NSArray *row in rows)
        if ([[row objectAtIndex:1] length] > 0)
            [page appendFormat:@"[%@ %@]\n", [self stringWithText:[row objectAtIndex:0]],
                                             [self stringWithText:[row objectAtIndex:1]]];
    [page appendFormat:@"] def\n%@", body];
    return page;
}

+ (NSString *)writePageForPrinter:(PMPrinter *)printer paper:(NSSize)paper
{
    NSData *data = [[self pageForPrinter:printer paper:paper]
                        dataUsingEncoding:NSASCIIStringEncoding];
    if ([data length] == 0) return nil;

    char path[1024];
    if (![[NSTemporaryDirectory() stringByAppendingPathComponent:@"printmanager-XXXXXX"]
            getFileSystemRepresentation:path maxLength:sizeof(path)]) return nil;
    int fd = mkstemp(path);
    if (fd < 0) return nil;
    BOOL ok = write(fd, [data bytes], [data length]) == (ssize_t)[data length];
    close(fd);
    if (!ok) unlink(path);
    return ok ? [[NSFileManager defaultManager]
                    stringWithFileSystemRepresentation:path length:strlen(path)] : nil;
}

@end
