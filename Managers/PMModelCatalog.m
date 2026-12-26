/*
   Project: PrintManager
   Module:  PMModelCatalog
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMModelCatalog.h"
#import "PMCUPSClient.h"

#include <dispatch/dispatch.h>

#define PM_CATALOG_CACHE_TTL_SECONDS  (24.0 * 3600.0)

/* The list in memory, when it was got, and whether another one is on its way.
 * Used from the main thread and from the background: always with the lock. */
static NSArray *sDrivers = nil;
static NSDate  *sDate    = nil;
static BOOL     sLoading = NO;

static NSLock *PMCatalogLock(void)
{
    static NSLock *sLock = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{ sLock = [[NSLock alloc] init]; });
    return sLock;
}

@implementation PMModelCatalog

+ (NSArray<PMDriver *> *)driversWithEntries:(NSArray *)entries
{
    NSMutableArray *drivers = [NSMutableArray arrayWithCapacity:[entries count]];
    for (id entry in entries) {
        PMDriver *driver = [entry isKindOfClass:[NSString class]]
            ? [PMDriver driverWithEntry:entry] : nil;
        if (driver) [drivers addObject:driver];
    }
    return drivers;
}

/* The drivers that come with CUPS itself. */
+ (NSArray<PMDriver *> *)builtinDrivers
{
    static NSArray *sBuiltin = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sBuiltin = [self driversWithEntries:@[
            /* DYMO */
            @"drv:///sample.drv/dymo.ppd\tDYMO\tDYMO Label Printer",
            /* Epson */
            @"drv:///sample.drv/epson24.ppd\tEpson\tEpson 24-pin Series",
            @"drv:///sample.drv/epson9.ppd\tEpson\tEpson 9-pin Series",
            /* Fuji Xerox */
            @"drv:///sample.drv/fujixerox.ppd\tFuji Xerox\tFuji Xerox DocuPrint Series",
            /* Generic */
            @"drv:///sample.drv/generic-bw.ppd\tGeneric\tGeneric PCL Laser Printer",
            @"drv:///sample.drv/generic.ppd\tGeneric\tGeneric PostScript Printer",
            @"drv:///sample.drv/pxlcolor.ppd\tGeneric\tGeneric PCL 6/PCL XL Printer",
            /* HP */
            @"drv:///sample.drv/deskjet.ppd\tHP\tHP DeskJet Series",
            @"drv:///sample.drv/laserjet.ppd\tHP\tHP LaserJet Series PCL 4/5",
            /* Index */
            @"drv:///sample.drv/index3.ppd\tIndex\tIndex Label Printer v3",
            @"drv:///sample.drv/index4.ppd\tIndex\tIndex Label Printer v4",
            /* Intellitech */
            @"drv:///sample.drv/intelibar.ppd\tIntellitech\tIntellitech InteliBar Label Printer, 2.3",
            /* Oki */
            @"drv:///sample.drv/oki24.ppd\tOki\tOki 24-pin Series",
            @"drv:///sample.drv/oki9.ppd\tOki\tOki 9-pin Series",
            /* Raw */
            @"raw\tRaw\tRaw Queue (no PPD)",
            /* Ricoh */
            @"drv:///sample.drv/ricohaficio.ppd\tRicoh\tRicoh Aficio Series",
            /* Zebra */
            @"drv:///sample.drv/cpcl.ppd\tZebra\tZebra CPCL Label Printer",
            @"drv:///sample.drv/epl1.ppd\tZebra\tZebra EPL1 Label Printer",
            @"drv:///sample.drv/epl2.ppd\tZebra\tZebra EPL2 Label Printer",
            @"drv:///sample.drv/zpl.ppd\tZebra\tZebra ZPL Label Printer",
        ]];
    });
    return sBuiltin;
}

/* ── The saved list: a JSON array of entries ─────────────────────── */

+ (NSString *)savedListPath
{
    return [NSHomeDirectory() stringByAppendingPathComponent:
               @".cache/printmanager/ppd-catalog.json"];
}

+ (NSArray<PMDriver *> *)readSavedList
{
    NSData *data = [NSData dataWithContentsOfFile:[self savedListPath]];
    id entries = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                      : nil;
    return [entries isKindOfClass:[NSArray class]] ? [self driversWithEntries:entries] : nil;
}

