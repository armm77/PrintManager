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
#import "../Managers/PMPrinterManager.h"
#import "../Managers/PMCUPSClient.h"
#import "../Models/PMPrinter.h"
#import "../Models/PMDevice.h"
#import "../Models/PMMemory.h"
#include <dispatch/dispatch.h>
#include <stdint.h>
#include <cups/cups.h>
#import "../Models/PMPaperSize.h"


/* ── PM_HARDCODED_MODELS ─────────────────────────────────────────────────
 * Static PPD catalog for the Create Printer window.
 *
 * Format per entry: "ppd-name\tppd-make\tppd-make-and-model"
 *   field[0] = ppd-name       (sent to lpadmin -m)
 *   field[1] = ppd-make       (used to populate Make popup)
 *   field[2] = ppd-make-and-model (displayed in Model popup)
 *
 * Source: IPP_OP_CUPS_GET_PPDS response logged from this system.
 * Update this list when new PPDs are installed system-wide.
 *
 * Replacing the 30-second IPP round-trip with an instantaneous local lookup.
 * ─────────────────────────────────────────────────────────────────────── */
/* ── PMBuiltinModelCatalog ────────────────────────────────────────────
 * The built-in fallback list — shown immediately on first launch or when
 * the disk cache is absent.  Also used when cupsd is unreachable.
 * To add a driver: add a tab-separated "key\tMake\tDisplay Name" entry. */
static NSArray *PMBuiltinModelCatalog(void)
{
    static NSArray *sCatalog = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        NSArray *catalog = @[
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
        ];
        sCatalog = catalog;
    });
    return sCatalog;
}

/* ── PMModelCatalog ───────────────────────────────────────────────────
 * Returns the model catalog for the Create/Modify driver popup.
 *
 * Caching strategy (eliminates the 30-second IPP_OP_CUPS_GET_PPDS wait
 * that existed before the hardcoded list was introduced):
 *
 *   1. Hot path  — disk cache valid (< 24 h old):
 *                  read JSON from ~/.cache/printmanager/ppd-catalog.json,
 *                  return immediately.
 *
 *   2. Warm path — cache absent or expired:
 *                  return built-in list immediately (no UI delay),
 *                  launch IPP_OP_CUPS_GET_PPDS in background,
 *                  write result to disk cache when complete.
 *                  Next call within the same process returns the fresh list.
 *
 *   3. Cold path — cupsd unreachable:
 *                  return built-in list (same as before this fix).
 *
 * JSON format: array of "key\tMake\tDisplayName" strings — identical to
 * the tab-separated format used by the rest of the codebase.
 * ──────────────────────────────────────────────────────────────────── */

#define PM_CATALOG_CACHE_TTL_SECONDS  (24.0 * 3600.0)  /* 24 hours */
#define PM_CATALOG_CACHE_FILENAME     @"ppd-catalog.json"

static NSString *PMCatalogCachePath(void)
{
    NSString *home  = NSHomeDirectory();
    NSString *cache = [home stringByAppendingPathComponent:@".cache/printmanager"];
    [[NSFileManager defaultManager] createDirectoryAtPath:cache
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return [cache stringByAppendingPathComponent:PM_CATALOG_CACHE_FILENAME];
}

static BOOL PMCatalogCacheIsValid(NSString *path)
{
    NSDictionary *attrs = [[NSFileManager defaultManager]
                           fileAttributesAtPath:path traverseLink:YES];
    if (!attrs) return NO;
    NSDate *modified = [attrs objectForKey:NSFileModificationDate];
    if (!modified) return NO;
    return (-[modified timeIntervalSinceNow] < PM_CATALOG_CACHE_TTL_SECONDS);
}

static NSArray *PMCatalogReadFromDisk(NSString *path)
{
    NSString *json = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    if (![json length]) return nil;

    /* Format: JSON array of strings */
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;

    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![obj isKindOfClass:[NSArray class]]) return nil;

    /* Validate entries */
    for (id entry in (NSArray *)obj) {
        if (![entry isKindOfClass:[NSString class]]) return nil;
    }
    return (NSArray *)obj;
}

static void PMCatalogWriteToDisk(NSArray *catalog, NSString *path)
{
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:catalog
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&err];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json) return;

    /* Atomic write: write to .tmp, remove old file if present, then rename.
     * NSFileManager moveItemAtPath:toPath: fails if destination exists. */
    NSString *tmp = [path stringByAppendingString:@".tmp"];
    NSFileManager *fm = [NSFileManager defaultManager];
    [json writeToFile:tmp atomically:NO encoding:NSUTF8StringEncoding error:nil];
    [fm removeItemAtPath:path error:nil];          /* ignore: may not exist */
    [fm moveItemAtPath:tmp toPath:path error:nil];
#if !__has_feature(objc_arc)
    [json release];
#endif
}

/* In-process cache — updated by the background refresh */
static NSArray       *sDiskCatalog     = nil;
static dispatch_once_t sDiskCatalogOnce;
static BOOL           sRefreshLaunched = NO;
static NSLock        *sCatalogLock     = nil;

static void PMCatalogLaunchBackgroundRefresh(NSString *cachePath)
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        /* IPP_OP_CUPS_GET_PPDS — may take 5–30 s on first call */
        NSArray *fresh = [[PMCUPSClient sharedClient] getPPDListWithError:nil];
        if ([fresh count] > 0) {
            PMCatalogWriteToDisk(fresh, cachePath);
            /* Update in-process cache under lock.
             * MRC: retain the new value before releasing the old one. */
            [sCatalogLock lock];
#if !__has_feature(objc_arc)
            [fresh retain];
            [sDiskCatalog release];
#endif
            sDiskCatalog = fresh;
            [sCatalogLock unlock];
#ifdef DEBUG
            NSLog(@"[PMModelCatalog] background refresh: %lu PPDs cached",
                  (unsigned long)[fresh count]);
#endif
        }
    });
}

static NSArray *PMModelCatalog(void)
{
    /* Initialize the lock once */
    dispatch_once(&sDiskCatalogOnce, ^{
        sCatalogLock = [[NSLock alloc] init];
    });

    NSString *cachePath = PMCatalogCachePath();

    /* Fast path: return in-process cache if already loaded this session */
    [sCatalogLock lock];
    NSArray *cached = sDiskCatalog;
    [sCatalogLock unlock];
    if (cached) return cached;

    /* Warm path: try disk cache */
    if (PMCatalogCacheIsValid(cachePath)) {
        NSArray *fromDisk = PMCatalogReadFromDisk(cachePath);
        if ([fromDisk count] > 0) {
            [sCatalogLock lock];
#if !__has_feature(objc_arc)
            [fromDisk retain];
            [sDiskCatalog release];
#endif
            sDiskCatalog = fromDisk;
            [sCatalogLock unlock];
#ifdef DEBUG
            NSLog(@"[PMModelCatalog] loaded %lu PPDs from disk cache",
                  (unsigned long)[fromDisk count]);
#endif
            return fromDisk;
        }
    }

    /* Cold path: cache absent, expired, or unreadable — return built-in
     * immediately and refresh in background (no UI delay). */
    [sCatalogLock lock];
    BOOL alreadyLaunched = sRefreshLaunched;
    if (!alreadyLaunched) sRefreshLaunched = YES;
    [sCatalogLock unlock];

    if (!alreadyLaunched)
        PMCatalogLaunchBackgroundRefresh(cachePath);

    return PMBuiltinModelCatalog();
}



/* Private method declarations */
@interface PMPrinterFormController ()
- (NSString *)selectedModifyPaperSizeFlag;
- (NSString *)buildDeviceURIWithHost:(NSString *)host
                                port:(NSString *)port
                               queue:(NSString *)queue
                       protocolIndex:(NSInteger)protocolIdx;
- (void)_loadPaperSizesForPrinter:(nullable NSString *)printerName;
- (void)_populatePaperSizePopup:(NSPopUpButton *)popup
                 currentKeyword:(NSString *)currentKeyword;
- (NSString *)_paperKeywordFromPopup:(NSPopUpButton *)popup;
- (void)selectModifyPaperSizeForPrinter:(NSString *)printerName
                             cachedInfo:(nullable NSDictionary *)cachedInfo;
- (void)_startModifyDriverLoadForPrinter:(NSString *)printerName
                              cachedInfo:(nullable NSDictionary *)cachedInfo;
- (void)_populateOptionsBoxWithPPDOptions:(NSArray *)ppdOptions;
- (NSDictionary *)_collectSelectedOptions;
- (NSDictionary *)_savedOptionValuesForPrinter:(NSString *)printer;
@end


@implementation PMPrinterFormController

@synthesize printerManager       = _printerManager;
@synthesize operationCoordinator = _operationCoordinator;
@synthesize printersController   = _printersController;

/* ── Shared printer-name charset ─────────────────────────────────────
 * Allocated once at file scope so both Create and Modify validators share
 * the same NSCharacterSet without redundant dispatch_once blocks.
 * Inverting the charset allocates a 139 KB bitmap — doing it twice is
 * wasteful and was causing malloc pressure on rapid keystroke validation. */
static NSCharacterSet *sPrinterNameForbidden(void)
{
    static NSCharacterSet *sSet = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        NSCharacterSet *allowed = [NSCharacterSet
            characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
             "0123456789._-@"];
        sSet = [allowed invertedSet];
    });
    return sSet;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _availableDevices            = [[NSMutableArray alloc] init];
        _availableModels             = [[NSMutableArray alloc] init];
        _allAvailableModels          = [[NSArray alloc] init];
        _modifyAllAvailableModels    = [[NSArray alloc] init];
        _paperSizes = [PMPaperSize builtinPaperSizes];
        _modifyOptionPopups = [[NSMutableDictionary alloc] init];
        _inCreateMode     = YES;
    }
    return self;
}

/* ═══════════════════════════════════════════════════════════════════
   Window loading
   ═══════════════════════════════════════════════════════════════════ */

- (BOOL)loadWindowNamed:(NSString *)name expectedTitleFragment:(NSString *)fragment
{
    /* Already loaded — outlet is connected and window exists. */
    NSWindow *existing = [name hasPrefix:@"Create"] ? createPrinterWindow : modifyWindow;
    if (existing) return YES;

    /* Snapshot existing windows before loading. */
    NSArray *before = [NSApp windows];

    /* Try loadNibNamed: first (searches app bundle automatically). */
    [NSBundle loadNibNamed:name owner:self];

    /* Try loadNibFile: as fallback with explicit .gorm extension. */
    NSWindow *afterLoad = [name hasPrefix:@"Create"] ? createPrinterWindow : modifyWindow;
    if (!afterLoad) {
        NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"gorm"];
        if (path) {
            NSDictionary *table = [NSDictionary dictionaryWithObject:self forKey:@"NSOwner"];
            [NSBundle loadNibFile:path externalNameTable:table withZone:NULL];
        }
    }

    /* If outlet is still nil, find the newly created window by title fragment.
       This covers the case where the GORM outlet is not yet reconnected. */
    NSWindow *result = [name hasPrefix:@"Create"] ? createPrinterWindow : modifyWindow;
    if (!result) {
        for (NSWindow *w in [NSApp windows]) {
            if ([before containsObject:w]) continue;
            if ([[w title] rangeOfString:fragment
                                  options:NSCaseInsensitiveSearch].location != NSNotFound) {
                /* Wire the outlet manually so the rest of the code can use it. */
                if ([name hasPrefix:@"Create"])
                    createPrinterWindow = w;
                else
                    modifyWindow = w;
                result = w;
                break;
            }
        }
    }

    if (!result) {
#ifdef DEBUG
        NSLog(@"[PMPrinterFormController] loaded '%@' but window outlet '%@' is still nil.",
              name,
              [name hasPrefix:@"Create"] ? @"createPrinterWindow" : @"modifyWindow");
#endif /* DEBUG */
    }
    return (result != nil);
}

/* ═══════════════════════════════════════════════════════════════════
   Shared string helpers
   ═══════════════════════════════════════════════════════════════════ */

- (NSString *)trimmedStringFromControl:(id)control
{
    if (!control || ![control respondsToSelector:@selector(stringValue)]) return @"";
    NSString *v = [control stringValue];
    return (v ? [v stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"");
}

- (BOOL)isCurrentModelPlaceholderEntry:(NSString *)entry
{
    return [entry hasPrefix:@"__CURRENT_DRIVER__ "]
        || [entry hasPrefix:@"__NO_DRIVER__ "];
}

- (NSString *)modelNameFromCUPSModelEntry:(NSString *)entry
{
    if (![entry length]) return @"";
    if ([self isCurrentModelPlaceholderEntry:entry]) return @"";
    if ([entry hasPrefix:@"__NO_DRIVER__ "]) return @"";

    /* Tab-separated format: "ppd-name\tppd-make\tppd-make-and-model"
     * field[0] is the ppd-name sent to lpadmin -m. */
    NSArray *fields = [entry componentsSeparatedByString:@"\t"];
    if ([fields count] >= 1) {
        NSString *ppdName = [[fields objectAtIndex:0]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return ([ppdName length] > 0) ? ppdName : @"";
    }

    /* Legacy fallback: space-separated "ppd-name ppd-make-and-model" */
    NSRange sp = [entry rangeOfString:@" "];
    if (sp.location == NSNotFound)
        return [entry stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [[entry substringToIndex:sp.location]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSString *)displayNameForCUPSModelEntry:(NSString *)entry
{
    if (![entry length]) return @"";
    if ([self isCurrentModelPlaceholderEntry:entry])
        return [[entry substringFromIndex:[@"__CURRENT_DRIVER__ " length]]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([entry hasPrefix:@"__NO_DRIVER__ "])
        return [[entry substringFromIndex:[@"__NO_DRIVER__ " length]]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    /* New tab-separated format: "ppd-name\tppd-make\tppd-make-and-model"
     * Display name is field[2] (ppd-make-and-model). */
    NSArray *fields = [entry componentsSeparatedByString:@"\t"];
    if ([fields count] >= 3) {
        NSString *model = [[fields objectAtIndex:2]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return ([model length] > 0) ? model : entry;
    }

    /* Legacy fallback: "ppd-name ppd-make-and-model" (space-separated) */
    NSRange sp = [entry rangeOfString:@" "];
    if (sp.location == NSNotFound || NSMaxRange(sp) >= [entry length]) return entry;
    NSString *d = [[entry substringFromIndex:NSMaxRange(sp)]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return ([d length] > 0 ? d : entry);
}

/* ═══════════════════════════════════════════════════════════════════
   Device URI helpers
   ═══════════════════════════════════════════════════════════════════ */

- (NSString *)communicationKindFromDeviceURI:(NSString *)uri
{
    NSString *l = [[uri stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if ([l hasPrefix:@"ipp://"] || [l hasPrefix:@"ipps://"]) return @"ipp";
    if ([l hasPrefix:@"lpd://"])  return @"lpd";
    if ([l hasPrefix:@"smb://"])  return @"smb";
    if ([l hasPrefix:@"usb://"])  return @"usb";
    return @"socket";
}

- (NSString *)communicationNameFromDeviceURI:(NSString *)uri
{
    NSString *kind = [self communicationKindFromDeviceURI:uri];
    if ([kind isEqualToString:@"ipp"]) return @"Internet Printing Protocol - IPP";
    if ([kind isEqualToString:@"lpd"]) return @"Line Printer Daemon - LPD";
    if ([kind isEqualToString:@"smb"]) return @"Windows Printer via SMB";
    if ([kind isEqualToString:@"usb"]) return @"USB Printer";
    return @"AppSocket/HP JetDirect";
}

- (NSString *)hostNameFromDeviceURI:(NSString *)uri
{
    uri = [uri stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange sr = [uri rangeOfString:@"://"];
    if (sr.location == NSNotFound) return @"";
    NSString *after = [uri substringFromIndex:NSMaxRange(sr)];
    if ([after hasPrefix:@"/"]) return @"";
    NSRange slash = [after rangeOfString:@"/"];
    NSString *auth = (slash.location == NSNotFound) ? after : [after substringToIndex:slash.location];
    NSRange at = [auth rangeOfString:@"@" options:NSBackwardsSearch];
    if (at.location != NSNotFound && NSMaxRange(at) < [auth length])
        auth = [auth substringFromIndex:NSMaxRange(at)];
    NSRange colon = [auth rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location != NSNotFound) auth = [auth substringToIndex:colon.location];
    return [auth stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSString *)portFromDeviceURI:(NSString *)uri
{
    uri = [uri stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange sr = [uri rangeOfString:@"://"];
    if (sr.location == NSNotFound) return @"";
    NSString *after = [uri substringFromIndex:NSMaxRange(sr)];
    NSRange slash = [after rangeOfString:@"/"];
    NSString *auth = (slash.location == NSNotFound) ? after : [after substringToIndex:slash.location];
    NSRange at = [auth rangeOfString:@"@" options:NSBackwardsSearch];
    if (at.location != NSNotFound && NSMaxRange(at) < [auth length])
        auth = [auth substringFromIndex:NSMaxRange(at)];
    NSRange colon = [auth rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location != NSNotFound && NSMaxRange(colon) < [auth length])
        return [auth substringFromIndex:NSMaxRange(colon)];
    /* No explicit port — return protocol default */
    if ([uri hasPrefix:@"socket://"])  return @"9100";
    if ([uri hasPrefix:@"lpd://"])     return @"515";
    if ([uri hasPrefix:@"ipps://"])    return @"631";
    if ([uri hasPrefix:@"https://"])   return @"443";
    if ([uri hasPrefix:@"ipp://"])     return @"631";
    return @"";
}

- (NSString *)queuePathFromDeviceURI:(NSString *)uri
{
    uri = [uri stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange sr = [uri rangeOfString:@"://"];
    if (sr.location == NSNotFound) return @"";
    NSString *after = [uri substringFromIndex:NSMaxRange(sr)];
    NSRange slash = [after rangeOfString:@"/"];
    if (slash.location == NSNotFound) return @"";
    return [after substringFromIndex:slash.location];
}

- (NSString *)selectedModifyPaperSizeFlag
{
    return [self _paperKeywordFromPopup:modifyPaperSizePopupButton];
}

/* ── Shared URI builder ───────────────────────────────────────────────
 * Protocol index follows the popup order used in both Create and Modify:
 *   0 = IPP   1 = IPPS   2 = HTTPS   3 = LPD   4 = Socket
 *
 * Both createWindowDeviceURI and deviceURIFromModifyWindowControls
 * delegate here after resolving their own outlets/fallbacks, eliminating
 * ~80 lines of duplicated switch logic.
 * ──────────────────────────────────────────────────────────────────── */
- (NSString *)buildDeviceURIWithHost:(NSString *)host
                                port:(NSString *)port
                               queue:(NSString *)queue
                       protocolIndex:(NSInteger)protocolIdx
{
    if (![host length]) return @"";

    switch (protocolIdx) {
        case 4: { /* Socket / HP JetDirect */
            NSString *p = ([port length] > 0) ? port : @"9100";
            return [NSString stringWithFormat:@"socket://%@:%@", host, p];
        }
        case 3: { /* LPD */
            NSString *q = queue ? queue : @"";
            if ([q hasPrefix:@"/"]) q = [q substringFromIndex:1];
            /* Strip IPP-style queues that slipped in from URI extraction */
            if ([q rangeOfString:@"ipp"].location  != NSNotFound ||
                [q rangeOfString:@"print"].location != NSNotFound)
                q = @"";
            if ([q length] > 0)
                return [NSString stringWithFormat:@"lpd://%@/%@", host, q];
            return [NSString stringWithFormat:@"lpd://%@/", host];
        }
        case 2: { /* HTTPS */
            NSString *path = ([queue length] > 0 ? queue : @"/ipp/print");
            if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
            NSString *p = ([port length] > 0 && ![port isEqualToString:@"443"])
                ? [NSString stringWithFormat:@":%@", port] : @"";
            return [NSString stringWithFormat:@"https://%@%@%@", host, p, path];
        }
        case 1: { /* IPPS */
            NSString *path = ([queue length] > 0 ? queue : @"/ipp/print");
            if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
            NSString *p = ([port length] > 0 && ![port isEqualToString:@"631"])
                ? [NSString stringWithFormat:@":%@", port] : @"";
            return [NSString stringWithFormat:@"ipps://%@%@%@", host, p, path];
        }
        default: { /* 0 = IPP */
            NSString *path = ([queue length] > 0 ? queue : @"/ipp/print");
            if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
            NSString *p = ([port length] > 0 && ![port isEqualToString:@"631"])
                ? [NSString stringWithFormat:@":%@", port] : @"";
            return [NSString stringWithFormat:@"ipp://%@%@%@", host, p, path];
        }
    }
}

- (NSString *)createWindowDeviceURI
{
    NSString *uri   = [self trimmedStringFromControl:createDeviceURITextField];
    NSString *host  = [self trimmedStringFromControl:createHostTextField];
    NSString *port  = [self trimmedStringFromControl:createPortTextField];
    NSString *queue = [self trimmedStringFromControl:createQueuePathTextField];

    if ([host length] == 0) return uri;

    /* Map Create popup title to shared protocol index (0=IPP 1=IPPS 2=HTTPS 3=LPD 4=Socket) */
    NSString *comm = @"";
    if ([createProtocolPopupButton respondsToSelector:@selector(titleOfSelectedItem)])
        comm = [[createProtocolPopupButton titleOfSelectedItem] lowercaseString];

    NSInteger protocolIdx = 0;
    if      ([comm rangeOfString:@"socket"].location != NSNotFound)  protocolIdx = 4;
    else if ([comm rangeOfString:@"lpd"].location    != NSNotFound)  protocolIdx = 3;
    else if ([comm rangeOfString:@"https"].location  != NSNotFound)  protocolIdx = 2;
    else if ([comm rangeOfString:@"ipps"].location   != NSNotFound ||
             [comm rangeOfString:@"secure"].location != NSNotFound)  protocolIdx = 1;

    return [self buildDeviceURIWithHost:host port:port queue:queue
                          protocolIndex:protocolIdx];
}

- (NSString *)deviceURIFromModifyWindowControls
{
    NSString *host  = [self trimmedStringFromControl:modifyHostNameTextField];
    NSString *port  = [self trimmedStringFromControl:modifyPortTextField];
    NSString *queue = [self trimmedStringFromControl:modifyQueuePathTextField];
    NSString *currentURI = [self trimmedStringFromControl:modifyURITextField];

    /* Fallback: extract fields from the current URI when outlets are unconnected */
    if ([host length]  == 0 && [currentURI length] > 0)
        host  = [self hostNameFromDeviceURI:currentURI];
    if ([port length]  == 0 && [currentURI length] > 0)
        port  = [self portFromDeviceURI:currentURI];
    if ([queue length] == 0) {
        if ([_modifyDefaultQueuePath length] > 0)
            queue = _modifyDefaultQueuePath;
        else if ([currentURI length] > 0)
            queue = [self queuePathFromDeviceURI:currentURI];
    }

    /* No host at all — return current URI unchanged */
    if ([host length] == 0) return currentURI;

    /* modifyCommunicationPopUpButton order: 0=IPP 1=IPPS 2=HTTPS 3=LPD 4=Socket */
    NSInteger protocolIdx = modifyCommunicationPopUpButton
        ? [modifyCommunicationPopUpButton indexOfSelectedItem] : 0;

    return [self buildDeviceURIWithHost:host port:port queue:queue
                          protocolIndex:protocolIdx];
}

- (NSDictionary *)currentPrinterInfoForName:(NSString *)printerName
{
    /* ── Short-lived cache (2 seconds) ───────────────────────────────
     * Modify opens multiple calls in rapid succession (Phase1, Phase2a,
     * selectModifyPaperSize). Cache the result for 2 s to avoid redundant
     * cupsGetDests2 + IPP round-trips for the same printer.
     * Cache is invalidated by invalidatePrinterInfoCache after any write. */
    if ([printerName isEqualToString:_cachedPrinterInfoName] &&
        _cachedPrinterInfo && _cachedPrinterInfoTime &&
        [[NSDate date] timeIntervalSinceDate:_cachedPrinterInfoTime] < 2.0) {
        return _cachedPrinterInfo;
    }

    /* ── Migrado a cupsGetDests2 — sin subprocesos ───────────────────
     *
     *        + lpadmin -p name -q (subprocess 2, fallback shared)
     *        + /etc/cups/printers.conf (lectura directa, fallback 2)
     *
     *        cero forks.  Devuelve description, location, device-uri
     *        y printer-is-shared en una sola llamada.
     *
     * ppdPath sigue derivándose del nombre de la impresora ya que
     * cupsGetDests2 no expone la ruta física del PPD.  El helper
     * la lee con root desde /etc/cups/ppd/ en Phase 2a.
     * ─────────────────────────────────────────────────────────────── */
    if (![printerName length]) return [NSDictionary dictionary];

    NSError *err = nil;
    NSArray *printers = [[PMCUPSClient sharedClient] getPrintersWithError:&err];
    if (!printers) {
        NSLog(@"[currentPrinterInfo] cupsGetDests2 failed: %@",
              [err localizedDescription]);
        return [NSDictionary dictionary];
    }

    NSMutableDictionary *info = [NSMutableDictionary dictionary];

    for (PMPrinter *p in printers) {
        if (![[p name] isEqualToString:printerName]) continue;

        if ([[p printerDescription] length])
            [info setObject:[p printerDescription] forKey:@"description"];
        if ([[p location] length])
            [info setObject:[p location]           forKey:@"location"];
        if ([[p deviceURI] length])
            [info setObject:[p deviceURI]          forKey:@"deviceURI"];

        /* Shared state — directly from cupsGetDests2 */
        [info setObject:[NSNumber numberWithBool:[p isShared]]      forKey:@"shared"];

        /* Default printer — directly from d->is_default in cupsGetDests2.
         * Eliminates the need to call defaultPrinterNameWithError: separately. */
        [info setObject:[NSNumber numberWithBool:[p isDefaultPrinter]] forKey:@"isDefault"];

        /* Paper size — set via lpadmin -o media=, authoritative from cupsd */
        /* Paper size via IPP_OP_GET_PRINTER_ATTRIBUTES (media-default).
         * Fallback to cupsGetDests2 value if IPP returns nothing. */
        NSString *ippPaperSize = [[PMCUPSClient sharedClient]
                                  getDefaultPaperSizeForPrinter:printerName error:nil];
        if ([ippPaperSize length])
            [info setObject:ippPaperSize forKey:@"paperSize"];
        else if ([[p paperSize] length])
            [info setObject:[p paperSize] forKey:@"paperSize"];

        /* ppdPath — derived from printer name; physical file read by helper */
        NSString *ppdPath = [NSString stringWithFormat:
            @"/etc/cups/ppd/%@.ppd", printerName];
        if ([[NSFileManager defaultManager] fileExistsAtPath:ppdPath])
            [info setObject:ppdPath forKey:@"ppdPath"];

        break;
    }

#ifdef DEBUG
    NSLog(@"[currentPrinterInfo] %@ → desc=%@ loc=%@ ppdPath=%@ shared=%@ paperSize=%@",
          printerName,
          [info objectForKey:@"description"],
          [info objectForKey:@"location"],
          [info objectForKey:@"ppdPath"],
          [info objectForKey:@"shared"],
          [info objectForKey:@"paperSize"] ?: @"(not set)");
#endif /* DEBUG */

    /* Update instance cache — invalidated after any write operation */
    _cachedPrinterInfoName = [printerName copy];
    _cachedPrinterInfo     = info;
    _cachedPrinterInfoTime = [NSDate date];
    return info;
}


- (void)invalidatePrinterInfoCache
{
    _cachedPrinterInfoName = nil;
    _cachedPrinterInfo     = nil;
    _cachedPrinterInfoTime = nil;
}

- (NSString *)currentDeviceURIForPrinterName:(NSString *)printerName
                                     fallbackURI:(NSString *)fallback
{
    if (![printerName length]) return ([fallback length] ? fallback : @"");

    NSError *err = nil;
    NSArray *printers = [[PMCUPSClient sharedClient] getPrintersWithError:&err];
    for (PMPrinter *p in printers) {
        if (![[p name] isEqualToString:printerName]) continue;
        NSString *uri = [p deviceURI];
        return ([uri length] > 0) ? uri : ([fallback length] ? fallback : @"");
    }
    return ([fallback length] ? fallback : @"");
}



/* ═══════════════════════════════════════════════════════════════════
   Create window
   ═══════════════════════════════════════════════════════════════════ */

- (void)handleShowCreatePrinterWindow:(NSNotification *)notification
{
    [self showCreatePrinterWindow];
}

- (void)showCreatePrinterWindow
{
    if (![self loadWindowNamed:@"CreatePrinter" expectedTitleFragment:@"Create"]) {
        [_operationCoordinator showMessage:
            NSLocalizedString(@"The new printer window could not be loaded. "
                              @"Check CreatePrinter.gorm File Owner and outlet connections.",
                              @"New printer window load error")
                                     title:NSLocalizedString(@"Create Printer",
                                                             @"Create printer title")];
        return;
    }
    [createPrinterWindow makeKeyAndOrderFront:nil];
    [self resetCreatePrinterForm];
}

/* ── Dynamic Paper Size popup (Apple/GNOME approach: PPD → IPP → builtin) ── */

- (void)_loadPaperSizesForPrinter:(NSString *)printerName
{
    NSArray *sizes = [[PMCUPSClient sharedClient]
                      getPaperSizesForPrinter:(printerName ?: @"") error:nil];
    if (![sizes count]) sizes = [PMPaperSize builtinPaperSizes];
    _paperSizes = sizes;
}

- (void)_populatePaperSizePopup:(NSPopUpButton *)popup
                 currentKeyword:(NSString *)currentKeyword
{
    if (![popup respondsToSelector:@selector(removeAllItems)]) return;
    [popup removeAllItems];
    NSInteger selectIdx = 0;
    for (NSUInteger i = 0; i < [_paperSizes count]; i++) {
        PMPaperSize *ps = [_paperSizes objectAtIndex:i];
        [popup addItemWithTitle:ps.displayName];
        [[popup itemAtIndex:(NSInteger)i] setRepresentedObject:ps.keyword];
        if ([ps.keyword caseInsensitiveCompare:currentKeyword] == NSOrderedSame)
            selectIdx = (NSInteger)i;
        else if (selectIdx == 0 && [currentKeyword length] > 0 &&
                 [[ps.keyword lowercaseString] rangeOfString:
                     [currentKeyword lowercaseString]].location != NSNotFound)
            selectIdx = (NSInteger)i;
    }
    if ([popup numberOfItems] > 0)
        [popup selectItemAtIndex:selectIdx];
    [popup setEnabled:YES];
}

- (NSString *)_paperKeywordFromPopup:(NSPopUpButton *)popup
{
    if (!popup || [popup numberOfItems] == 0) return @"Letter";
    id rep = [[popup selectedItem] representedObject];
    if ([rep isKindOfClass:[NSString class]] && [(NSString *)rep length] > 0)
        return (NSString *)rep;
    NSString *title = [[popup selectedItem] title];
    for (PMPaperSize *ps in _paperSizes) {
        if ([ps.displayName isEqualToString:title]) return ps.keyword;
    }
    return @"Letter";
}

- (void)resetCreatePrinterForm
{
    _inCreateMode = YES;
    [createPrinterWindow setTitle:
        NSLocalizedString(@"Create New Printer", @"Create printer window title")];

    if (createNameTextField) {
        [createNameTextField setEnabled:YES];
        [createNameTextField setStringValue:@""];
    }
    if (createDescriptionTextField) [createDescriptionTextField setStringValue:@""];
    if (createLocationTextField)    [createLocationTextField    setStringValue:@""];
    if (createHostTextField)        [createHostTextField        setStringValue:@""];
    if (createPortTextField)        [createPortTextField        setStringValue:@"631"];
    if (createQueuePathTextField) {
        [createQueuePathTextField setStringValue:@"ipp/print"];
        [createQueuePathTextField setEditable:YES];
        [createQueuePathTextField setEnabled:YES];
    }
    if (createDeviceURITextField)    [createDeviceURITextField    setStringValue:@""];
    if (createEnabledCheckBox)       [createEnabledCheckBox       setState:NSOnState];
    if (createAcceptingJobsCheckBox) [createAcceptingJobsCheckBox setState:NSOnState];
    if (createSharedCheckBox)        [createSharedCheckBox        setState:NSOffState];
    if (createDefaultCheckBox)       [createDefaultCheckBox       setState:NSOffState];

    [self setupCreatePrinterWindowControls];

    /* Apply port/queue defaults for IPP (index 0) */
    [self applyCreateProtocolDefaultsKeepingHost:YES];

    /* Model popup — loading placeholder, then load in background */
    if ([createModelPopupButton respondsToSelector:@selector(removeAllItems)]) {
        [createModelPopupButton removeAllItems];
        [createModelPopupButton addItemWithTitle:
            NSLocalizedString(@"Loading drivers...", @"Create model popup loading")];
        if ([createModelPopupButton respondsToSelector:@selector(setEnabled:)])
            [createModelPopupButton setEnabled:NO];
    }
    [self updateApplyButtonState];

    [self _startCreatePrinterDataLoad];
}

/* ── _startCreatePrinterDataLoad ─────────────────────────────────────
 *
 *   - Cargaba devices y models en serie en un hilo NSThread
 *   - models bloqueaba 3-15 s, la UI mostraba "Loading drivers..."
 *     sin ninguna actualización intermedia
 *   - Segundo botón "Refresh" relanzaba el hilo completo desde cero
 *
 *   - Devices: dispatch_async → loadDevicesWithCompletion: (async, completion en main)
 *   - Models:  loadModelsProgressively:completion:
 *       · Si caché válida → popup completo INSTANTÁNEAMENTE (fromCache=YES)
 *       · Si no hay caché → popup se rellena por lotes de 25 a medida
 *         que llegan desde cupsd (usuario ve drivers aparecer progresivamente)
 *       · Caché TTL 300 s → segunda apertura = instantánea siempre
 *   - _inCreateMode guard: si el usuario cerró la ventana antes de que
 *     llegue el resultado, se descarta silenciosamente
 * ─────────────────────────────────────────────────────────────── */

- (void)_startCreatePrinterDataLoad
{
    /* ── Option A: hardcoded catalog — zero IPC, instantaneous ──────────
     *
     * IPP_OP_CUPS_GET_PPDS takes 30+ seconds on this system because CUPS
     * scans the entire PPD tree to build the response.  Since the installed
     * PPD set is known and stable (41 models, 11 makes), we use a static
     * catalog defined in PMModelCatalog() above.
     *
     * If new PPDs are installed, update PMModelCatalog() and
     * recompile.  The CUPS cache path is still available via
     * [[PMCUPSClient sharedClient] loadModelsProgressively:nil completion:]
     * for future use.
     * ──────────────────────────────────────────────────────────────── */

    /* ── Devices (still async — URI list changes per network) ── */
    [[PMCUPSClient sharedClient] loadDevicesWithCompletion:
        ^(NSArray *devices, NSError *err) {
            if (!self->_inCreateMode) return;
            [self->_availableDevices removeAllObjects];
            if (devices) [self->_availableDevices addObjectsFromArray:devices];
            [self refreshCreatePrinterDeviceURI];
#ifdef DEBUG
            if (err) NSLog(@"[PMPrinterFormController] devices error: %@",
                           [err localizedDescription]);
#endif /* DEBUG */
        }];

    /* ── Models: populate from hardcoded catalog synchronously ── */
    [self updateCreatePrinterWindowWithDevices:nil
                                       models:PMModelCatalog()
                                        error:nil];
}

/* _backgroundLoadCreatePrinterData y _applyCreatePrinterData: eliminados.
 * Su lógica vive ahora en _startCreatePrinterDataLoad arriba. */

- (void)setupCreatePrinterWindowControls
{
    /* ── Protocol popup ────────────────────────────────────────────── */
    if ([createProtocolPopupButton respondsToSelector:@selector(removeAllItems)]) {
        [createProtocolPopupButton removeAllItems];
        [createProtocolPopupButton addItemWithTitle:@"Internet Printing Protocol - IPP"];
        [createProtocolPopupButton addItemWithTitle:@"Internet Printing Protocol - IPPS"];
        [createProtocolPopupButton addItemWithTitle:@"Internet Printing Protocol - HTTPS"];
        [createProtocolPopupButton addItemWithTitle:@"Line Printer Daemon - LPD"];
        [createProtocolPopupButton addItemWithTitle:@"HP JetDirect - Socket"];
        [createProtocolPopupButton selectItemAtIndex:0]; /* default: IPP */
    }


    if ([createModelPopupButton respondsToSelector:@selector(setEnabled:)])
        [createModelPopupButton setEnabled:YES];
}

- (void)applyCreateProtocolDefaultsKeepingHost:(BOOL)keepHost
{
    NSInteger protocolIdx = [createProtocolPopupButton indexOfSelectedItem];
    /* 0=IPP, 1=IPPS, 2=HTTPS, 3=LPD, 4=Socket */

    if (!keepHost && createHostTextField)
        [createHostTextField setStringValue:@""];

    if (protocolIdx == 0 || protocolIdx == 1 || protocolIdx == 2) {
        /* IPP / IPPS / HTTPS */
        if (createPortTextField)
            [createPortTextField setStringValue:@"631"];
        if (createQueuePathTextField) {
            [createQueuePathTextField setEnabled:YES];
            [createQueuePathTextField setEditable:YES];
            [createQueuePathTextField setStringValue:@"ipp/print"];
        }
    } else if (protocolIdx == 3) {
        /* LPD */
        if (createPortTextField)
            [createPortTextField setStringValue:@"515"];
        if (createQueuePathTextField) {
            [createQueuePathTextField setEnabled:YES];
            [createQueuePathTextField setEditable:YES];
            [createQueuePathTextField setStringValue:@"queue"];
        }
    } else if (protocolIdx == 4) {
        /* HP JetDirect - Socket */
        if (createPortTextField)
            [createPortTextField setStringValue:@"9100"];
        if (createQueuePathTextField) {
            [createQueuePathTextField setStringValue:@""];
            [createQueuePathTextField setEnabled:NO];
            [createQueuePathTextField setEditable:NO];
        }
    }
    [self refreshCreatePrinterDeviceURI];
}

- (void)refreshCurrentDeviceURI
{
    if (_inCreateMode) {
        NSString *uri = [self createWindowDeviceURI];
        if (createDeviceURITextField)
            [createDeviceURITextField setStringValue:(uri ? uri : @"")];
    } else {
        NSString *uri = [self deviceURIFromModifyWindowControls];
        if ([uri length] > 0 && modifyURITextField)
            [modifyURITextField setStringValue:uri];
    }
}

- (void)refreshCreatePrinterDeviceURI
{
    _inCreateMode = YES;
    [self refreshCurrentDeviceURI];
}

- (NSString *)createWindowModelName
{
    if (createModelPopupButton && [_availableModels count] > 0) {
        NSInteger idx = [createModelPopupButton indexOfSelectedItem];
        if (idx >= 0 && idx < (NSInteger)[_availableModels count])
            return [self modelNameFromCUPSModelEntry:
                [_availableModels objectAtIndex:(NSUInteger)idx]];
    }
    return @"";
}

/** Returns the full tab-separated catalog entry for the selected Create model.
 *  Format: "ppd-name\tppd-make\tppd-make-and-model"
 *  The helper uses field[2] to set printer-make-and-model in CUPS. */
- (NSString *)createWindowModelEntry
{
    if (createModelPopupButton && [_availableModels count] > 0) {
        NSInteger idx = [createModelPopupButton indexOfSelectedItem];
        if (idx >= 0 && idx < (NSInteger)[_availableModels count])
            return [_availableModels objectAtIndex:(NSUInteger)idx];
    }
    return @"";
}

/** Normalizes a device URI for duplicate comparison.
 *  CUPS on Linux treats device URIs as case-insensitive when matching
 *  existing printer queues.  We lowercase the full URI for comparison.
 *
 *  Reference: CUPS source scheduler/printers.c cupsdFindDest() uses
 *  strcasecmp() on printer names and URI matching is done after
 *  scheme/host normalization — effectively case-insensitive throughout. */
- (NSString *)normalizedURIForComparison:(NSString *)uri
{
    return [[uri stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
}

- (BOOL)validateCreatePrinterWindowInputWithErrorMessage:(NSString **)message
{
    NSString *name = [self trimmedStringFromControl:createNameTextField];
    NSString *uri  = [self createWindowDeviceURI];

    if ([name length] == 0) {
        if (message) *message = NSLocalizedString(@"Printer name is required.",
                                                  @"Printer name validation error");
        return NO;
    }
    if ([name rangeOfCharacterFromSet:sPrinterNameForbidden()].location != NSNotFound) {
        if (message) *message = NSLocalizedString(
            @"Printer name contains unsupported characters. "
            @"Use letters, numbers, dot, underscore, dash or @.",
            @"Printer name characters validation error");
        return NO;
    }
    /* CUPS IPP limit: printer-name must not exceed 127 bytes (RFC 8011 §5.4.4). */
    if ([name length] > 127) {
        if (message) *message = NSLocalizedString(
            @"Printer name exceeds 127 characters (CUPS limit).",
            @"Printer name length validation error");
        return NO;
    }
    if ([uri length] == 0) {
        if (message) *message = NSLocalizedString(@"Device URI is required.",
                                                  @"Device URI validation error");
        return NO;
    }

    /* ── Host validation ──────────────────────────────────────────────
     * Required for all protocols except raw/file queues.
     * Allowed chars: letters, digits, dot, hyphen, underscore, IPv6 brackets. */
    NSString *host = [self trimmedStringFromControl:createHostTextField];
    BOOL isRawQueue = ([uri isEqualToString:@"raw"] ||
                       [uri rangeOfString:@"file://"].location != NSNotFound);
    if (!isRawQueue && [host length] == 0) {
        if (message) *message = NSLocalizedString(
            @"Host address is required. Enter an IP address or hostname.",
            @"Host required validation error");
        return NO;
    }
    if ([host length] > 0) {
        static NSCharacterSet *sHostForbidden = nil;
        static dispatch_once_t sHostOnce;
        dispatch_once(&sHostOnce, ^{
            NSCharacterSet *allowed = [NSCharacterSet
                characterSetWithCharactersInString:
                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
                 "0123456789.-_[]:"];
            sHostForbidden = [allowed invertedSet];
        });
        if ([host rangeOfCharacterFromSet:sHostForbidden].location != NSNotFound) {
            if (message) *message = NSLocalizedString(
                @"Host address contains invalid characters. "
                 "Enter a valid IP address (e.g. 192.168.1.10) or hostname (e.g. printer.local).",
                @"Host invalid characters validation error");
            return NO;
        }
    }

    /* ── Duplicate detection ─────────────────────────────────────── */
    NSArray *existing = _printersController ? [_printersController printers] : nil;
    if (existing) {
        /* Normalize URI for comparison: lowercase scheme+host only.
         * RFC 3986: scheme and host are case-insensitive, path is case-sensitive.
         * CUPS treats ipp://HOST/ipp/print == ipp://host/ipp/print (same printer)
         * but ipp://host/IPP/print != ipp://host/ipp/print (different queue). */
        NSString *normalizedURI = [self normalizedURIForComparison:uri];

        for (PMPrinter *p in existing) {
            /* Rule 1 — duplicate name (case-sensitive: "hp" ≠ "HP") */
            if ([[p name] isEqualToString:name]) {
                if (message) *message = [NSString stringWithFormat:
                    NSLocalizedString(
                        @"A printer named \"%@\" already exists. "
                         "Choose a different name.",
                        @"Duplicate printer name error"), name];
                return NO;
            }
            /* Rule 2 — duplicate URI (scheme+host case-insensitive, path case-sensitive) */
            NSString *existingURI = [self normalizedURIForComparison:[p deviceURI]];
            if ([existingURI length] > 0 &&
                [existingURI isEqualToString:normalizedURI]) {
                if (message) *message = [NSString stringWithFormat:
                    NSLocalizedString(
                        @"The device \"%@\" is already configured as printer \"%@\". "
                         "Each device address must be unique.",
                        @"Duplicate device URI error"),
                    normalizedURI, [p name]];
                return NO;
            }
        }
    }

    if (message) *message = nil;
    return YES;
}

- (void)updateApplyButtonState
{
    NSButton *applyButton = _inCreateMode ? createApplyButton : modifyApplyButton;
    if (!applyButton) return;
    if (![_printerManager writeOperationsEnabled]) {
        [applyButton setEnabled:NO]; return;
    }
    NSString *msg = nil;
    BOOL valid = _inCreateMode
        ? [self validateCreatePrinterWindowInputWithErrorMessage:&msg]
        : [self validateModifyWindowInputWithErrorMessage:&msg];
    [applyButton setEnabled:valid];
}

- (void)updateCreateApplyButtonState
{
    _inCreateMode = YES;
    [self updateApplyButtonState];
}

- (void)updateModifyApplyButtonState
{
    _inCreateMode = NO;
    [self updateApplyButtonState];
}

- (void)updateCreatePrinterWindowFromSelection
{
    if (!_inCreateMode) return;
    /* Only refresh URI — do NOT call updateCreateApplyButtonState here to
     * avoid chained validate→invertedSet→malloc cascade when called from
     * _filterModelsForMake: completion which already calls updateCreateApplyButtonState
     * explicitly after this method returns. */
    [self refreshCreatePrinterDeviceURI];
}

/* ── Opción A+B — Make popup + Search field ──────────────────────────
 *
 * Flujo:
 *   1. Carga completa → _allAvailableModels tiene todos los PPDs del caché
 *   2. _populateMakePopup extrae marcas únicas → createMakePopupButton
 *   3. _filterModelsForMake:search: filtra por marca + texto libre
 *   4. createModelPopupButton solo muestra los modelos filtrados (~20-40 items)
 * ─────────────────────────────────────────────────────────────── */

/** Extrae la marca (ppd-make) de una entry — field[1] en formato tab-separado. */
- (NSString *)makeFromModelEntry:(NSString *)entry
{
    if (![entry length]) return @"Generic";

    /* Tab-separated format: "ppd-name\tppd-make\tppd-make-and-model" */
    NSArray *fields = [entry componentsSeparatedByString:@"\t"];
    if ([fields count] >= 2) {
        NSString *make = [[fields objectAtIndex:1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return ([make length] > 0) ? make : @"Generic";
    }

    /* Legacy fallback: derive make from first word of display name. */
    NSString *display = [self displayNameForCUPSModelEntry:entry];
    NSRange sp = [display rangeOfString:@" "];
    return (sp.location != NSNotFound)
        ? [display substringToIndex:sp.location]
        : display;
}

/** Llena createMakePopupButton con marcas únicas ordenadas, "All" primero. */
- (void)_populateMakePopup
{
    if (![createMakePopupButton respondsToSelector:@selector(removeAllItems)]) return;

    NSMutableSet *makesSet = [NSMutableSet set];
    for (NSString *entry in _allAvailableModels)
        [makesSet addObject:[self makeFromModelEntry:entry]];

    NSArray *makes = [[makesSet allObjects]
        sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];

#ifdef DEBUG
    NSLog(@"[PMPrinterFormController] _populateMakePopup: %lu models → %lu makes: %@",
          (unsigned long)[_allAvailableModels count],
          (unsigned long)[makes count],
          makes);
#endif /* DEBUG */

    [createMakePopupButton removeAllItems];
    [createMakePopupButton addItemWithTitle:
        NSLocalizedString(@"All", @"Make popup all makes item")];
    for (NSString *make in makes)
        [createMakePopupButton addItemWithTitle:make];

    NSInteger genericIdx = [createMakePopupButton indexOfItemWithTitle:@"Generic"];
    [createMakePopupButton selectItemAtIndex:(genericIdx >= 0 ? genericIdx : 0)];
}

/** Filtra _allAvailableModels por marca, llena createModelPopupButton.
 *  Search field removed — filtering by make only. */
- (void)_filterModelsForMake:(NSString *)make search:(NSString *)search
{
    (void)search; /* search field removed from GORM */
    if (!make || ![make isKindOfClass:[NSString class]]) make = @"";
    NSString *trimMake   = [make   stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *trimSearch = [search stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    BOOL allMakes  = ([trimMake length] == 0 ||
                      [trimMake isEqualToString:
                          NSLocalizedString(@"All", @"Make popup all makes item")]);
    BOOL hasSearch = ([trimSearch length] > 0);

    NSMutableArray *filtered = [NSMutableArray array];
    for (NSString *entry in _allAvailableModels) {
        if (!allMakes &&
            [[self makeFromModelEntry:entry] caseInsensitiveCompare:trimMake]
                != NSOrderedSame)
            continue;
        if (hasSearch &&
            [[self displayNameForCUPSModelEntry:entry]
                rangeOfString:trimSearch
                      options:NSCaseInsensitiveSearch].location == NSNotFound)
            continue;
        [filtered addObject:entry];
    }

    if (![createModelPopupButton respondsToSelector:@selector(removeAllItems)]) return;
    [createModelPopupButton removeAllItems];

    if ([filtered count] == 0) {
        [createModelPopupButton addItemWithTitle:
            NSLocalizedString(@"No models found", @"Model popup no results")];
        [createModelPopupButton setEnabled:NO];
    } else {
        NSInteger genericIdx = -1;
        for (NSUInteger i = 0; i < [filtered count]; i++) {
            NSString *display = [self displayNameForCUPSModelEntry:
                [filtered objectAtIndex:i]];
            [createModelPopupButton addItemWithTitle:display];
            if (genericIdx < 0 &&
                [display rangeOfString:@"PostScript"
                               options:NSCaseInsensitiveSearch].location != NSNotFound)
                genericIdx = (NSInteger)i;
        }
        [createModelPopupButton selectItemAtIndex:(genericIdx >= 0 ? genericIdx : 0)];
        [createModelPopupButton setEnabled:YES];
    }

    /* _availableModels refleja el subconjunto visible para que
     * createModelPopupChanged: mapee índice → entry correctamente. */
    [_availableModels removeAllObjects];
    [_availableModels addObjectsFromArray:filtered];
}

- (void)updateCreatePrinterWindowWithDevices:(NSArray *)devices
                                     models:(NSArray *)models
                                      error:(NSError *)error
{
    NSAssert([NSThread isMainThread], @"Must be called on main thread");

    [_availableDevices removeAllObjects];
    if (devices) [_availableDevices addObjectsFromArray:devices];

    /* Snapshot immutable copy — never mutated after this point.
     * _filterModelsForMake: iterates this array; keeping it immutable
     * prevents concurrent mutation crashes. */
    _allAvailableModels = models ? [NSArray arrayWithArray:models] : [NSArray array];

    [_availableModels removeAllObjects];
    if (models) [_availableModels addObjectsFromArray:models];

    if (error || [models count] == 0) {
        if ([createModelPopupButton respondsToSelector:@selector(removeAllItems)]) {
            [createModelPopupButton removeAllItems];
            [createModelPopupButton addItemWithTitle:
                NSLocalizedString(@"No drivers available", @"Model popup no drivers")];
            [createModelPopupButton setEnabled:NO];
        }
        [self refreshCreatePrinterDeviceURI];
        [self updateCreateApplyButtonState];
        return;
    }

    [self _populateMakePopup];

    NSString *selectedMake = (createMakePopupButton && [createMakePopupButton selectedItem])
        ? [[createMakePopupButton selectedItem] title] : @"";
    [self _filterModelsForMake:selectedMake search:@""];

    /* Single UI update at the end — not inside _filterModelsForMake. */
    [self refreshCreatePrinterDeviceURI];
    [self updateCreateApplyButtonState];
}

- (IBAction)makePopupChanged:(id)sender
{
    NSString *make = (createMakePopupButton && [createMakePopupButton selectedItem])
        ? [[createMakePopupButton selectedItem] title] : @"";
    [self _filterModelsForMake:make search:@""];
    [self refreshCreatePrinterDeviceURI];
    [self updateCreateApplyButtonState];

}

- (IBAction)protocolPopupChanged:(id)sender
{
    if (_inCreateMode) {
        /* Save current index BEFORE any rebuild */
        NSInteger idx = [createProtocolPopupButton indexOfSelectedItem];

        /* Update dependent fields (port, queue path) */
        [self applyCreateProtocolDefaultsKeepingHost:YES];

        /* Restore the selection by index — selectItemAtIndex: is reliable in GNUstep */
        if (idx >= 0 && idx < [createProtocolPopupButton numberOfItems])
            [createProtocolPopupButton selectItemAtIndex:idx];
    } else {
        [self updateModifyWindowURIFromConnectionFields];
    }
    [self refreshCurrentDeviceURI];
    [self updateApplyButtonState];
}

- (IBAction)connectionFieldChanged:(id)sender
{
    [self refreshCurrentDeviceURI];
    [self updateApplyButtonState];
}

- (IBAction)createModelPopupChanged:(id)sender
{
    NSInteger idx = [createModelPopupButton indexOfSelectedItem];
    _inCreateMode = YES;
    [self updateApplyButtonState];
    if (idx >= 0 && idx < [createModelPopupButton numberOfItems])
        [createModelPopupButton selectItemAtIndex:idx];

}

- (BOOL)applyCreatePrinterAndClose:(BOOL)close sender:(id)sender
{
    _inCreateMode = YES;
    NSString *name               = [self trimmedStringFromControl:createNameTextField];
    NSString *uri                = [self createWindowDeviceURI];
    NSString *location           = [self trimmedStringFromControl:createLocationTextField];
    NSString *printerDescription = [self trimmedStringFromControl:createDescriptionTextField];
    NSString *model              = [self createWindowModelEntry];
#ifdef DEBUG
    NSLog(@"[Create] Enabled     : %d outlet=%@",
          createEnabledCheckBox ? (int)[createEnabledCheckBox state] : -1,
          createEnabledCheckBox ? @"✓" : @"NIL");
    NSLog(@"[Create] Accepting   : %d outlet=%@",
          createAcceptingJobsCheckBox ? (int)[createAcceptingJobsCheckBox state] : -1,
          createAcceptingJobsCheckBox ? @"✓" : @"NIL");
    NSLog(@"[Create] Shared      : %d outlet=%@",
          createSharedCheckBox ? (int)[createSharedCheckBox state] : -1,
          createSharedCheckBox ? @"✓" : @"NIL");
    NSLog(@"[Create] Default     : %d outlet=%@",
          createDefaultCheckBox ? (int)[createDefaultCheckBox state] : -1,
          createDefaultCheckBox ? @"✓" : @"NIL");
    NSLog(@"[Create] ───────────────────────────────────");
#endif /* DEBUG */

    NSString *validMsg = nil;
    if (![self validateCreatePrinterWindowInputWithErrorMessage:&validMsg]) {
        [_operationCoordinator showMessage:validMsg
                                     title:NSLocalizedString(@"Invalid Printer Configuration",
                                                             @"Invalid printer configuration title")];
        return NO;  /* no updateCreateApplyButtonState — state unchanged */
    }

    NSString *op = NSLocalizedString(@"Create Printer", @"Privilege operation create printer");
    if (![_operationCoordinator confirmPrivilegeForOperation:op
                                                      target:name
                                                     command:@"lpadmin"]) return NO;

    /* Capture UI state before going async */
    BOOL bgEnabled2   = createEnabledCheckBox       ? ([createEnabledCheckBox       state] == NSOnState) : YES;
    BOOL bgAccepting2 = createAcceptingJobsCheckBox ? ([createAcceptingJobsCheckBox state] == NSOnState) : YES;
    BOOL bgShared2    = createSharedCheckBox        ? ([createSharedCheckBox        state] == NSOnState) : NO;
    BOOL bgDefault2   = createDefaultCheckBox       ? ([createDefaultCheckBox       state] == NSOnState) : NO;
    NSString *bgName2c    = [name copy];
    NSString *bgURI2c     = [uri  copy];
    NSString *bgModel2c   = [model copy];
    NSString *bgLoc2c     = [location copy];
    NSString *bgDesc2c    = [printerDescription copy];
    PMPrinterManager *m2c = _printerManager;
    PMPrintersController *pc2 = _printersController;
    PMPrinterFormController *__weak weakSelf2 = self;

    /* FIX: createPrinterWithName: moved to background — eliminates ~800ms UI block.
     * Window closes immediately; CUPS processes the request asynchronously. */
    [_operationCoordinator beginSpinner];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *e = nil;
        BOOL ok = [m2c createPrinterWithName:bgName2c deviceURI:bgURI2c
                                       model:bgModel2c location:bgLoc2c
                          printerDescription:bgDesc2c error:&e];

        /* CUPS sometimes returns an error even when the printer was created
         * (e.g. PPD warning treated as error). Re-query cupsd to verify. */
        if (!ok) {
            NSArray *fresh = [[PMCUPSClient sharedClient] getPrintersWithError:nil];
            BOOL alreadyExists = NO;
            for (PMPrinter *p in fresh)
                if ([[p name] isEqualToString:bgName2c]) { alreadyExists = YES; break; }
            if (!alreadyExists) {
                NSString *msg = e ? [e localizedDescription]
                    : NSLocalizedString(@"Unable to create the printer.",
                                        @"Create printer failure");
                dispatch_async(dispatch_get_main_queue(), ^{
                    PMPrinterFormController *ss = weakSelf2;
                    if (ss) {
                        [ss->_operationCoordinator
                            showMessage:msg
                                  title:NSLocalizedString(@"CUPS Operation",
                                                          @"CUPS operation title")];
                        [ss->_operationCoordinator endSpinner];
                    }
                });
                return;
            }
        }

        /* FIX: guard with _inCreateMode — skip if user has switched to Modify */
        PMPrinterFormController *s = weakSelf2;
        if (!s || !s->_inCreateMode) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [pc2 refreshPrinters:nil];
                PMPrinterFormController *ss = weakSelf2;
                if (ss) [ss->_operationCoordinator endSpinner];
            });
            return;
        }

        /* State operations — serial helper forks */
        if (bgEnabled2) [m2c resumePrinterWithName:bgName2c error:&e];
        else            [m2c pausePrinterWithName:bgName2c  error:&e];
        [m2c setPrinterWithName:bgName2c acceptingJobs:bgAccepting2 error:&e];
        [m2c setPrinterWithName:bgName2c shared:bgShared2 error:&e];
        if (bgDefault2)
            [m2c setDefaultPrinterWithName:bgName2c error:&e];

        /* Poll cupsd until the new printer appears in the dest list, then
         * refresh the UI.  Replaces the previous 1.5-second blind delay
         * (race condition): polls every 200 ms up to 3 s (15 attempts). */
        NSString *pollName = [bgName2c copy];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            const NSTimeInterval kPollInterval = 0.2;
            const int kMaxAttempts = 15;
            BOOL found = NO;
            for (int attempt = 0; attempt < kMaxAttempts; attempt++) {
                [NSThread sleepForTimeInterval:kPollInterval];
                NSArray *printers = [[PMCUPSClient sharedClient]
                                     getPrintersWithError:nil];
                for (PMPrinter *p in printers) {
                    if ([[p name] isEqualToString:pollName]) { found = YES; break; }
                }
                if (found) break;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                PMPrinterFormController *ss = weakSelf2;
                if (ss) [ss invalidatePrinterInfoCache];
                [pc2 refreshPrinters:nil];
                PMPrinterFormController *ss2 = weakSelf2;
                if (ss2) [ss2->_operationCoordinator endSpinner];
            });
        });
    });

    if (close) {
        NSWindow *w = createPrinterWindow;
        if (w) [w orderOut:sender];
    }
    /* refreshPrinters is now called inside the GCD block after all
     * state operations (including set-default) complete. */
    return YES;
}

- (IBAction)okCreatePrinter:(id)sender    { [self applyCreatePrinterAndClose:YES sender:sender]; }


- (IBAction)cancelCreatePrinter:(id)sender
{
    _inCreateMode = YES;
    NSWindow *w = createPrinterWindow;
    if (w) [w orderOut:sender];
}

/* ═══════════════════════════════════════════════════════════════════
   Modify window
   ═══════════════════════════════════════════════════════════════════ */

- (void)showModifyWindowForPrinter:(PMPrinter *)printer sender:(id)sender
{
    if (!printer) {
        [_operationCoordinator showMessage:
            NSLocalizedString(@"Select a printer before opening the modify window.",
                              @"No printer selected modify message")
                                     title:NSLocalizedString(@"Modify Printer",
                                                             @"Modify printer title")];
        return;
    }
    if (![self loadWindowNamed:@"ModifyPrinter" expectedTitleFragment:@"Modify"]) {
        [_operationCoordinator showMessage:
            NSLocalizedString(@"The modify window could not be loaded. "
                              @"Check ModifyPrinter.gorm File Owner and outlet connections.",
                              @"Modify window load error")
                                     title:NSLocalizedString(@"Modify Printer",
                                                             @"Modify printer title")];
        return;
    }
    _inCreateMode = NO;
    /* Invalidate the printerInfo cache AND reset the shared HTTP connection
     * before opening Modify.  Both are needed:
     *   - invalidatePrinterInfoCache  → forces a fresh cupsGetDests2 call
     *   - resetConnection             → forces a new socket to cupsd so
     *     cupsGetDests2 reads current scheduler state, not buffered data
     *     from a connection that was open during the previous save.
     * Without both, getDefaultPaperSizeForPrinter: may return the old
     * paper size (e.g. Letter instead of A4) despite lpoptions being correct. */
    [self invalidatePrinterInfoCache];
    [[PMCUPSClient sharedClient] resetConnection];
    [self updateModifyWindowForPrinter:printer];
    [modifyWindow makeKeyAndOrderFront:sender];
}

- (NSString *)modifyWindowPrinterName
{
    return [self trimmedStringFromControl:modifyNameTextField];
}

- (NSString *)modifyWindowModelName
{
    if (!modifyModelPopUpButton || [_availableModels count] == 0) return nil;
    NSInteger idx = [modifyModelPopUpButton indexOfSelectedItem];
    if (idx < 0 || idx >= (NSInteger)[_availableModels count]) return nil;

    NSString *entry = [_availableModels objectAtIndex:(NSUInteger)idx];

    /* Index 0 is always "Current driver: unchanged" — no model change */
    if (idx == 0 || [self isCurrentModelPlaceholderEntry:entry]) return nil;

    /* Sanity check: verify that the popup title matches the entry in _availableModels.
     * GNUstep NSPopUpButton can have a stale selectedIndex after selectItemAtIndex:
     * on the same RunLoop cycle.  If they don't match, scan _availableModels for
     * the entry that matches the currently displayed title. */
    NSString *popupTitle = [[modifyModelPopUpButton selectedItem] title];
    NSString *entryDisplay = [self displayNameForCUPSModelEntry:entry];
    if (![popupTitle isEqualToString:entryDisplay]) {
#ifdef DEBUG
        NSLog(@"[Modify] Popup/model sync mismatch: popup='%@' entry='%@' — rescanning",
              popupTitle, entryDisplay);
#endif /* DEBUG */
        for (NSUInteger i = 1; i < [_availableModels count]; i++) {
            NSString *e = [_availableModels objectAtIndex:i];
            if ([[self displayNameForCUPSModelEntry:e] isEqualToString:popupTitle]) {
                entry = e;
                idx   = (NSInteger)i;
                break;
            }
        }
        /* If still no match after rescan, entry is a placeholder */
        if ([[self displayNameForCUPSModelEntry:entry] isEqualToString:popupTitle] == NO)
            return nil;
    }

    NSString *modelName = [self modelNameFromCUPSModelEntry:entry];
    if (![modelName length]) return nil;

    /* Always return the model key — even if it matches the original.
     * The helper modify-printer --model is idempotent. */
    return modelName;
}

- (void)setupModifyPopups
{
    /* ── Protocol popup — same 5 options as Create ─────────────────── */
    if ([modifyCommunicationPopUpButton respondsToSelector:@selector(removeAllItems)]) {
        [modifyCommunicationPopUpButton removeAllItems];
        [modifyCommunicationPopUpButton addItemWithTitle:@"Internet Printing Protocol - IPP"];
        [modifyCommunicationPopUpButton addItemWithTitle:@"Internet Printing Protocol - IPPS"];
        [modifyCommunicationPopUpButton addItemWithTitle:@"Internet Printing Protocol - HTTPS"];
        [modifyCommunicationPopUpButton addItemWithTitle:@"Line Printer Daemon - LPD"];
        [modifyCommunicationPopUpButton addItemWithTitle:@"HP JetDirect - Socket"];
        [modifyCommunicationPopUpButton selectItemAtIndex:0];
    }

    /* ── Paper Size popup — 14 fixed options ───────────────────────── */
    if (modifyPaperSizePopupButton) {
        if (![_paperSizes count]) [self _loadPaperSizesForPrinter:nil];
        [self _populatePaperSizePopup:modifyPaperSizePopupButton
                       currentKeyword:@"Letter"];
    }
}


/** Variant that accepts pre-fetched printerInfo to avoid redundant cupsGetDests2 calls. */
- (void)selectModifyPaperSizeForPrinter:(NSString *)printerName
                             cachedInfo:(nullable NSDictionary *)cachedInfo
{
    /* Load paper sizes from the installed PPD — same source as Modify reads */
    [self _loadPaperSizesForPrinter:printerName];

    /* Use cached info if available — avoids a second cupsGetDests2 + IPP round-trip */
    NSDictionary *info = cachedInfo ?: [self currentPrinterInfoForName:printerName];
    NSString *kw = [info objectForKey:@"paperSize"] ?: @"";

    /* Fallback chain (in order of reliability):
     *   1. cupsGetDests2 / IPP value in printerInfo — authoritative (set by lpadmin)
     *   2. PMPrinter cached paperSize — from the last cupsGetDests2 in the printers list
     *   3. PPD DefaultPageSize — only if everything else fails; reflects the driver
     *      default, NOT the user-configured size.  A4/Letter mismatch comes from
     *      this level if CUPS hasn't propagated the media change yet. */
    if (![kw length]) {
        /* Try to get the PMPrinter object for this name */
        NSArray *allPrinters = [[PMCUPSClient sharedClient] getPrintersWithError:nil];
        for (PMPrinter *p in allPrinters) {
            if ([[p name] isEqualToString:printerName] && [[p paperSize] length]) {
                kw = [p paperSize];
                break;
            }
        }
    }
    if (![kw length])
        kw = [self currentPPDValueForPrinter:printerName key:@"DefaultPageSize"] ?: @"Letter";

    [self _populatePaperSizePopup:modifyPaperSizePopupButton currentKeyword:kw];
#ifdef DEBUG
    NSLog(@"[Modify] Paper Size pre-selected: '%@' (idx=%ld) from CUPS media='%@'",
          [[modifyPaperSizePopupButton selectedItem] title],
          (long)[modifyPaperSizePopupButton indexOfSelectedItem], kw);
#endif
}

- (void)selectCommunicationForDeviceURI:(NSString *)uri
{
    /* Order matches setupModifyPopups: 0=IPP, 1=IPPS, 2=HTTPS, 3=LPD, 4=Socket */
    if (![modifyCommunicationPopUpButton respondsToSelector:@selector(selectItemAtIndex:)]) return;
    NSString *lower = [uri lowercaseString];
    NSInteger idx = 0;
    if      ([lower hasPrefix:@"ipps://"])   idx = 1;
    else if ([lower hasPrefix:@"https://"])  idx = 2;
    else if ([lower hasPrefix:@"lpd://"])    idx = 3;
    else if ([lower hasPrefix:@"socket://"]) idx = 4;
    else                                     idx = 0; /* ipp:// default */
    if (idx < [modifyCommunicationPopUpButton numberOfItems])
        [modifyCommunicationPopUpButton selectItemAtIndex:idx];
    if ([modifyCommunicationPopUpButton respondsToSelector:@selector(synchronizeTitleAndSelectedItem)])
        [modifyCommunicationPopUpButton synchronizeTitleAndSelectedItem];
    if ([modifyCommunicationPopUpButton respondsToSelector:@selector(setNeedsDisplay:)])
        [modifyCommunicationPopUpButton setNeedsDisplay:YES];
}

- (BOOL)printerHasPPD:(NSString *)name
{
    if (![name length]) return NO;
    NSDictionary *info = [self currentPrinterInfoForName:name];
    NSString *ppdPath  = [info objectForKey:@"ppdPath"];
    if (![ppdPath length]) return NO;
    NSFileManager *fm  = [NSFileManager defaultManager];
    NSDictionary *attrs = [fm fileAttributesAtPath:ppdPath traverseLink:YES];
    return (attrs && [[attrs objectForKey:NSFileSize] longLongValue] > 0);
}

- (NSString *)ppdPathForPrinter:(NSString *)name
{
    NSDictionary *info = [self currentPrinterInfoForName:name];
    return ([info objectForKey:@"ppdPath"] ? [info objectForKey:@"ppdPath"] : @"");
}

- (NSString *)currentPPDValueForPrinter:(NSString *)name key:(NSString *)key
{
    if (![name length] || ![key length]) return @"";

    /* Get the real PPD path from lpstat Interface: line */
    NSString *ppdPath = [self ppdPathForPrinter:name];
    if (![ppdPath length]) {
#ifdef DEBUG
        NSLog(@"[PPD] %@ — no ppdPath from lpstat", name);
#endif /* DEBUG */
        return @"";
    }

    NSString *content = [NSString stringWithContentsOfFile:ppdPath];
    if (![content length]) {
#ifdef DEBUG
        NSLog(@"[PPD] %@ — file empty or unreadable: %@", name, ppdPath);
#endif /* DEBUG */
        return @"";
    }

    NSString *prefix = [NSString stringWithFormat:@"*%@:", key];
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:prefix]) continue;
        NSString *v = [[line substringFromIndex:[prefix length]]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([v hasPrefix:@"\""]) v = [v substringFromIndex:1];
        if ([v hasSuffix:@"\""]) v = [v substringToIndex:[v length]-1];
        v = [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
#ifdef DEBUG
        NSLog(@"[PPD] %@ key=%@ → %@ (path=%@)", name, key, v, ppdPath);
#endif /* DEBUG */
        return v;
    }
#ifdef DEBUG
    NSLog(@"[PPD] %@ key=%@ → NOT FOUND (path=%@)", name, key, ppdPath);
#endif /* DEBUG */
    return @"";
}

- (NSString *)currentDriverDisplayNameForPrinter:(NSString *)name
{
    NSString *v = [self currentPPDValueForPrinter:name key:@"NickName"];
    if ([v length]) return v;
    v = [self currentPPDValueForPrinter:name key:@"ModelName"];
    return ([v length] ? v : @"Generic PostScript Printer");
}

- (NSString *)currentDriverModelNameForPrinter:(NSString *)name
{
    NSString *v = [self currentPPDValueForPrinter:name key:@"PCFileName"];
    return ([v length] ? v : @"");
}

- (void)setCreateOnlyControlsEnabled:(BOOL)enabled
{
    if ([modifyTypesTableView respondsToSelector:@selector(setEnabled:)])
        [modifyTypesTableView setEnabled:enabled];
    if ([modifyAccessPopUpButton respondsToSelector:@selector(setEnabled:)])
        [modifyAccessPopUpButton setEnabled:enabled];
    if ([modifyModelPopUpButton respondsToSelector:@selector(setEnabled:)])
        [modifyModelPopUpButton setEnabled:enabled];
    if ([modifyCommunicationPopUpButton respondsToSelector:@selector(setEnabled:)])
        [modifyCommunicationPopUpButton setEnabled:YES];
    if ([modifySelectHostButton respondsToSelector:@selector(setEnabled:)])
        [modifySelectHostButton setEnabled:enabled];
}

- (BOOL)validateModifyWindowInputWithErrorMessage:(NSString **)message
{
    NSString *name = [self trimmedStringFromControl:modifyNameTextField];
    NSString *uri  = [self deviceURIFromModifyWindowControls];

    if ([name length] == 0) {
        if (message) *message = NSLocalizedString(@"Printer name is required.",
                                                  @"Printer name validation error");
        return NO;
    }
    if ([name rangeOfCharacterFromSet:sPrinterNameForbidden()].location != NSNotFound) {
        if (message) *message = NSLocalizedString(
            @"Printer name contains unsupported characters. "
            @"Use letters, numbers, dot, underscore, dash or @.",
            @"Printer name characters validation error");
        return NO;
    }
    /* CUPS IPP limit: printer-name must not exceed 127 bytes (RFC 8011 §5.4.4). */
    if ([name length] > 127) {
        if (message) *message = NSLocalizedString(
            @"Printer name exceeds 127 characters (CUPS limit).",
            @"Printer name length validation error");
        return NO;
    }
    if ([uri length] == 0) {
        if (message) *message = NSLocalizedString(@"Device URI is required.",
                                                  @"Device URI validation error");
        return NO;
    }
    if (message) *message = nil;
    return YES;
}

- (void)updateModifyWindowURIFromConnectionFields
{
    _inCreateMode = NO;
    [self refreshCurrentDeviceURI];
}

- (void)updateModifyWindowForPrinter:(PMPrinter *)printer
{
    _inCreateMode = NO;

    /* Always reset cached shared state — cupsGetDests2 via currentPrinterInfoForName:
     * already returns the authoritative value.  The cached state was needed when
     * the source was printers.conf (read-only for non-root), but is no longer
     * necessary now that we read shared status directly from cupsd. */

    NSString *incomingName = ([printer name] ? [printer name] : @"");
    NSString *name        = incomingName;
    NSString *displayName = ([printer displayName]        ? [printer displayName]        : name);
    NSString *state       = ([printer stateMessage]       ? [printer stateMessage]       : [printer state]);
    /* Query description, location, shared, device-uri and default state
     * via cupsGetDests2 (PMCUPSClient) — single IPC call, zero subprocesses.
     * Falls back to PMPrinter cached values if cupsd is unreachable. */
    NSDictionary *printerInfo = [self currentPrinterInfoForName:name];

    /* Use device URI from printerInfo (cupsGetDests2) — avoids a second
     * getPrintersWithError: call that currentDeviceURIForPrinterName: would make. */
    NSString *uri = [printerInfo objectForKey:@"deviceURI"];
    if (![uri length])
        uri = ([printer deviceURI] ? [printer deviceURI] : @"");

    NSString *location    = [printerInfo objectForKey:@"location"];
    NSString *description = [printerInfo objectForKey:@"description"];
    /* Fall back to PMPrinter cached values if cupsd returned nothing */
    if (![location    length]) location    = ([printer location]           ? [printer location]           : @"");
    if (![description length]) description = ([printer printerDescription] ? [printer printerDescription] : @"");
    /* isDefault read from cupsGetDests2 — already in printerInfo. */
    BOOL isDefault = [[printerInfo objectForKey:@"isDefault"] boolValue];

    NSString *defText     = isDefault
        ? NSLocalizedString(@"Yes", @"Yes") : NSLocalizedString(@"No", @"No");
    NSString *accText     = [printer isAcceptingJobs]
        ? NSLocalizedString(@"Yes", @"Yes") : NSLocalizedString(@"No", @"No");
    NSString *pausedText  = [printer isPaused]
        ? NSLocalizedString(@"Yes", @"Yes") : NSLocalizedString(@"No", @"No");

    /* ── Phase 1: fill all fields immediately — no I/O, no blocking ── */
    [modifyWindow setTitle:[NSString stringWithFormat:
        NSLocalizedString(@"Modify Printer - %@", @"Modify window title"), name]];
    [modifyNameTextField setStringValue:name];
    if ([modifyNameTextField respondsToSelector:@selector(setEnabled:)])
        [modifyNameTextField setEnabled:NO];
    [self setCreateOnlyControlsEnabled:NO];

    /* Setup fixed popups (Protocol + Paper Size) */
    [self setupModifyPopups];

    /* Select paper size using already-fetched printerInfo — no extra IPP call */
    [self selectModifyPaperSizeForPrinter:name cachedInfo:printerInfo];

    NSString *host = [self hostNameFromDeviceURI:uri];
#ifdef DEBUG
    NSLog(@"[Modify Phase1] name=%@ uri=%@ host=%@ port=%@ desc=%@ loc=%@",
          name, uri, host, [self portFromDeviceURI:uri], description, location);
#endif /* DEBUG */
    if (modifyHostNameTextField)    [modifyHostNameTextField     setStringValue:host];
    if (modifyPortTextField)        [modifyPortTextField         setStringValue:[self portFromDeviceURI:uri]];
    if (modifyQueuePathTextField) {
        NSString *qPath = [self queuePathFromDeviceURI:uri];
        /* Strip leading slash for display — the URI builder adds it back */
        if ([qPath hasPrefix:@"/"]) qPath = [qPath substringFromIndex:1];
        [modifyQueuePathTextField setStringValue:qPath];
    }
    if (modifyIPAddressTextField)   [modifyIPAddressTextField    setStringValue:([host length] > 0 ? host :
        NSLocalizedString(@"Unknown", @"Unknown IP address"))];
    if (modifyURITextField)         [modifyURITextField          setStringValue:uri];

    [self selectCommunicationForDeviceURI:uri];

    [modifyStatusTextField      setStringValue:(state       ? state       : @"")];
    [modifyDefaultTextField     setStringValue:defText];
    [modifyLocationTextField    setStringValue:location];
    [modifyDescriptionTextField setStringValue:description];
    [modifyAcceptingTextField   setStringValue:accText];
    [modifyPausedTextField      setStringValue:pausedText];

    if (modifyEnabledButton)       [modifyEnabledButton       setState:([printer isPaused]        ? NSOffState : NSOnState)];
    if (modifyAcceptingJobsButton) [modifyAcceptingJobsButton setState:([printer isAcceptingJobs] ? NSOnState  : NSOffState)];
    /* Shared: prefer cached printers.conf value over lpstat (which has browsing delay) */
    BOOL isShared = [[printerInfo objectForKey:@"shared"] boolValue];
    if (modifySharedButton)        [modifySharedButton        setState:(isShared ? NSOnState : NSOffState)];
    if (modifyDefaultCheckBox)     [modifyDefaultCheckBox     setState:(isDefault ? NSOnState : NSOffState)];
    /* Remember the original default state so applyModifyChangesAndClose:
     * can detect "was default → user unchecked" and assign a new default. */
    _modifyWindowWasDefault = isDefault;

#ifdef DEBUG
    NSLog(@"[Modify Phase1 state] paused=%d accepting=%d shared=%d(src=%@) default=%d(src=%@)",
          [printer isPaused], [printer isAcceptingJobs],
          isShared,
          @"cupsGetDests2",
          isDefault,
          @"cupsGetDests2");
#endif /* DEBUG */

    if ([modifyTestButton  respondsToSelector:@selector(setEnabled:)]) [modifyTestButton  setEnabled:YES];
    if ([modifyQueueButton respondsToSelector:@selector(setEnabled:)]) [modifyQueueButton setEnabled:YES];
    if ([modifyOKButton    respondsToSelector:@selector(setEnabled:)]) [modifyOKButton    setEnabled:YES];

    /* Placeholder in model popup while drivers load in background */
    if ([modifyModelPopUpButton respondsToSelector:@selector(removeAllItems)]) {
        [modifyModelPopUpButton removeAllItems];
        [modifyModelPopUpButton addItemWithTitle:
            NSLocalizedString(@"Loading drivers...", @"Modify model popup loading")];
        if ([modifyModelPopUpButton respondsToSelector:@selector(setEnabled:)])
            [modifyModelPopUpButton setEnabled:NO];
    }

    /* Raw info — uses data already in memory, no I/O */
    NSMutableString *raw = [NSMutableString string];
    [raw appendString:NSLocalizedString(@"Modify Printer mode\n", @"Modify mode title")];
    [raw appendString:@"------------------------------------------------------------\n"];
    [raw appendFormat:@"Name: %@\n",           name];
    [raw appendFormat:@"Display Name: %@\n",   displayName];
    [raw appendFormat:@"State: %@\n",          ([printer state] ? [printer state] : @"")];
    [raw appendFormat:@"State Message: %@\n",  (state ? state : @"")];
    [raw appendFormat:@"Default: %@\n",        defText];
    [raw appendFormat:@"Paused: %@\n",         pausedText];
    [raw appendFormat:@"Accepting Jobs: %@\n", accText];
    [raw appendFormat:@"Device URI: %@\n",     uri];
    [raw appendFormat:@"Host: %@\n",           host];
    [raw appendFormat:@"Communication: %@\n",  [self communicationNameFromDeviceURI:uri]];
    [raw appendFormat:@"Location: %@\n",       location];
    [raw appendFormat:@"Description: %@\n",    description];
    if (modifyRawInfoTextView) [modifyRawInfoTextView setString:raw];

    [self updateModifyApplyButtonState];

    /* ── Phase 2: load PPD + driver models in background ──────────── */
    /* Spinner: show while Phase2 (PPD read + driver catalog) loads in background */
    [_operationCoordinator beginSpinner];
    /* Pass printerInfo to Phase2 — eliminates 4th cupsGetDests2 call */
    [self _startModifyDriverLoadForPrinter:name cachedInfo:printerInfo];
}

/* ── _startModifyDriverLoadForPrinter: ───────────────────────────────
 *
 *   Phase 2a: readPPD (helper, rápido)  → performSelectorOnMainThread
 *   Phase 2b: availableDriverModelsWithError (lpinfo -m, 3-15 s)
 *             → performSelectorOnMainThread
 *
 *   Phase 2a: dispatch_async → readPPD → dispatch_async(main) — igual que antes
 *   Phase 2b: loadModelsProgressively:completion: — caché + progresivo
 *             Si caché válida: completion inmediata con fromCache=YES
 *             Si no: modelos llegan en lotes mientras cupsd responde
 * ─────────────────────────────────────────────────────────────── */


- (void)_startModifyDriverLoadForPrinter:(NSString *)printerName
                              cachedInfo:(nullable NSDictionary *)cachedPrinterInfo
{
    dispatch_async(
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{

        /* Phase 2a — use cached printerInfo from Phase1 if available.
         * Avoids a redundant cupsGetDests2 + IPP round-trip in background. */
        NSDictionary *printerInfo = cachedPrinterInfo
            ?: [self currentPrinterInfoForName:printerName];
        NSString *ppdPath    = [printerInfo objectForKey:@"ppdPath"];
        NSString *description = [printerInfo objectForKey:@"description"];
        NSString *location    = [printerInfo objectForKey:@"location"];

        NSString *currDisplay    = @"Generic PostScript Printer";
        NSString *currModel      = @"";
        NSString *paperSize      = @"";
        BOOL      hasPPD         = ([ppdPath length] > 0);
        if (hasPPD) {
            NSDictionary *ppdData = [self->_printerManager
                                     readPPDForPrinterName:printerName];
            NSString *nickName    = [ppdData objectForKey:@"NickName"];
            NSString *modelName   = [ppdData objectForKey:@"ModelName"];
            NSString *pcFileName  = [ppdData objectForKey:@"PCFileName"];
            NSString *defPageSize = [ppdData objectForKey:@"DefaultPageSize"];
            /* Shared key no longer read — cupsGetDests2 in Phase1 is authoritative. */

            if ([nickName  length]) currDisplay = nickName;
            else if ([modelName length]) currDisplay = modelName;
            if ([pcFileName length]) currModel  = pcFileName;
            if ([defPageSize length]) paperSize  = defPageSize;

            if (![currModel length]) {
                NSString *fn = [[ppdPath lastPathComponent]
                                stringByDeletingPathExtension];
                if ([fn length] && ![[fn lowercaseString]
                        isEqualToString:[printerName lowercaseString]])
                    currModel = fn;
            }
        } else {
            /* No PPD — read printer-make-and-model via IPP GET_PRINTER_ATTRIBUTES.
             * CUPS stores the model string even for raw/IPP-native queues.
             * This allows Make/Model popup to pre-select the correct entry. */
            NSString *printerURI = [NSString stringWithFormat:
                @"ipp://localhost/printers/%@", printerName];
            ipp_t *req = ippNewRequest(IPP_OP_GET_PRINTER_ATTRIBUTES);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_URI,
                         "printer-uri", NULL, [printerURI UTF8String]);
            ippAddString(req, IPP_TAG_OPERATION, IPP_TAG_NAME,
                         "requesting-user-name", NULL, cupsUser());
            static const char * const attrs[] = {
                "printer-make-and-model", "printer-info"
            };
            ippAddStrings(req, IPP_TAG_OPERATION, IPP_TAG_KEYWORD,
                          "requested-attributes", 2, NULL, attrs);

            http_t *http = [[PMCUPSClient sharedClient] newConnection];
            if (http) {
                ipp_t *resp = cupsDoRequest(http, req, "/");
                if (resp) {
                    ipp_attribute_t *attr = ippFindAttribute(resp,
                        "printer-make-and-model", IPP_TAG_TEXT);
                    if (!attr) attr = ippFindAttribute(resp,
                        "printer-make-and-model", IPP_TAG_ZERO);
                    if (attr) {
                        const char *val = ippGetString(attr, 0, NULL);
                        if (val && strlen(val) > 0)
                            currDisplay = [NSString stringWithUTF8String:val];
                    }
                    ippDelete(resp);
                } else {
                    ippDelete(req);
                }
                httpClose(http);
            } else {
                ippDelete(req);
            }
        }

#ifdef DEBUG
        NSLog(@"[Modify Phase2a] printer=%@ hasPPD=%d display=%@ model=%@ paper=%@",
              printerName, hasPPD, currDisplay, currModel, paperSize);
#endif /* DEBUG */

        /* Deliver Phase 2a result to main thread immediately. */
        NSDictionary *fastResult = [NSDictionary dictionaryWithObjectsAndKeys:
            printerName,                                          @"printerName",
            (currDisplay  ? currDisplay   : @""),                @"currDisplay",
            (currModel    ? currModel     : @""),                @"currModel",
            (paperSize    ? paperSize     : @""),                @"paperSize",
            (description  ? description  : @""),                @"description",
            (location     ? location     : @""),                @"location",
            [NSArray array],                                      @"models",
            [NSNumber numberWithBool:hasPPD],                     @"hasPPD",
            nil];

        dispatch_async(dispatch_get_main_queue(), ^{
            [self _applyDriverLoadResult:fastResult];
        });

        /* Phase 2b — models via PMCUPSClient (cached or progressive).
         * We capture the Phase 2a values for the completion closure. */
        NSString *capturedDisplay     = currDisplay;
        NSString *capturedModel       = currModel;
        NSString *capturedPaperSize   = paperSize;
        BOOL      capturedHasPPD      = hasPPD;

        /* Phase 2b — models from hardcoded catalog (instantaneous, no IPC).
         * Replaces loadModelsProgressively: which caused 30-second waits.
         * The catalog is the same static list used in the Create window. */
        NSArray *catalog = PMModelCatalog();

        if ([catalog count] > 0) {
            NSDictionary *modelsResult = [NSDictionary dictionaryWithObjectsAndKeys:
                printerName,                                       @"printerName",
                (capturedDisplay ? capturedDisplay : @""),         @"currDisplay",
                (capturedModel   ? capturedModel   : @""),         @"currModel",
                (capturedPaperSize ? capturedPaperSize : @""),     @"paperSize",
                @"",                                               @"description",
                @"",                                               @"location",
                catalog,                                           @"models",
                [NSNumber numberWithBool:capturedHasPPD],          @"hasPPD",
                nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self _applyDriverLoadResult:modelsResult];
            });
        }

        /* Phase 3 (isolated): driver options are read LAST, after Make/Model
         * have already been dispatched above.  A slow or failing options read
         * therefore can never delay or break the driver popups. */
        NSArray *ppdOptions = hasPPD
            ? [self->_printerManager readPPDOptionsForPrinterName:printerName]
            : [NSArray array];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![[self modifyWindowPrinterName] isEqualToString:printerName]) return;
            [self _populateOptionsBoxWithPPDOptions:ppdOptions];
        });
    });
}

- (void)_applyDriverLoadResult:(NSDictionary *)result
{
    NSString *printerName = [result objectForKey:@"printerName"];
    NSString *currDisplay = [result objectForKey:@"currDisplay"];
    NSString *currModel   = [result objectForKey:@"currModel"];
    NSString *paperSize   = [result objectForKey:@"paperSize"];
    NSString *description = [result objectForKey:@"description"];
    NSString *location    = [result objectForKey:@"location"];
    NSArray  *models      = [result objectForKey:@"models"];
    BOOL      hasPPD      = [[result objectForKey:@"hasPPD"] boolValue];
    (void)hasPPD; /* used in debug log only — showPaperSize logic removed */

    if (![[self modifyWindowPrinterName] isEqualToString:printerName]) return;

    /* Always show Paper Size popup — paper size is valid regardless of PPD.
     * It is read from CUPS IPP (media-default) in Phase1. */
    if (modifyPaperSizePopupButton) {
        if ([modifyPaperSizePopupButton respondsToSelector:@selector(setHidden:)])
            [modifyPaperSizePopupButton setHidden:NO];
        if ([modifyPaperSizePopupButton respondsToSelector:@selector(setEnabled:)])
            [modifyPaperSizePopupButton setEnabled:YES];
    }

    /* Update description and location with values from cupsGetDests2 */
#ifdef DEBUG
    NSLog(@"[Modify DataLoad] desc=%@ loc=%@ paper=%@ models=%lu",
          description, location, paperSize, (unsigned long)[models count]);
#endif /* DEBUG */
    if ([description length] > 0 && modifyDescriptionTextField)
        [modifyDescriptionTextField setStringValue:description];
    if ([location length] > 0 && modifyLocationTextField)
        [modifyLocationTextField setStringValue:location];

    /* Shared state is set in Phase1 from cupsGetDests2 — do NOT override
     * it here with sharedFromConf which came from printers.conf (stale). */

    /* If no models provided this is the fast pass — skip model popup rebuild */
    if ([models count] == 0) {
        /* Paper size is set by Phase1 (selectModifyPaperSizeForPrinter: via IPP)
         * — do NOT override with PPD DefaultPageSize here. */
        [self updateModifyApplyButtonState];
        return;
    }

    _modifyWindowOriginalModelName        = [currModel   copy];
    _modifyWindowOriginalModelDisplayName = [currDisplay copy];

    /* Use the hardcoded catalog directly — same list as Create window.
     * No need to filter against allowedModels: the catalog IS the allowed list.
     * Prepend the "Current driver" placeholder so the user knows what is
     * currently installed, then add all catalog entries. */
    [_availableModels removeAllObjects];
    NSString *driverTitle = ([currDisplay length] > 0)
        ? [NSString stringWithFormat:@"Current driver: %@", currDisplay]
        : @"Current driver: unchanged";
    [_availableModels addObject:
        [NSString stringWithFormat:@"__CURRENT_DRIVER__ %@", driverTitle]];
    [_availableModels addObjectsFromArray:models];

    /* Store immutable catalog snapshot for Make filtering.
     * _modifyAllAvailableModels is the source of truth — never filtered. */
    _modifyAllAvailableModels = [NSArray arrayWithArray:_availableModels];

    /* Populate Make popup and pre-select the brand of the current driver */
    [self _populateModifyMakePopup];
    [self _selectModifyMakeForCurrentModel];

    /* Filter model popup to the pre-selected make */
    NSString *selectedMake = (modifyMakePopupButton && [modifyMakePopupButton selectedItem])
        ? [[modifyMakePopupButton selectedItem] title] : @"";
    [self _filterModifyModelsForMake:selectedMake];

    /* Paper size is set in Phase1 from IPP_OP_GET_PRINTER_ATTRIBUTES
     * (selectModifyPaperSizeForPrinter:) — do NOT override it here with
     * the PPD DefaultPageSize which is the factory default, not the user value. */

    if (modifyRawInfoTextView) {
        NSMutableString *appended = [NSMutableString stringWithString:
            [modifyRawInfoTextView string]];
        [appended appendFormat:@"Current driver: %@\n", currDisplay];
        [appended appendFormat:@"Current CUPS model: %@\n", currModel];
        [modifyRawInfoTextView setString:appended];
    }
    [self updateModifyApplyButtonState];
}

/* Effective per-printer option values from lpoptions (these override the PPD
 * *Default).  The daemon writes choices to /etc/cups/lpoptions, so reopening
 * Modify must preselect the lpoptions value, not the factory PPD default.
 * Reads the system file (the daemon's target) then the user file, user wins. */
- (NSDictionary *)_savedOptionValuesForPrinter:(NSString *)printer
{
    NSMutableDictionary *vals = [NSMutableDictionary dictionary];
    if (![printer length]) return vals;

    NSString *home = NSHomeDirectory();
    NSArray *paths = [NSArray arrayWithObjects:
        @"/etc/cups/lpoptions",
        [home stringByAppendingPathComponent:@".cups/lpoptions"], nil];

    for (NSString *path in paths) {
        NSString *content = [NSString stringWithContentsOfFile:path
                                                      encoding:NSUTF8StringEncoding
                                                         error:NULL];
        if (![content length]) continue;
        for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
            NSArray *raw = [[line stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceCharacterSet]]
                componentsSeparatedByCharactersInSet:
                [NSCharacterSet whitespaceCharacterSet]];
            NSMutableArray *tok = [NSMutableArray array];
            for (NSString *t in raw) if ([t length]) [tok addObject:t];
            if ([tok count] < 2) continue;

            NSString *kind = [tok objectAtIndex:0];
            if (![kind isEqualToString:@"Dest"] && ![kind isEqualToString:@"Default"])
                continue;
            NSString *name = [tok objectAtIndex:1];
            NSRange slash = [name rangeOfString:@"/"];   /* strip "/instance" */
            if (slash.location != NSNotFound) name = [name substringToIndex:slash.location];
            if (![name isEqualToString:printer]) continue;

            for (NSUInteger i = 2; i < [tok count]; i++) {
                NSString *kv = [tok objectAtIndex:i];
                NSRange eq = [kv rangeOfString:@"="];
                if (eq.location == NSNotFound || eq.location == 0) continue;
                NSString *k = [kv substringToIndex:eq.location];
                NSString *v = [kv substringFromIndex:(eq.location + 1)];
                if ([k length] && [v length]) [vals setObject:v forKey:k];
            }
        }
    }
    return vals;
}

/* ── Driver options popups (Phase 3) ──────────────────────────────
 * Populates the named NSPopUpButtons inside the "Options Drivers" box from
 * the printer's PPD options.  The popups live in Gorm (like Make, Model and
 * Paper Size); this code only fills them.  To expose another option: add a
 * popup in Gorm, declare its outlet, and add one line to the keyword→popup
 * table below.
 *
 * Each popup item carries its PPD choice keyword as representedObject; the
 * PPD option keyword is the key in _modifyOptionPopups, read on save by
 * _collectSelectedOptions.  An option the printer does not expose leaves its
 * popup disabled showing "Not available".  PageSize is intentionally never
 * mapped here — that is the dedicated Paper Size popup. */
- (void)_populateOptionsBoxWithPPDOptions:(NSArray *)ppdOptions
{
    [_modifyOptionPopups removeAllObjects];
    if (![ppdOptions isKindOfClass:[NSArray class]])
        ppdOptions = [NSArray array];

    /* Values the user actually saved (lpoptions) override the PPD factory
     * defaults — preselect these so reopening Modify shows the saved choice. */
    NSDictionary *saved = [self _savedOptionValuesForPrinter:
                           [self modifyWindowPrinterName]];

    /* keyword → Gorm popup outlet.  Add a row to expose another option. */
    NSMutableDictionary *slots = [NSMutableDictionary dictionary];
    if (modifyResolutionPopup) [slots setObject:modifyResolutionPopup forKey:@"Resolution"];
    if (modifyDuplexPopup)     [slots setObject:modifyDuplexPopup     forKey:@"Duplex"];
    if (modifyInputSlotPopup)  [slots setObject:modifyInputSlotPopup  forKey:@"InputSlot"];

    /* Index PPD options by keyword for O(1) lookup. */
    NSMutableDictionary *byKw = [NSMutableDictionary dictionary];
    for (NSDictionary *opt in ppdOptions) {
        if (![opt isKindOfClass:[NSDictionary class]]) continue;
        NSString *kw = [opt objectForKey:@"keyword"];
        if ([kw length]) [byKw setObject:opt forKey:kw];
    }

    for (NSString *kw in slots) {
        NSPopUpButton *pop = [slots objectForKey:kw];
        if (![pop respondsToSelector:@selector(removeAllItems)]) continue;
        [pop removeAllItems];

        NSDictionary *opt     = [byKw objectForKey:kw];
        NSArray      *choices = [opt objectForKey:@"choices"];
        if (![opt isKindOfClass:[NSDictionary class]] ||
            ![choices isKindOfClass:[NSArray class]] || [choices count] == 0) {
            /* Printer does not expose this option — show it disabled. */
            [pop addItemWithTitle:NSLocalizedString(@"Not available",
                                                    @"Driver option not available")];
            [pop setEnabled:NO];
            continue;
        }

        NSString *def    = [opt objectForKey:@"default"];
        NSString *cur    = [saved objectForKey:kw];   /* lpoptions override */
        NSString *want   = [cur length] ? cur : def;
        NSInteger selIdx = 0;
        for (NSUInteger c = 0; c < [choices count]; c++) {
            NSDictionary *choice = [choices objectAtIndex:c];
            NSString *ck = [choice objectForKey:@"keyword"];
            NSString *cl = [choice objectForKey:@"label"];
            if (![ck length]) continue;
            if (![cl length]) cl = ck;
            [pop addItemWithTitle:cl];
            [[pop itemAtIndex:([pop numberOfItems] - 1)] setRepresentedObject:ck];
            if ([want length] && [ck isEqualToString:want])
                selIdx = [pop numberOfItems] - 1;
        }
        if ([pop numberOfItems] > 0) [pop selectItemAtIndex:selIdx];
        [pop setEnabled:YES];

        /* Remember keyword ↔ popup so _collectSelectedOptions can read it. */
        [_modifyOptionPopups setObject:pop forKey:kw];
    }
}

- (NSDictionary *)_collectSelectedOptions
{
    NSMutableDictionary *opts = [NSMutableDictionary dictionary];
    for (NSString *kw in _modifyOptionPopups) {
        NSPopUpButton *pop = [_modifyOptionPopups objectForKey:kw];
        if (![pop isKindOfClass:[NSPopUpButton class]] || ![pop isEnabled]) continue;
        id rep = [[pop selectedItem] representedObject];
        if ([rep isKindOfClass:[NSString class]] && [(NSString *)rep length] > 0)
            [opts setObject:rep forKey:kw];
    }
    return opts;
}

- (BOOL)applyModifyChangesAndClose:(BOOL)close sender:(id)sender
{
    _inCreateMode = NO;
    NSString *name               = [self modifyWindowPrinterName];
    NSString *uri                = [self deviceURIFromModifyWindowControls];
    NSString *location           = [self trimmedStringFromControl:modifyLocationTextField];
    NSString *printerDescription = [self trimmedStringFromControl:modifyDescriptionTextField];
    NSString *model              = [self modifyWindowModelName];

    /* ── Diagnostic log — Modify ───────────────────────────────────── */
    NSString *protocolTitle = (modifyCommunicationPopUpButton &&
                               [modifyCommunicationPopUpButton numberOfItems] > 0)
        ? [modifyCommunicationPopUpButton itemTitleAtIndex:
            [modifyCommunicationPopUpButton indexOfSelectedItem]]
        : @"(nil)";
    NSString *paperTitle = (modifyPaperSizePopupButton &&
                            [modifyPaperSizePopupButton numberOfItems] > 0)
        ? [modifyPaperSizePopupButton itemTitleAtIndex:
            [modifyPaperSizePopupButton indexOfSelectedItem]]
        : @"(nil)";
    NSString *modelTitle = (modifyModelPopUpButton &&
                            [modifyModelPopUpButton numberOfItems] > 0)
        ? [modifyModelPopUpButton itemTitleAtIndex:
            [modifyModelPopUpButton indexOfSelectedItem]]
        : @"(nil)";
    NSString *mediaFlag = [modifyPaperSizePopupButton isEnabled]
        ? [self selectedModifyPaperSizeFlag] : @"(disabled)";

#ifdef DEBUG
    NSLog(@"[Modify %@] ────────────────────────────────",
          close ? @"OK" : @"Apply");
    NSLog(@"[Modify] Name        : '%@' outlet=%@",
          name, modifyNameTextField ? @"✓" : @"NIL");
    NSLog(@"[Modify] Description : '%@' outlet=%@",
          printerDescription, modifyDescriptionTextField ? @"✓" : @"NIL");
    NSLog(@"[Modify] Location    : '%@' outlet=%@",
          location, modifyLocationTextField ? @"✓" : @"NIL");
    NSLog(@"[Modify] Protocol    : [%ld] '%@' outlet=%@",
          (long)(modifyCommunicationPopUpButton ?
            [modifyCommunicationPopUpButton indexOfSelectedItem] : -1),
          protocolTitle, modifyCommunicationPopUpButton ? @"✓" : @"NIL");
    NSLog(@"[Modify] Host        : '%@' outlet=%@",
          [self trimmedStringFromControl:modifyHostNameTextField],
          modifyHostNameTextField ? @"✓" : @"NIL");
    NSLog(@"[Modify] Port        : '%@' outlet=%@",
          [self trimmedStringFromControl:modifyPortTextField],
          modifyPortTextField ? @"✓" : @"NIL");
    NSLog(@"[Modify] Queue       : '%@' outlet=%@",
          [self trimmedStringFromControl:modifyQueuePathTextField],
          modifyQueuePathTextField ? @"✓" : @"NIL");
    NSLog(@"[Modify] Device URI  : '%@'", uri);
    NSLog(@"[Modify] Paper Size  : [%ld] '%@' → media=%@ enabled=%d outlet=%@",
          (long)(modifyPaperSizePopupButton ?
            [modifyPaperSizePopupButton indexOfSelectedItem] : -1),
          paperTitle, mediaFlag,
          (int)(modifyPaperSizePopupButton ? [modifyPaperSizePopupButton isEnabled] : 0),
          modifyPaperSizePopupButton ? @"✓" : @"NIL");
    NSLog(@"[Modify] Model       : [%ld] '%@' → key=%@ outlet=%@",
          (long)(modifyModelPopUpButton ?
            [modifyModelPopUpButton indexOfSelectedItem] : -1),
          modelTitle, model,
          modifyModelPopUpButton ? @"✓" : @"NIL");
    NSLog(@"[Modify] Enabled     : %d outlet=%@",
          modifyEnabledButton ? (int)[modifyEnabledButton state] : -1,
          modifyEnabledButton ? @"✓" : @"NIL");
    NSLog(@"[Modify] Accepting   : %d outlet=%@",
          modifyAcceptingJobsButton ? (int)[modifyAcceptingJobsButton state] : -1,
          modifyAcceptingJobsButton ? @"✓" : @"NIL");
    NSLog(@"[Modify] Shared      : %d outlet=%@",
          modifySharedButton ? (int)[modifySharedButton state] : -1,
          modifySharedButton ? @"✓" : @"NIL");
    NSLog(@"[Modify] Default     : %d outlet=%@",
          modifyDefaultCheckBox ? (int)[modifyDefaultCheckBox state] : -1,
          modifyDefaultCheckBox ? @"✓" : @"NIL");
    NSLog(@"[Modify] ───────────────────────────────────");
#endif /* DEBUG */

    NSString *validMsg = nil;
    if (![self validateModifyWindowInputWithErrorMessage:&validMsg]) {
        [_operationCoordinator showMessage:validMsg
                                     title:NSLocalizedString(@"Invalid Printer Configuration",
                                                             @"Invalid printer configuration title")];
        [self updateModifyApplyButtonState]; return NO;
    }

    NSString *op = NSLocalizedString(@"Modify Printer", @"Privilege operation modify printer");
    if (![_operationCoordinator confirmPrivilegeForOperation:op
                                                      target:name
                                                     command:@"lpadmin"]) return NO;

    /* Capture UI state before going async */
    BOOL bgEnabled   = modifyEnabledButton      ? ([modifyEnabledButton      state] == NSOnState) : YES;
    BOOL bgAccepting = modifyAcceptingJobsButton ? ([modifyAcceptingJobsButton state] == NSOnState) : YES;
    BOOL bgShared    = modifySharedButton        ? ([modifySharedButton        state] == NSOnState) : NO;
    BOOL bgDefault   = modifyDefaultCheckBox     ? ([modifyDefaultCheckBox     state] == NSOnState) : NO;
    /* Capture whether this printer WAS the system default when Modify opened.
     * If the user unchecked Default (bgDefault==NO, bgWasDefault==YES) we need
     * to assign the default to another printer — CUPS has no "unset default"
     * operation, so we pick the first other printer in the list. */
    BOOL bgWasDefault = _modifyWindowWasDefault;
    BOOL bgPaperEnabled = modifyPaperSizePopupButton && [modifyPaperSizePopupButton isEnabled];
    NSString *bgMedia = bgPaperEnabled ? [self selectedModifyPaperSizeFlag] : @"";
    NSString *bgURI   = [uri   copy];
    NSString *bgModel = [model copy];
    NSString *bgLoc   = [location copy];
    NSString *bgDesc  = [printerDescription copy];
    NSDictionary *bgOptions = [self _collectSelectedOptions];

    /* Run ALL helper operations in background — eliminates ~800ms UI block.
     * modify-printer is now async too: the window closes immediately while
     * CUPS processes the request in the background. */
    _modifyBgSeq++;
    NSInteger mySeq = _modifyBgSeq;
    NSString *bgNamem    = [name copy];
    PMPrinterManager *mm = _printerManager;
    PMPrintersController *pcm = _printersController;
    PMPrinterFormController *__weak weakSelf = self;
    [_operationCoordinator beginSpinner];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        PMPrinterFormController *s = weakSelf;
        if (!s || s->_modifyBgSeq != mySeq) return;

        /* Step 1: modify-printer (was sync, now async — saves ~800ms UI block) */
        NSError *e = nil;
        BOOL ok = [mm modifyPrinterWithName:bgNamem deviceURI:bgURI
                                      model:bgModel location:bgLoc
                         printerDescription:bgDesc error:&e];
        if (!ok) {
            NSString *msg = e ? [e localizedDescription]
                : NSLocalizedString(@"The CUPS operation failed.", @"Generic CUPS operation failure");
            dispatch_async(dispatch_get_main_queue(), ^{
                PMPrinterFormController *ss = weakSelf;
                if (ss) [ss->_operationCoordinator
                    showMessage:msg
                          title:NSLocalizedString(@"CUPS Operation", @"CUPS operation title")];
                [ss->_operationCoordinator endSpinner];
            });
            return;
        }

        if (s->_modifyBgSeq != mySeq) return;

        /* Steps 2-6: state operations.  Errors are collected and reported
         * to the user at the end — previously they were silently ignored. */
        NSMutableArray *stepErrors = [NSMutableArray array];

        NSError *eStep = nil;
        if (bgEnabled) { if (![mm resumePrinterWithName:bgNamem error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]]; }
        else           { if (![mm pausePrinterWithName:bgNamem  error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]]; }
        eStep = nil;
        if (s->_modifyBgSeq != mySeq) return;

        if (![mm setPrinterWithName:bgNamem acceptingJobs:bgAccepting error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
        eStep = nil;
        if (s->_modifyBgSeq != mySeq) return;

        if (![mm setPrinterWithName:bgNamem shared:bgShared error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
        eStep = nil;

        if ([bgMedia length] > 0 && s->_modifyBgSeq == mySeq) {
            if (![mm setPrinterWithName:bgNamem paperSize:bgMedia error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
            eStep = nil;
        }

        if ([bgOptions count] > 0 && s->_modifyBgSeq == mySeq) {
            if (![mm setPrinterWithName:bgNamem options:bgOptions error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
            eStep = nil;
        }

        if (s->_modifyBgSeq == mySeq) {
            if (bgDefault) {
                /* User checked Default → set this printer as default. */
                if (![mm setDefaultPrinterWithName:bgNamem error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
            } else if (bgWasDefault) {
                /* User unchecked Default on the printer that WAS default.
                 * CUPS has no "unset-default" operation.  Assign the default
                 * to the first other available printer instead. */
                NSArray *allPrinters = [[PMCUPSClient sharedClient] getPrintersWithError:nil];
                NSString *newDefault = nil;
                for (PMPrinter *p in allPrinters) {
                    if (![[p name] isEqualToString:bgNamem]) {
                        newDefault = [p name];
                        break;
                    }
                }
                if (newDefault) {
                    [mm setDefaultPrinterWithName:newDefault error:nil];
                }
                /* If no other printer exists, leave CUPS without a default —
                 * this is a valid CUPS state (no default printer configured). */
            }
        }

        /* Report any step errors to the user (non-fatal: the main modify succeeded). */
        if ([stepErrors count] > 0 && s->_modifyBgSeq == mySeq) {
            NSString *errMsg = [NSString stringWithFormat:
                NSLocalizedString(@"Printer was modified, but some settings could not be applied:\n%@",
                                  @"Partial modify error"),
                [stepErrors componentsJoinedByString:@"\n"]];
            dispatch_async(dispatch_get_main_queue(), ^{
                PMPrinterFormController *ss = weakSelf;
                if (ss) [ss->_operationCoordinator
                    showMessage:errMsg
                          title:NSLocalizedString(@"CUPS Operation", @"CUPS operation title")];
            });
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            PMPrinterFormController *ss = weakSelf;
            if (!ss) return;
            [ss invalidatePrinterInfoCache];
            [pcm refreshPrinters:nil];
            [ss->_operationCoordinator endSpinner];
        });
    });
    if (close) [modifyWindow orderOut:sender];
    return YES;
}

- (IBAction)modifyProtocolPopupChanged:(id)sender
{
    _inCreateMode = NO;

    NSString *title = @"";
    if ([sender respondsToSelector:@selector(selectedItem)] &&
        [sender selectedItem] != nil)
        title = [[[[sender selectedItem] title] lowercaseString] copy];

    if ([title rangeOfString:@"socket"].location != NSNotFound ||
        [title rangeOfString:@"jetdirect"].location != NSNotFound ||
        [title rangeOfString:@"appsocket"].location != NSNotFound) {
        if (modifyPortTextField)      [modifyPortTextField setStringValue:@"9100"];
        if (modifyQueuePathTextField) { [modifyQueuePathTextField setStringValue:@""]; [modifyQueuePathTextField setEnabled:NO]; }
    _modifyDefaultQueuePath = [@"" copy];
    } else if ([title rangeOfString:@"lpd"].location != NSNotFound ||
               [title rangeOfString:@"line printer"].location != NSNotFound) {
        if (modifyPortTextField)      [modifyPortTextField setStringValue:@"515"];
        if (modifyQueuePathTextField) { [modifyQueuePathTextField setStringValue:@"queue"]; [modifyQueuePathTextField setEnabled:YES]; }
        _modifyDefaultQueuePath = @"queue";
    } else {
        if (modifyPortTextField)      [modifyPortTextField setStringValue:@"631"];
        if (modifyQueuePathTextField) { [modifyQueuePathTextField setStringValue:@"ipp/print"]; [modifyQueuePathTextField setEnabled:YES]; }
        _modifyDefaultQueuePath = @"ipp/print";
    }

    [self protocolPopupChanged:sender];
}

- (IBAction)modifyConnectionFieldChanged:(id)sender
{
    _inCreateMode = NO;
    [self connectionFieldChanged:sender];
}

- (IBAction)modifyPaperSizePopupChanged:(id)sender
{
    /* Paper Size is informational only — no action needed */
}

/* Driver-option popups (Phase 3).  Like Paper Size, these are informational:
 * the selection is read on save by _collectSelectedOptions.  The actions exist
 * so each popup is wired in Gorm exactly like Make / Model / Paper Size. */
- (IBAction)modifyResolutionPopupChanged:(id)sender { (void)sender; }
- (IBAction)modifyDuplexPopupChanged:(id)sender     { (void)sender; }
- (IBAction)modifyInputSlotPopupChanged:(id)sender  { (void)sender; }


- (IBAction)modifyModelPopupChanged:(id)sender
{
    NSInteger idx = [modifyModelPopUpButton indexOfSelectedItem];
    _inCreateMode = NO;
    [self updateModifyApplyButtonState];
    if (idx >= 0 && idx < [modifyModelPopUpButton numberOfItems])
        [modifyModelPopUpButton selectItemAtIndex:idx];

    /* Reload Paper Size from the newly selected driver's PPD.
     * Index 0 = "Current driver" placeholder → keep current paper sizes. */
    if (idx > 0 && idx < (NSInteger)[_availableModels count]) {
        NSString *entry    = [_availableModels objectAtIndex:(NSUInteger)idx];
        NSString *modelKey = [self modelNameFromCUPSModelEntry:entry];
        NSString *currentKw = [self _paperKeywordFromPopup:modifyPaperSizePopupButton]
                              ?: @"Letter";
        if ([modelKey length]) {
            NSArray *sizes = [[PMCUPSClient sharedClient]
                              getPaperSizesForDriverKey:modelKey];
            if ([sizes count]) {
                _paperSizes = sizes;
                [self _populatePaperSizePopup:modifyPaperSizePopupButton
                               currentKeyword:currentKw];
            }
        }
    }
}

/* ── Modify Make popup — mirrors Create Make/Model logic ─────────────
 *
 * _modifyAllAvailableModels: catalog snapshot set in _applyDriverLoadResult
 *   (includes __CURRENT_DRIVER__ placeholder at index 0)
 *
 * _populateModifyMakePopup: extracts unique makes → modifyMakePopupButton
 *   Preselects the make of the currently installed driver (currDisplay)
 *   so the user lands on the right section immediately.
 *
 * _filterModifyModelsForMake: rebuilds _availableModels and
 *   modifyModelPopUpButton filtered by the selected make.
 *   Index 0 is always "Current driver: <name>" regardless of filter.
 * ─────────────────────────────────────────────────────────────── */

- (void)_populateModifyMakePopup
{
    if (![modifyMakePopupButton respondsToSelector:@selector(removeAllItems)])
        return;

    NSMutableSet *makesSet = [NSMutableSet set];
    /* Skip index 0 — that is the __CURRENT_DRIVER__ placeholder */
    for (NSUInteger i = 1; i < [_modifyAllAvailableModels count]; i++)
        [makesSet addObject:[self makeFromModelEntry:
            [_modifyAllAvailableModels objectAtIndex:i]]];

    NSArray *makes = [[makesSet allObjects]
        sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];

    [modifyMakePopupButton removeAllItems];
    [modifyMakePopupButton addItemWithTitle:
        NSLocalizedString(@"All", @"Make popup all makes item")];
    for (NSString *make in makes)
        [modifyMakePopupButton addItemWithTitle:make];
}

- (void)_selectModifyMakeForCurrentModel
{
    if (![modifyMakePopupButton respondsToSelector:@selector(numberOfItems)])
        return;

    NSString *currModel   = _modifyWindowOriginalModelName
        ? _modifyWindowOriginalModelName : @"";
    NSString *currDisplay = _modifyWindowOriginalModelDisplayName
        ? _modifyWindowOriginalModelDisplayName : @"";

    if (![currModel length] && ![currDisplay length]) return;

    /* Strip .ppd extension for matching */
    NSString *currModelBase = [[currModel lastPathComponent] stringByDeletingPathExtension];

    NSString *currentMake = nil;

    /* Pass 1 — exact match on ppd-name or display name */
    for (NSUInteger i = 1; i < [_modifyAllAvailableModels count]; i++) {
        NSString *entry = [_modifyAllAvailableModels objectAtIndex:i];
        NSString *mName = [self modelNameFromCUPSModelEntry:entry];
        NSString *dName = [self displayNameForCUPSModelEntry:entry];
        NSString *mBase = [[mName lastPathComponent] stringByDeletingPathExtension];

        if (([currModel length] &&
             [mName caseInsensitiveCompare:currModel] == NSOrderedSame) ||
            ([currModelBase length] &&
             [mBase caseInsensitiveCompare:currModelBase] == NSOrderedSame) ||
            ([currDisplay length] &&
             [dName caseInsensitiveCompare:currDisplay] == NSOrderedSame)) {
            currentMake = [self makeFromModelEntry:entry];
            break;
        }
    }

    /* Pass 2 — partial match: catalog display name contains currDisplay or vice versa */
    if (!currentMake && [currDisplay length] > 3) {
        for (NSUInteger i = 1; i < [_modifyAllAvailableModels count]; i++) {
            NSString *entry = [_modifyAllAvailableModels objectAtIndex:i];
            NSString *dName = [self displayNameForCUPSModelEntry:entry];
            if ([dName rangeOfString:currDisplay
                             options:NSCaseInsensitiveSearch].location != NSNotFound ||
                [currDisplay rangeOfString:dName
                                   options:NSCaseInsensitiveSearch].location != NSNotFound) {
                currentMake = [self makeFromModelEntry:entry];
                break;
            }
        }
    }

    /* Pass 3 — partial match on ppd-name base */
    if (!currentMake && [currModelBase length] > 3) {
        for (NSUInteger i = 1; i < [_modifyAllAvailableModels count]; i++) {
            NSString *entry = [_modifyAllAvailableModels objectAtIndex:i];
            NSString *mName = [self modelNameFromCUPSModelEntry:entry];
            NSString *mBase = [[mName lastPathComponent] stringByDeletingPathExtension];
            if ([mBase rangeOfString:currModelBase
                             options:NSCaseInsensitiveSearch].location != NSNotFound ||
                [currModelBase rangeOfString:mBase
                                     options:NSCaseInsensitiveSearch].location != NSNotFound) {
                currentMake = [self makeFromModelEntry:entry];
                break;
            }
        }
    }

    /* Pass 4 — derive make from first word of currDisplay.
     * For manually-created printers the display name often starts with the
     * brand: "HP LaserJet 4050", "Epson WorkForce", "Generic CL Laser". */
    if (!currentMake && [currDisplay length] > 0) {
        NSRange sp = [currDisplay rangeOfString:@" "];
        NSString *firstWord = (sp.location != NSNotFound)
            ? [currDisplay substringToIndex:sp.location]
            : currDisplay;
        /* Check if this first word matches any make in the popup */
        NSInteger idx = [modifyMakePopupButton indexOfItemWithTitle:firstWord];
        if (idx >= 0) currentMake = firstWord;
    }

    /* Pass 5 — infer make from device URI (e.g. hp:// usb://HP/ dnssd://HP%20LaserJet/)
     * This helps manually-created printers where PPD data may be missing. */
    if (!currentMake) {
        NSString *uri = @"";
        /* Get device URI from the modify window */
        if (modifyURITextField)
            uri = [[modifyURITextField stringValue] lowercaseString];

        NSArray *makeHints = @[
            @[@"hp",         @"HP"],
            @[@"hewlett",    @"HP"],
            @[@"epson",      @"Epson"],
            @[@"dymo",       @"DYMO"],
            @[@"zebra",      @"Zebra"],
            @[@"oki",        @"Oki"],
            @[@"ricoh",      @"Ricoh"],
            @[@"index",      @"Index"],
            @[@"intellitech",@"Intellitech"],
            @[@"fujixerox",  @"Fuji Xerox"],
        ];
        for (NSArray *hint in makeHints) {
            if ([uri rangeOfString:[hint objectAtIndex:0]].location != NSNotFound) {
                NSString *candidate = [hint objectAtIndex:1];
                if ([modifyMakePopupButton indexOfItemWithTitle:candidate] >= 0) {
                    currentMake = candidate;
                    break;
                }
            }
        }
    }

    if (!currentMake) {
#ifdef DEBUG
        NSLog(@"[Modify] No make match for model='%@' display='%@' — showing All",
              currModel, currDisplay);
#endif /* DEBUG */
        return;
    }

    NSInteger makeIdx = [modifyMakePopupButton indexOfItemWithTitle:currentMake];
    if (makeIdx >= 0) {
        [modifyMakePopupButton selectItemAtIndex:makeIdx];
#ifdef DEBUG
        NSLog(@"[Modify] Make pre-selected: '%@' (idx=%ld)", currentMake, (long)makeIdx);
#endif /* DEBUG */
    }
}

- (void)_filterModifyModelsForMake:(NSString *)make
{
    if (!make || ![make isKindOfClass:[NSString class]]) make = @"";

#ifdef DEBUG
    NSLog(@"[Modify] _filterModifyModelsForMake: make='%@' catalog=%lu entries",
          make, (unsigned long)[_modifyAllAvailableModels count]);
#endif /* DEBUG */

    if ([_modifyAllAvailableModels count] == 0) {
#ifdef DEBUG
        NSLog(@"[Modify] catalog empty — Make filter deferred until Phase2b completes");
#endif /* DEBUG */
        return;
    }

    NSString *trimMake = [make stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL allMakes = ([trimMake length] == 0 ||
                     [trimMake isEqualToString:
                         NSLocalizedString(@"All", @"Make popup all makes item")]);

    /* Always keep __CURRENT_DRIVER__ at index 0 */
    NSMutableArray *filtered = [NSMutableArray array];
    if ([_modifyAllAvailableModels count] > 0)
        [filtered addObject:[_modifyAllAvailableModels objectAtIndex:0]];

    for (NSUInteger i = 1; i < [_modifyAllAvailableModels count]; i++) {
        NSString *entry = [_modifyAllAvailableModels objectAtIndex:i];
        if (!allMakes &&
            [[self makeFromModelEntry:entry]
                caseInsensitiveCompare:trimMake] != NSOrderedSame)
            continue;
        [filtered addObject:entry];
    }

    /* Rebuild _availableModels and model popup atomically */
    [_availableModels removeAllObjects];
    [_availableModels addObjectsFromArray:filtered];

    if (![modifyModelPopUpButton respondsToSelector:@selector(removeAllItems)])
        return;
    [modifyModelPopUpButton removeAllItems];

    NSInteger selIdx = 0;
    for (NSUInteger i = 0; i < [filtered count]; i++) {
        NSString *entry = [filtered objectAtIndex:i];
        NSString *dName = [self displayNameForCUPSModelEntry:entry];
        [modifyModelPopUpButton addItemWithTitle:dName];

        if (i > 0 && selIdx == 0) {
            NSString *mName = [self modelNameFromCUPSModelEntry:entry];
            NSString *mBase = [[mName lastPathComponent] stringByDeletingPathExtension];
            NSString *currM = _modifyWindowOriginalModelName ? _modifyWindowOriginalModelName : @"";
            NSString *currMBase = [[currM lastPathComponent] stringByDeletingPathExtension];
            NSString *currD = _modifyWindowOriginalModelDisplayName ? _modifyWindowOriginalModelDisplayName : @"";

            BOOL match = NO;
            /* 1. Exact ppd-name match */
            if (!match && [currM length] &&
                [mName caseInsensitiveCompare:currM] == NSOrderedSame) match = YES;
            /* 2. Base filename match: "laserjet.ppd" matches "drv:///sample.drv/laserjet.ppd" */
            if (!match && [currMBase length] &&
                [mBase caseInsensitiveCompare:currMBase] == NSOrderedSame) match = YES;
            /* 3. Entry contains currM (full path suffix) */
            if (!match && [currM length] &&
                [entry rangeOfString:currM options:NSCaseInsensitiveSearch].location != NSNotFound)
                match = YES;
            /* 4. Display name match */
            if (!match && [currD length] &&
                [dName caseInsensitiveCompare:currD] == NSOrderedSame) match = YES;
            /* 5. Display name partial */
            if (!match && [currD length] > 3 &&
                [dName rangeOfString:currD options:NSCaseInsensitiveSearch].location != NSNotFound)
                match = YES;

            if (match) {
                selIdx = (NSInteger)i;
#ifdef DEBUG
                NSLog(@"[Modify] Model pre-selected: '%@' (idx=%ld)", dName, (long)selIdx);
#endif /* DEBUG */
            }
        }
    }

    if ([modifyModelPopUpButton numberOfItems] > 0) {
        /* If no match found (selIdx=0 = placeholder), and there are real models,
         * select the first real model (idx=1) so the user sees a valid selection
         * instead of "Current driver" which sends key=null. */
        if (selIdx == 0 && [filtered count] > 1)
            selIdx = 1;
        [modifyModelPopUpButton selectItemAtIndex:selIdx];
        [modifyModelPopUpButton synchronizeTitleAndSelectedItem];
    }
    if ([modifyModelPopUpButton respondsToSelector:@selector(setEnabled:)])
        [modifyModelPopUpButton setEnabled:YES];
    /* Spinner: Phase2 complete — all popups populated */
    [_operationCoordinator endSpinner];
}

- (IBAction)modifyMakePopupChanged:(id)sender
{
    _inCreateMode = NO;

    /* Read make from sender directly — robust against outlet naming mismatches.
     * Same pattern as modifyProtocolPopupChanged: which had the same issue. */
    NSString *make = @"";
    if ([sender respondsToSelector:@selector(selectedItem)] &&
        [sender selectedItem] != nil)
        make = [[[sender selectedItem] title] copy];

    if (![make length] && modifyMakePopupButton && [modifyMakePopupButton selectedItem])
        make = [[modifyMakePopupButton selectedItem] title];


    [self _filterModifyModelsForMake:make];
    [self updateModifyApplyButtonState];
}

- (IBAction)deleteModifiedPrinter:(id)sender
{
    _inCreateMode = NO;
    NSString *name = [self modifyWindowPrinterName];
    if ([name length] == 0) {
        [_operationCoordinator showMessage:
            NSLocalizedString(@"Select a printer before deleting it.",
                              @"No printer selected delete message")
                                     title:NSLocalizedString(@"Delete Printer",
                                                             @"Delete printer title")];
        return;
    }
    NSInteger choice = NSRunAlertPanel(
        NSLocalizedString(@"Delete Printer", @"Delete printer title"),
        [NSString stringWithFormat:
            NSLocalizedString(@"Delete printer '%@'? This action cannot be undone.",
                              @"Delete printer confirmation"), name],
        NSLocalizedString(@"Delete", @"Delete button"),
        NSLocalizedString(@"Cancel", @"Cancel button"), nil);
    if (choice != NSAlertDefaultReturn) return;

    if (![_operationCoordinator confirmPrivilegeForDestructiveOperation:
            NSLocalizedString(@"Delete Printer", @"Privilege operation delete printer")
                                                                 target:name
                                                                command:@"lpadmin -x"]) return;
    [_operationCoordinator beginSpinner]; /* Delete printer */
    NSError *error = nil;
    BOOL ok = [_printerManager deletePrinterWithName:name error:&error];
    if (!ok) {
        [_operationCoordinator endSpinner];
        [_operationCoordinator showOperationResultWithSuccessMessage:nil
                                                               error:error
                                                               title:NSLocalizedString(
                                                                   @"Delete Printer",
                                                                   @"Delete printer title")];
        return;
    }
    [_operationCoordinator endSpinner];
    if (modifyWindow) [modifyWindow orderOut:sender];
    [_printersController refreshPrinters:nil];
}

- (IBAction)cancelModifyPrinter:(id)sender  { [modifyWindow orderOut:sender]; }
- (IBAction)okModifyPrinter:(id)sender      { [self applyModifyChangesAndClose:YES sender:sender]; }

- (IBAction)showModifiedPrinterQueue:(id)sender
{
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"PMShowQueueForPrinter"
                      object:[_printersController selectedPrinter]];
}

/* ═══════════════════════════════════════════════════════════════════
   NSTextFieldDelegate
   ═══════════════════════════════════════════════════════════════════ */

- (void)controlTextDidChange:(NSNotification *)notification
{
    id obj = [notification object];
    if (obj == createHostTextField || obj == createPortTextField ||
        obj == createQueuePathTextField) {
        /* URI source fields changed — rebuild URI display and validate. */
        [self refreshCreatePrinterDeviceURI];
        [self updateCreateApplyButtonState];
        return;
    }
    if (obj == createNameTextField) {
        /* Name field: only validate — no URI rebuild needed. */
        [self updateCreateApplyButtonState];
        return;
    }
    if (obj == modifyHostNameTextField || obj == modifyPortTextField ||
        obj == modifyQueuePathTextField)
        [self updateModifyWindowURIFromConnectionFields];
    [self updateModifyApplyButtonState];
}

/* ═══════════════════════════════════════════════════════════════════
   PMPrinterManagerDelegate
   ═══════════════════════════════════════════════════════════════════ */

- (void)printerManager:(PMPrinterManager *)manager
    didUpdatePrinters:(NSArray *)printers
                error:(NSError *)error  { /* handled by PMPrintersController */ }

- (void)printerManager:(PMPrinterManager *)manager
    didUpdateDevices:(NSArray *)devices
              models:(NSArray *)models
               error:(NSError *)error
{
    [self updateCreatePrinterWindowWithDevices:devices models:models error:error];
}

- (void)printerManager:(PMPrinterManager *)manager
   didCompleteOperation:(NSString *)operation
             succeeded:(BOOL)succeeded
                 error:(NSError *)error  { /* handled by PMPrintersController */ }

/* ═══════════════════════════════════════════════════════════════════
   NSTableViewDataSource (ModifyPrinter types table — read-only)
   ═══════════════════════════════════════════════════════════════════ */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)[_availableDevices count];
}

- (id)tableView:(NSTableView *)tableView
    objectValueForTableColumn:(NSTableColumn *)column
                          row:(NSInteger)row
{
    if (row < 0 || row >= (NSInteger)[_availableDevices count]) return @"";
    PMDevice *device = [_availableDevices objectAtIndex:(NSUInteger)row];
    return ([device info] ? [device info] : [device makeAndModel]);
}

/* ═══════════════════════════════════════════════════════════════════
   Dealloc
   ═══════════════════════════════════════════════════════════════════ */

- (void)dealloc
{
#if !__has_feature(objc_arc)
    /* Release all retained instance variables — GNUstep uses MRC. */
    [_availableDevices                  release];
    [_availableModels                   release];
    [_allAvailableModels                release];
    [_modifyAllAvailableModels          release];
    [_paperSizes                        release];
    [_modifyDefaultQueuePath            release];
    [_cachedPrinterInfoName             release];
    [_cachedPrinterInfo                 release];
    [_cachedPrinterInfoTime             release];
    [_modifyWindowOriginalModelName     release];
    [_modifyWindowOriginalModelDisplayName release];
    [_modifyOptionPopups                release];
    [super dealloc];
#endif
}

@end