+ (void)saveEntries:(NSArray *)entries
{
    NSString *path = [self savedListPath];
    [[NSFileManager defaultManager]
              createDirectoryAtPath:[path stringByDeletingLastPathComponent]
        withIntermediateDirectories:YES attributes:nil error:NULL];
    [[NSJSONSerialization dataWithJSONObject:entries
                                     options:NSJSONWritingPrettyPrinted
                                       error:NULL] writeToFile:path atomically:YES];
}

/* ── The list ────────────────────────────────────────────────────── */

+ (void)refresh
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        NSArray *entries = [[PMCUPSClient sharedClient] getPPDListWithError:NULL];
        NSArray *drivers = [self driversWithEntries:entries];
        if (entries) [self saveEntries:entries];

        [PMCatalogLock() lock];
        if ([drivers count] > 0) {
            sDrivers = drivers;
            sDate    = [NSDate date];
        }
        sLoading = NO;      /* if it has failed, the next call tries again */
        [PMCatalogLock() unlock];
    });
}

+ (NSArray<PMDriver *> *)drivers
{
    [PMCatalogLock() lock];
    if (!sDrivers) {
        NSArray *saved = [self readSavedList];
        if ([saved count] > 0) {
            sDrivers = saved;
            sDate    = [[[NSFileManager defaultManager]
                attributesOfItemAtPath:[self savedListPath] error:NULL] fileModificationDate];
        }
    }
    NSArray *drivers = sDrivers;
    BOOL refresh = !sLoading
        && (!sDate || -[sDate timeIntervalSinceNow] >= PM_CATALOG_CACHE_TTL_SECONDS);
    if (refresh) sLoading = YES;
    [PMCatalogLock() unlock];

    if (refresh) [self refresh];
    return drivers ?: [self builtinDrivers];
}

/* ── Makes ───────────────────────────────────────────────────────── */

+ (NSArray<NSString *> *)makesOfDrivers:(NSArray<PMDriver *> *)drivers
{
    NSMutableSet *makes = [NSMutableSet set];
    for (PMDriver *driver in drivers) [makes addObject:[driver make]];
    return [[makes allObjects]
        sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

/* One of the two contains the other. */
static BOOL PMOverlap(NSString *a, NSString *b)
{
    return [a rangeOfString:b options:NSCaseInsensitiveSearch].location != NSNotFound
        || [b rangeOfString:a options:NSCaseInsensitiveSearch].location != NSNotFound;
}

+ (NSString *)makeOfDriverNamed:(NSString *)name
                           file:(NSString *)file
                            URI:(NSString *)uri
                      inDrivers:(NSArray<PMDriver *> *)drivers
{
    NSString *base = [PMDriver baseNameOfFile:file];
    if ([name length] == 0 && [base length] == 0) return nil;

    /* The same name or the same file. */
    for (PMDriver *driver in drivers)
        if (([name length] > 0
                && [[driver name] caseInsensitiveCompare:name] == NSOrderedSame)
            || ([base length] > 0
                && [[PMDriver baseNameOfFile:[driver key]] caseInsensitiveCompare:base]
                       == NSOrderedSame))
            return [driver make];

    /* A similar name, or else a similar file. */
    if ([name length] > 3)
        for (PMDriver *driver in drivers)
            if (PMOverlap([driver name], name)) return [driver make];
    if ([base length] > 3)
        for (PMDriver *driver in drivers)
            if (PMOverlap([PMDriver baseNameOfFile:[driver key]], base)) return [driver make];

    /* The first word of the name: "HP LaserJet 4050". */
    NSArray  *makes = [self makesOfDrivers:drivers];
    NSString *first = [[name componentsSeparatedByString:@" "] objectAtIndex:0];
    if ([makes containsObject:first]) return first;

    /* The address, as in "usb://HP/LaserJet". */
    NSArray *hints = @[ @[ @"hp", @"HP" ],             @[ @"hewlett", @"HP" ],
                        @[ @"epson", @"Epson" ],       @[ @"dymo", @"DYMO" ],
                        @[ @"zebra", @"Zebra" ],       @[ @"oki", @"Oki" ],
                        @[ @"ricoh", @"Ricoh" ],       @[ @"index", @"Index" ],
                        @[ @"intellitech", @"Intellitech" ],
                        @[ @"fujixerox", @"Fuji Xerox" ] ];
    for (NSArray *hint in hints)
        if ([uri rangeOfString:[hint objectAtIndex:0]
                       options:NSCaseInsensitiveSearch].location != NSNotFound
            && [makes containsObject:[hint objectAtIndex:1]])
            return [hint objectAtIndex:1];
    return nil;
}

@end
