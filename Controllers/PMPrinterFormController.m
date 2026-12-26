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
#import "PMLocalization.h"
#import "PMPrintersController.h"
#import "../Managers/PMPrinterManager.h"
#import "../Managers/PMCUPSClient.h"
#import "../Models/PMPrinter.h"

#include <dispatch/dispatch.h>
#include <stdint.h>
#include <cups/cups.h>
#import "../Models/PMPaperSize.h"
#import "../Helpers/printmanagerd/PMPlatform.h"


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
 * The list is kept in memory and in ~/.cache/printmanager/ppd-catalog.json.
 * CUPS takes up to 30 s to give it, so nobody waits for it: when there is
 * none, or it is older than 24 h, what there is is returned (the built-in
 * list if nothing) and a new one is asked for in the background. If that
 * fails, the next call tries again.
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
}

/* The list in memory, when it was got, and whether another one is on its way.
 * Used from the main thread and from the background: always with the lock. */
static NSArray *sCatalog        = nil;
static NSDate  *sCatalogDate    = nil;
static BOOL     sCatalogLoading = NO;

static NSLock *PMCatalogLock(void)
{
    static NSLock *sLock = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{ sLock = [[NSLock alloc] init]; });
    return sLock;
}

static void PMCatalogRefresh(NSString *cachePath)
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        NSArray *fresh = [[PMCUPSClient sharedClient] getPPDListWithError:nil];
        if (fresh) PMCatalogWriteToDisk(fresh, cachePath);

        [PMCatalogLock() lock];
        if (fresh) {
            sCatalog     = fresh;
            sCatalogDate = [NSDate date];
        }
        sCatalogLoading = NO;
        [PMCatalogLock() unlock];
    });
}

static NSArray *PMModelCatalog(void)
{
    NSString *cachePath = PMCatalogCachePath();

    [PMCatalogLock() lock];
    if (!sCatalog) {
        NSArray *saved = PMCatalogReadFromDisk(cachePath);
        if ([saved count] > 0) {
            sCatalog     = saved;
            sCatalogDate = [[[NSFileManager defaultManager]
                attributesOfItemAtPath:cachePath error:NULL] fileModificationDate];
        }
    }
    NSArray *catalog = sCatalog;
    BOOL refresh = !sCatalogLoading
        && (!sCatalogDate
            || -[sCatalogDate timeIntervalSinceNow] >= PM_CATALOG_CACHE_TTL_SECONDS);
    if (refresh) sCatalogLoading = YES;
    [PMCatalogLock() unlock];

    if (refresh) PMCatalogRefresh(cachePath);
    return catalog ?: PMBuiltinModelCatalog();
}


/* Private method declarations */
@interface PMPrinterFormController ()
- (NSString *)selectedModifyPaperSizeFlag;
- (NSString *)buildDeviceURIWithHost:(NSString *)host
                                port:(NSString *)port
                               queue:(NSString *)queue
                       protocolIndex:(NSInteger)protocolIdx;

- (void)_populatePaperSizePopup:(NSPopUpButton *)popup
                 currentKeyword:(NSString *)currentKeyword;
- (NSString *)_paperKeywordFromPopup:(NSPopUpButton *)popup;

- (void)_startModifyDriverLoadForPrinter:(NSString *)printerName
                                    info:(NSDictionary *)info;
- (void)_populateOptionsBoxWithPPDOptions:(NSArray *)ppdOptions;
- (NSDictionary *)_collectSelectedOptions;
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

        _availableModels             = [[NSMutableArray alloc] init];
        _allAvailableModels          = [[NSArray alloc] init];
        _modifyAllAvailableModels    = [[NSArray alloc] init];
        _paperSizes = [PMPaperSize builtinPaperSizes];
        _modifyOptionPopups = [[NSMutableDictionary alloc] init];
        _writeQueue = dispatch_queue_create("com.printmanager.form.write",
                                            DISPATCH_QUEUE_SERIAL);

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

    PMLocalizeWindow(result);

    /* The address follows these fields as they are typed. */
    if ([name hasPrefix:@"Create"]) {
        [createHostTextField      setDelegate:self];
        [createPortTextField      setDelegate:self];
        [createQueuePathTextField setDelegate:self];
        [createDeviceURITextField setDelegate:self];
    } else {
        [modifyHostNameTextField  setDelegate:self];
        [modifyPortTextField      setDelegate:self];
        [modifyQueuePathTextField setDelegate:self];
        [modifyURITextField       setDelegate:self];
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
    return [entry hasPrefix:@"__CURRENT_DRIVER__ "];
}

- (NSString *)modelNameFromCUPSModelEntry:(NSString *)entry
{
    if (![entry length]) return @"";
    if ([self isCurrentModelPlaceholderEntry:entry]) return @"";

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

/* The "host:port" of an address, without user and password. */
- (NSString *)hostAndPortFromDeviceURI:(NSString *)uri
{
    uri = [uri stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange sr = [uri rangeOfString:@"://"];
    if (sr.location == NSNotFound) return @"";
    NSString *auth = [uri substringFromIndex:NSMaxRange(sr)];
    NSRange slash = [auth rangeOfString:@"/"];
    if (slash.location != NSNotFound) auth = [auth substringToIndex:slash.location];
    NSRange at = [auth rangeOfString:@"@" options:NSBackwardsSearch];
    if (at.location != NSNotFound && NSMaxRange(at) < [auth length])
        auth = [auth substringFromIndex:NSMaxRange(at)];
    return auth;
}

/* The colon before the port. Those inside the brackets of an IPv6 address,
 * as in "[fe80::1]:631", are part of the host. */
- (NSRange)portColonInHostAndPort:(NSString *)auth
{
    NSRange colon   = [auth rangeOfString:@":" options:NSBackwardsSearch];
    NSRange bracket = [auth rangeOfString:@"]" options:NSBackwardsSearch];
    if (colon.location != NSNotFound && bracket.location != NSNotFound
        && colon.location < bracket.location)
        colon = NSMakeRange(NSNotFound, 0);
    return colon;
}

- (NSString *)hostNameFromDeviceURI:(NSString *)uri
{
    NSString *auth  = [self hostAndPortFromDeviceURI:uri];
    NSRange   colon = [self portColonInHostAndPort:auth];
    if (colon.location != NSNotFound) auth = [auth substringToIndex:colon.location];
    return [auth stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSString *)portFromDeviceURI:(NSString *)uri
{
    uri = [uri stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *auth  = [self hostAndPortFromDeviceURI:uri];
    NSRange   colon = [self portColonInHostAndPort:auth];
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

    /* An IPv6 address goes between brackets, or its colons look like a port. */
    if ([[host componentsSeparatedByString:@":"] count] > 2 && ![host hasPrefix:@"["])
        host = [NSString stringWithFormat:@"[%@]", host];

    switch (protocolIdx) {
        case 4: { /* Socket / HP JetDirect */
            NSString *p = ([port length] > 0) ? port : @"9100";
            return [NSString stringWithFormat:@"socket://%@:%@", host, p];
        }
        case 3: { /* LPD */
            NSString *q = queue ? queue : @"";
            if ([q hasPrefix:@"/"]) q = [q substringFromIndex:1];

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

    if ([host length] == 0 || (_createURITyped && [uri length] > 0)) return uri;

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

    if (_modifyURITyped && [currentURI length] > 0) return currentURI;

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

/* What CUPS says about a printer; empty if it does not answer. It waits for
 * CUPS, so it is not for the main thread. */
- (NSDictionary *)printerInfoForName:(NSString *)printerName
{
    PMCUPSClient *client = [PMCUPSClient sharedClient];
    NSMutableDictionary *info = [NSMutableDictionary dictionary];

    for (PMPrinter *p in [client getPrintersWithError:nil]) {
        if (![[p name] isEqualToString:printerName]) continue;

        if ([[p printerDescription] length])
            [info setObject:[p printerDescription] forKey:@"description"];
        if ([[p location] length])
            [info setObject:[p location]           forKey:@"location"];
        if ([[p deviceURI] length])
            [info setObject:[p deviceURI]          forKey:@"deviceURI"];
        if ([[p makeAndModel] length])
            [info setObject:[p makeAndModel]       forKey:@"makeAndModel"];
        [info setObject:@([p isShared])            forKey:@"shared"];
        [info setObject:@([p isDefaultPrinter])    forKey:@"isDefault"];

        NSString *paper = [client getDefaultPaperSizeForPrinter:printerName error:nil];
        if (![paper length]) paper = [p paperSize];
        if ([paper length]) [info setObject:paper  forKey:@"paperSize"];

        /* cupsGetDests2 does not give the PPD; printmanagerd reads it. */
        NSString *ppdPath = [NSString stringWithFormat:
            @PM_CUPS_CONFDIR "/ppd/%@.ppd", printerName];
        if ([[NSFileManager defaultManager] fileExistsAtPath:ppdPath])
            [info setObject:ppdPath forKey:@"ppdPath"];
        break;
    }
    return info;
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
    _createURITyped = NO;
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

    [self updateCreatePrinterWindowWithModels:PMModelCatalog()];
}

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


- (void)refreshCreatePrinterDeviceURI
{
    [createDeviceURITextField setStringValue:[self createWindowDeviceURI]];
}

/** Returns the full tab-separated catalog entry for the selected Create model.
 *  Format: "ppd-name\tppd-make\tppd-make-and-model"
 *  field[2] is the printer-make-and-model of CUPS. */
- (NSString *)createWindowModelEntry
{
    NSInteger idx = [createModelPopupButton indexOfSelectedItem];
    if (idx < 0 || idx >= (NSInteger)[_createModels count]) return @"";
    return [_createModels objectAtIndex:(NSUInteger)idx];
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
     * Required for the network protocols; an address such as "usb://…" is
     * typed in its own field and has none.
     * Allowed chars: letters, digits, dot, hyphen, underscore, IPv6 brackets. */
    NSString *host = [self trimmedStringFromControl:createHostTextField];
    NSString *scheme = [[[uri componentsSeparatedByString:@":"] objectAtIndex:0]
                           lowercaseString];
    BOOL network = [@[ @"ipp", @"ipps", @"http", @"https", @"lpd", @"socket" ]
                       containsObject:scheme];
    if (network && [[self hostNameFromDeviceURI:uri] length] == 0) {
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

/* ── Option A+B — Make popup + Search field ──────────────────
 *
 * Flow:
 *   1. Full load → _allAvailableModels has all PPDs from the cache
 *   2. _populateMakePopup extracts unique makes → createMakePopupButton
 *   3. _filterModelsForMake:search: filters by make + free text
 *   4. createModelPopupButton shows only the filtered models (~20-40 items)
 * ────────────────────────────────────────────────────────────────── */

/** Extracts the make (ppd-make) from an entry — field[1] in tab-separated format. */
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

/** Fills createMakePopupButton with unique sorted makes, "All" first. */
- (void)_populateMakePopup
{
    if (![createMakePopupButton respondsToSelector:@selector(removeAllItems)]) return;

    NSMutableSet *makesSet = [NSMutableSet set];
    for (NSString *entry in _allAvailableModels)
        [makesSet addObject:[self makeFromModelEntry:entry]];

    NSArray *makes = [[makesSet allObjects]
        sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];


    [createMakePopupButton removeAllItems];
    [createMakePopupButton addItemWithTitle:
        NSLocalizedString(@"All", @"Make popup all makes item")];
    for (NSString *make in makes)
        [createMakePopupButton addItemWithTitle:make];

    NSInteger genericIdx = [createMakePopupButton indexOfItemWithTitle:@"Generic"];
    [createMakePopupButton selectItemAtIndex:(genericIdx >= 0 ? genericIdx : 0)];
}

/** Filters _allAvailableModels by make, fills createModelPopupButton.
 *  Search field removed — filtering by make only. */
- (void)_filterModelsForMake:(NSString *)make
{
    NSString *trimMake   = [make   stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL allMakes  = ([trimMake length] == 0 ||
                      [trimMake isEqualToString:
                          NSLocalizedString(@"All", @"Make popup all makes item")]);

    NSMutableArray *filtered = [NSMutableArray array];
    for (NSString *entry in _allAvailableModels) {
        if (!allMakes &&
            [[self makeFromModelEntry:entry] caseInsensitiveCompare:trimMake]
                != NSOrderedSame)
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

    /* What the popup shows, in its order: createWindowModelEntry uses it. */
    _createModels = filtered;
}

- (void)updateCreatePrinterWindowWithModels:(NSArray *)models
{
    _allAvailableModels = [NSArray arrayWithArray:models];
    [self _populateMakePopup];
    [self _filterModelsForMake:[[createMakePopupButton selectedItem] title] ?: @""];
    [self refreshCreatePrinterDeviceURI];
}

- (IBAction)makePopupChanged:(id)sender
{
    [self _filterModelsForMake:[[createMakePopupButton selectedItem] title] ?: @""];
}

- (IBAction)protocolPopupChanged:(id)sender
{
    _createURITyped = NO;
    /* Port and queue of the new protocol, and with them the address. */
    [self applyCreateProtocolDefaultsKeepingHost:YES];
}

- (IBAction)connectionFieldChanged:(id)sender
{
    if ([sender window] == createPrinterWindow)
        [self refreshCreatePrinterDeviceURI];
    else
        [self updateModifyWindowURIFromConnectionFields];
}

- (IBAction)createModelPopupChanged:(id)sender
{
    NSInteger idx = [createModelPopupButton indexOfSelectedItem];
    if (idx >= 0 && idx < [createModelPopupButton numberOfItems])
        [createModelPopupButton selectItemAtIndex:idx];

}

- (BOOL)applyCreatePrinterAndClose:(BOOL)close sender:(id)sender
{
    NSString *name               = [self trimmedStringFromControl:createNameTextField];
    NSString *uri                = [self createWindowDeviceURI];
    NSString *location           = [self trimmedStringFromControl:createLocationTextField];
    NSString *printerDescription = [self trimmedStringFromControl:createDescriptionTextField];
    NSString *model              = [self createWindowModelEntry];

    NSString *validMsg = nil;
    if (![self validateCreatePrinterWindowInputWithErrorMessage:&validMsg]) {
        [_operationCoordinator showMessage:validMsg
                                     title:NSLocalizedString(@"Invalid Printer Configuration",
                                                             @"Invalid printer configuration title")];
        return NO;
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

    /* The window closes at once; the writes go in the background. */
    PMOperationCoordinator *coordinator = _operationCoordinator;
    dispatch_async(_writeQueue, ^{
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
                [coordinator recordResultOfOperation:op target:bgName2c
                                             command:@"lpadmin" done:NO
                                            failures:@[ msg ]];
                dispatch_async(dispatch_get_main_queue(), ^{
                    PMPrinterFormController *ss = weakSelf2;
                    if (ss) {
                        [ss->_operationCoordinator
                            showMessage:msg
                                  title:NSLocalizedString(@"CUPS Operation",
                                                          @"CUPS operation title")];
                    }
                });
                return;
            }
        }

        /* State operations, always: CUPS creates printers paused and rejecting
         * jobs. The errors are collected and shown together, as Modify does. */
        NSMutableArray *stepErrors = [NSMutableArray array];
        if (!ok && e) [stepErrors addObject:[e localizedDescription]];
        NSError *eStep = nil;
        BOOL stepOK = bgEnabled2 ? [m2c resumePrinterWithName:bgName2c error:&eStep]
                                 : [m2c pausePrinterWithName:bgName2c  error:&eStep];
        if (!stepOK && eStep) [stepErrors addObject:[eStep localizedDescription]];
        eStep = nil;
        if (![m2c setPrinterWithName:bgName2c acceptingJobs:bgAccepting2 error:&eStep] && eStep)
            [stepErrors addObject:[eStep localizedDescription]];
        eStep = nil;
        if (![m2c setPrinterWithName:bgName2c shared:bgShared2 error:&eStep] && eStep)
            [stepErrors addObject:[eStep localizedDescription]];
        eStep = nil;
        if (bgDefault2
            && ![m2c setDefaultPrinterWithName:bgName2c error:&eStep] && eStep)
            [stepErrors addObject:[eStep localizedDescription]];

        [coordinator recordResultOfOperation:op target:bgName2c command:@"lpadmin"
                                        done:YES failures:stepErrors];

        if ([stepErrors count] > 0) {
            NSString *errMsg = [NSString stringWithFormat:
                NSLocalizedString(@"Printer was created, but some settings could not be applied:\n%@",
                                  @"Partial create error"),
                [stepErrors componentsJoinedByString:@"\n"]];
            dispatch_async(dispatch_get_main_queue(), ^{
                PMPrinterFormController *ss = weakSelf2;
                if (ss) [ss->_operationCoordinator
                    showMessage:errMsg
                          title:NSLocalizedString(@"CUPS Operation", @"CUPS operation title")];
            });
        }

        dispatch_async(dispatch_get_main_queue(), ^{ [pc2 refreshPrinters:nil]; });
    });

    if (close) {
        NSWindow *w = createPrinterWindow;
        if (w) [w orderOut:sender];
    }
    return YES;
}

- (IBAction)okCreatePrinter:(id)sender    { [self applyCreatePrinterAndClose:YES sender:sender]; }


- (IBAction)cancelCreatePrinter:(id)sender
{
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
    /* The window appears when CUPS answers, without blocking the others. If
     * another printer is chosen meanwhile, only the last one is shown. */
    NSString *name = [printer name];
    _modifyRequested = name;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSDictionary *info  = [self printerInfoForName:name];
        NSArray      *sizes = [[PMCUPSClient sharedClient]
                                  getPaperSizesForPrinter:name error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![name isEqualToString:self->_modifyRequested]) return;
            self->_modifyRequested = nil;
            self->_paperSizes      = sizes;
            [self updateModifyWindowForPrinter:printer info:info];
            [self->modifyWindow makeKeyAndOrderFront:nil];
        });
    });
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
     * printmanagerd accepts it. */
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
    NSString *uri = [self deviceURIFromModifyWindowControls];
    if ([uri length] > 0) [modifyURITextField setStringValue:uri];
}

/* `info` is what printerInfoForName: gave. */
- (void)updateModifyWindowForPrinter:(PMPrinter *)printer info:(NSDictionary *)info
{
    NSString *name        = [printer name];
    NSString *uri         = [info objectForKey:@"deviceURI"] ?: [printer deviceURI] ?: @"";
    NSString *location    = [info objectForKey:@"location"];
    NSString *description = [info objectForKey:@"description"];
    /* If CUPS did not answer, what the list knows. If it did, what it does not
     * give is empty. */
    if (![info count]) {
        location    = [printer location];
        description = [printer printerDescription];
    }
    BOOL isDefault = [[info objectForKey:@"isDefault"] boolValue];

    [modifyWindow setTitle:[NSString stringWithFormat:
        NSLocalizedString(@"Modify Printer - %@", @"Modify window title"), name]];
    [modifyNameTextField setStringValue:name];
    [modifyNameTextField setEnabled:NO];

    [self setupModifyPopups];
    [self _populatePaperSizePopup:modifyPaperSizePopupButton
                   currentKeyword:[info objectForKey:@"paperSize"] ?: @"Letter"];

    /* Nothing of what was done with the printer shown before. */
    _modifyURITyped         = NO;
    _modifyDefaultQueuePath = nil;

    NSString *host  = [self hostNameFromDeviceURI:uri];
    NSString *queue = [self queuePathFromDeviceURI:uri];
    /* Without the first slash, which the address builder adds back. */
    if ([queue hasPrefix:@"/"]) queue = [queue substringFromIndex:1];
    [modifyHostNameTextField  setStringValue:host];
    [modifyPortTextField      setStringValue:[self portFromDeviceURI:uri]];
    [modifyQueuePathTextField setStringValue:queue];
    [modifyIPAddressTextField setStringValue:[host length] > 0 ? host
        : NSLocalizedString(@"Unknown", @"Unknown IP address")];
    [modifyURITextField       setStringValue:uri];
    [self selectCommunicationForDeviceURI:uri];

    [modifyLocationTextField    setStringValue:location    ?: @""];
    [modifyDescriptionTextField setStringValue:description ?: @""];

    [modifyEnabledButton       setState:[printer isPaused]        ? NSOffState : NSOnState];
    [modifyAcceptingJobsButton setState:[printer isAcceptingJobs] ? NSOnState  : NSOffState];
    [modifySharedButton        setState:[[info objectForKey:@"shared"] boolValue]
                                            ? NSOnState : NSOffState];
    [modifyDefaultCheckBox     setState:isDefault ? NSOnState : NSOffState];
    /* To know on saving whether it was the default one and no longer is. */
    _modifyWindowWasDefault = isDefault;

    [modifyOKButton setEnabled:YES];

    /* Until the drivers arrive. */
    [modifyModelPopUpButton removeAllItems];
    [modifyModelPopUpButton addItemWithTitle:
        NSLocalizedString(@"Loading drivers...", @"Modify model popup loading")];
    [modifyModelPopUpButton setEnabled:NO];

    /* The controls cannot represent every address (usb://, hp:/, credentials,
     * query strings…), so what they give back may differ from the real one.
     * Keep it to know on saving whether the user has changed the address. */
    _modifyInitialURI = [[self deviceURIFromModifyWindowControls] copy];
    _modifyInitialMedia = [[self selectedModifyPaperSizeFlag] copy];
    /* The driver options arrive later: until then there are none, rather than
     * those of the printer shown before. */
    [self _populateOptionsBoxWithPPDOptions:[NSArray array]];
    _modifyInitialModel = nil;
    [_availableModels removeAllObjects];

    [self _startModifyDriverLoadForPrinter:name info:info];
}

/* The driver of the printer and its options, which printmanagerd reads, and
 * the list of drivers. The options go last: if they take long, or fail, the
 * brand and the model are already there. */
- (void)_startModifyDriverLoadForPrinter:(NSString *)printerName
                                    info:(NSDictionary *)info
{
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        NSString *ppdPath = [info objectForKey:@"ppdPath"];
        BOOL      hasPPD  = ([ppdPath length] > 0);

        /* What CUPS says, in case the PPD cannot be read (printmanagerd
         * stopped). Empty if not known: never the name of another driver. */
        NSString *currDisplay = [info objectForKey:@"makeAndModel"] ?: @"";
        NSString *currModel   = @"";
        if (hasPPD) {
            NSDictionary *ppd = [self->_printerManager
                                    readPPDForPrinterName:printerName];
            if ([[ppd objectForKey:@"NickName"] length])
                currDisplay = [ppd objectForKey:@"NickName"];
            else if ([[ppd objectForKey:@"ModelName"] length])
                currDisplay = [ppd objectForKey:@"ModelName"];
            currModel = [ppd objectForKey:@"PCFileName"] ?: @"";
        }

        NSArray *catalog = PMModelCatalog();
        dispatch_async(dispatch_get_main_queue(), ^{
            [self _showDriver:currDisplay model:currModel
                      catalog:catalog forPrinter:printerName];
        });

        NSArray *ppdOptions = hasPPD
            ? [self->_printerManager readPPDOptionsForPrinterName:printerName]
            : [NSArray array];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![[self modifyWindowPrinterName] isEqualToString:printerName]) return;
            [self _populateOptionsBoxWithPPDOptions:ppdOptions];
        });
    });
}

- (void)_showDriver:(NSString *)currDisplay
              model:(NSString *)currModel
            catalog:(NSArray *)models
         forPrinter:(NSString *)printerName
{
    if (![[self modifyWindowPrinterName] isEqualToString:printerName]) return;

    _modifyWindowOriginalModelName        = [currModel   copy];
    _modifyWindowOriginalModelDisplayName = [currDisplay copy];

    /* First the driver it has now, then the same list as in Create. */
    [_availableModels removeAllObjects];
    NSString *driverTitle = ([currDisplay length] > 0)
        ? [NSString stringWithFormat:NSLocalizedString(@"Current driver: %@",
                @"First item of the models"), currDisplay]
        : NSLocalizedString(@"Current driver: unchanged",
                            @"First item of the models, driver not known");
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
    _modifyInitialModel = [[self modifyWindowModelName] copy];
}

/* ── Driver options popups ──────────────────────────────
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
    NSDictionary *saved = [[PMCUPSClient sharedClient] savedOptionsForPrinter:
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
        NSInteger selIdx = 0;
        BOOL      curOK  = NO;
        for (NSUInteger c = 0; c < [choices count]; c++) {
            NSDictionary *choice = [choices objectAtIndex:c];
            NSString *ck = [choice objectForKey:@"keyword"];
            NSString *cl = [choice objectForKey:@"label"];
            if (![ck length]) continue;
            if (![cl length]) cl = ck;
            [pop addItemWithTitle:cl];
            [[pop itemAtIndex:([pop numberOfItems] - 1)] setRepresentedObject:ck];
            /* A saved choice that this driver does not have is worth nothing:
             * its default stays. */
            if ([ck isEqualToString:cur]) {
                selIdx = [pop numberOfItems] - 1;
                curOK  = YES;
            } else if (!curOK && [ck isEqualToString:def])
                selIdx = [pop numberOfItems] - 1;
        }
        if ([pop numberOfItems] > 0) [pop selectItemAtIndex:selIdx];
        [pop setEnabled:YES];

        /* Remember keyword ↔ popup so _collectSelectedOptions can read it. */
        [_modifyOptionPopups setObject:pop forKey:kw];
    }
    _modifyInitialOptions = [self _collectSelectedOptions];

    NSMutableDictionary *defaults = [NSMutableDictionary dictionary];
    for (NSString *kw in byKw) {
        NSString *def = [[byKw objectForKey:kw] objectForKey:@"default"];
        if ([def isKindOfClass:[NSString class]]) [defaults setObject:def forKey:kw];
    }
    _modifyDriverDefaults = defaults;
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
    NSString *name               = [self modifyWindowPrinterName];
    NSString *uri                = [self deviceURIFromModifyWindowControls];
    NSString *location           = [self trimmedStringFromControl:modifyLocationTextField];
    NSString *printerDescription = [self trimmedStringFromControl:modifyDescriptionTextField];
    NSString *model              = [self modifyWindowModelName];

    NSString *validMsg = nil;
    if (![self validateModifyWindowInputWithErrorMessage:&validMsg]) {
        [_operationCoordinator showMessage:validMsg
                                     title:NSLocalizedString(@"Invalid Printer Configuration",
                                                             @"Invalid printer configuration title")];
        return NO;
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
    /* The model on show is a guess from the name of the installed driver:
     * sending it back would reinstall it, or replace it by another. */
    if ([model isEqualToString:_modifyInitialModel]) model = nil;
    BOOL newDriver = ([model length] > 0);
    /* The paper is sent if it is not the driver's default yet, or for the new
     * driver to keep it. */
    NSString *mediaNow = [_modifyDriverDefaults objectForKey:@"PageSize"]
                      ?: _modifyInitialMedia;
    if (!newDriver && [bgMedia isEqualToString:mediaNow]) bgMedia = @"";
    /* An address nobody has changed is not sent, and CUPS keeps its own. */
    NSString *bgURI   = [uri isEqualToString:_modifyInitialURI] ? @"" : [uri copy];
    NSString *bgModel = [model copy];
    NSString *bgLoc   = [location copy];
    NSString *bgDesc  = [printerDescription copy];
    /* Only the options that are not the driver's defaults yet. If the driver
     * is a new one, only those the user has changed: it may lack the rest. */
    NSMutableDictionary *bgOptions = [NSMutableDictionary dictionary];
    NSDictionary *nowOptions = [self _collectSelectedOptions];
    NSDictionary *oldOptions = newDriver ? _modifyInitialOptions
                                         : _modifyDriverDefaults;
    for (NSString *kw in nowOptions) {
        NSString *choice = [nowOptions objectForKey:kw];
        if (![choice isEqualToString:[oldOptions objectForKey:kw]])
            [bgOptions setObject:choice forKey:kw];
    }

    /* The window closes at once; the writes go in the background. */
    NSString *bgNamem    = [name copy];
    PMPrinterManager *mm = _printerManager;
    PMPrintersController *pcm = _printersController;
    PMPrinterFormController *__weak weakSelf = self;

    PMOperationCoordinator *coordinator = _operationCoordinator;
    dispatch_async(_writeQueue, ^{

        NSError *e = nil;
        BOOL ok = [mm modifyPrinterWithName:bgNamem deviceURI:bgURI
                                      model:bgModel location:bgLoc
                         printerDescription:bgDesc error:&e];
        if (!ok) {
            NSString *msg = e ? [e localizedDescription]
                : NSLocalizedString(@"The CUPS operation failed.", @"Generic CUPS operation failure");
            [coordinator recordResultOfOperation:op target:bgNamem command:@"lpadmin"
                                            done:NO failures:@[ msg ]];
            dispatch_async(dispatch_get_main_queue(), ^{
                PMPrinterFormController *ss = weakSelf;
                if (ss) [ss->_operationCoordinator
                    showMessage:msg
                          title:NSLocalizedString(@"CUPS Operation", @"CUPS operation title")];
            });
            return;
        }

        /* What fails from here on is told to the user at the end. */
        NSMutableArray *stepErrors = [NSMutableArray array];

        NSError *eStep = nil;
        if (bgEnabled) { if (![mm resumePrinterWithName:bgNamem error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]]; }
        else           { if (![mm pausePrinterWithName:bgNamem  error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]]; }
        eStep = nil;

        if (![mm setPrinterWithName:bgNamem acceptingJobs:bgAccepting error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
        eStep = nil;

        if (![mm setPrinterWithName:bgNamem shared:bgShared error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
        eStep = nil;

        if ([bgMedia length] > 0) {
            if (![mm setPrinterWithName:bgNamem paperSize:bgMedia error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
            eStep = nil;
        }

        if ([bgOptions count] > 0) {
            if (![mm setPrinterWithName:bgNamem options:bgOptions error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
            eStep = nil;
        }

        if (bgDefault) {
            /* User checked Default → set this printer as default. */
            if (![mm setDefaultPrinterWithName:bgNamem error:&eStep] && eStep) [stepErrors addObject:[eStep localizedDescription]];
        } else if (bgWasDefault) {
            /* User unchecked Default on the printer that WAS default.
             * CUPS has no "unset-default" operation.  Assign the default
             * to the first other available printer instead. If no other
             * exists, this one is still the default. */
            NSArray *allPrinters = [[PMCUPSClient sharedClient] getPrintersWithError:nil];
            NSString *newDefault = nil;
            for (PMPrinter *p in allPrinters) {
                if (![[p name] isEqualToString:bgNamem]) {
                    newDefault = [p name];
                    break;
                }
            }
            if (newDefault
                && ![mm setDefaultPrinterWithName:newDefault error:&eStep] && eStep)
                [stepErrors addObject:[eStep localizedDescription]];
        }

        [coordinator recordResultOfOperation:op target:bgNamem command:@"lpadmin"
                                        done:YES failures:stepErrors];

        /* Report any step errors to the user (non-fatal: the main modify succeeded). */
        if ([stepErrors count] > 0) {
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
            [pcm refreshPrinters:nil];
        });
    });
    if (close) [modifyWindow orderOut:sender];
    return YES;
}

- (IBAction)modifyProtocolPopupChanged:(id)sender
{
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

    _modifyURITyped = NO;
    [self updateModifyWindowURIFromConnectionFields];
}

/* Driver-option popups.  Like Paper Size, these are informational:
 * the selection is read on save by _collectSelectedOptions.  The actions exist
 * so each popup is wired in Gorm exactly like Make / Model / Paper Size. */
- (IBAction)modifyResolutionPopupChanged:(id)sender { (void)sender; }
- (IBAction)modifyDuplexPopupChanged:(id)sender     { (void)sender; }
- (IBAction)modifyInputSlotPopupChanged:(id)sender  { (void)sender; }


- (IBAction)modifyModelPopupChanged:(id)sender
{
    NSInteger idx = [modifyModelPopUpButton indexOfSelectedItem];
    if (idx >= 0 && idx < [modifyModelPopUpButton numberOfItems])
        [modifyModelPopUpButton selectItemAtIndex:idx];

    /* Reload Paper Size from the newly selected driver's PPD.
     * Index 0 = "Current driver" placeholder → keep current paper sizes. */
    if (idx > 0 && idx < (NSInteger)[_availableModels count]) {
        NSString *entry    = [_availableModels objectAtIndex:(NSUInteger)idx];
        NSString *modelKey = [self modelNameFromCUPSModelEntry:entry];
        if (![modelKey length]) return;
        NSString *printer = [self modifyWindowPrinterName];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            NSArray *sizes = [[PMCUPSClient sharedClient]
                                 getPaperSizesForDriverKey:modelKey];
            dispatch_async(dispatch_get_main_queue(), ^{
                /* Another model or printer may have been chosen meanwhile. */
                if (![sizes count]
                    || ![[self modifyWindowPrinterName] isEqualToString:printer]
                    || ![[self modifyWindowModelName] isEqualToString:modelKey]) return;
                NSString *paper =
                    [self _paperKeywordFromPopup:self->modifyPaperSizePopupButton];
                self->_paperSizes = sizes;
                [self _populatePaperSizePopup:self->modifyPaperSizePopupButton
                               currentKeyword:paper];
            });
        });
    }
}

/* ── Modify Make popup — mirrors Create Make/Model logic ─────────────
 *
 * _modifyAllAvailableModels: catalog snapshot set in _showDriver:model:catalog:forPrinter:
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
        return;
    }

    NSInteger makeIdx = [modifyMakePopupButton indexOfItemWithTitle:currentMake];
    if (makeIdx >= 0) {
        [modifyMakePopupButton selectItemAtIndex:makeIdx];
    }
}

- (void)_filterModifyModelsForMake:(NSString *)make
{
    if (!make || ![make isKindOfClass:[NSString class]]) make = @"";


    if ([_modifyAllAvailableModels count] == 0) {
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

    /* The model of the printer is selected only if it is in the list for sure:
     * by its name or, if the name is not known, by the file of its PPD.
     * Otherwise "Current driver: …" is, which changes nothing on saving. */
    NSString *currD = _modifyWindowOriginalModelDisplayName ?: @"";
    NSString *currBase = [[_modifyWindowOriginalModelName lastPathComponent]
                             stringByDeletingPathExtension] ?: @"";
    NSInteger selIdx = 0;
    for (NSUInteger i = 0; i < [filtered count]; i++) {
        NSString *entry = [filtered objectAtIndex:i];
        NSString *dName = [self displayNameForCUPSModelEntry:entry];
        [modifyModelPopUpButton addItemWithTitle:dName];
        if (i == 0 || selIdx != 0) continue;

        NSString *base = [[[self modelNameFromCUPSModelEntry:entry] lastPathComponent]
                             stringByDeletingPathExtension];
        if ([currD length] > 0
                ? [dName caseInsensitiveCompare:currD] == NSOrderedSame
                : [currBase length] > 0
                    && [base caseInsensitiveCompare:currBase] == NSOrderedSame)
            selIdx = (NSInteger)i;
    }

    if ([modifyModelPopUpButton numberOfItems] > 0) {
        [modifyModelPopUpButton selectItemAtIndex:selIdx];
        [modifyModelPopUpButton synchronizeTitleAndSelectedItem];
    }
    if ([modifyModelPopUpButton respondsToSelector:@selector(setEnabled:)])
        [modifyModelPopUpButton setEnabled:YES];
}

- (IBAction)modifyMakePopupChanged:(id)sender
{
    /* Read make from sender directly — robust against outlet naming mismatches.
     * Same pattern as modifyProtocolPopupChanged: which had the same issue. */
    NSString *make = @"";
    if ([sender respondsToSelector:@selector(selectedItem)] &&
        [sender selectedItem] != nil)
        make = [[[sender selectedItem] title] copy];

    if (![make length] && modifyMakePopupButton && [modifyMakePopupButton selectedItem])
        make = [[modifyMakePopupButton selectedItem] title];


    [self _filterModifyModelsForMake:make];
}

- (IBAction)deleteModifiedPrinter:(id)sender
{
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

    NSString *op = NSLocalizedString(@"Delete Printer",
                                     @"Privilege operation delete printer");
    if (![_operationCoordinator confirmPrivilegeForOperation:op
                                                      target:name
                                                     command:@"lpadmin -x"]) return;

    /* After the changes still on their way, and without blocking the windows. */
    PMPrinterManager       *manager     = _printerManager;
    PMOperationCoordinator *coordinator = _operationCoordinator;
    PMPrintersController   *printers    = _printersController;
    dispatch_async(_writeQueue, ^{
        NSError *error = nil;
        BOOL ok = [manager deletePrinterWithName:name error:&error];
        [coordinator recordResultOfOperation:op target:name command:@"lpadmin -x"
                                        done:ok
                                    failures:error ? @[ [error localizedDescription] ] : nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok)
                [coordinator showOperationResultWithSuccessMessage:nil
                                                             error:error
                                                             title:op];
            [printers refreshPrinters:nil];
        });
    });
    [modifyWindow orderOut:sender];
}

- (IBAction)cancelModifyPrinter:(id)sender  { [modifyWindow orderOut:sender]; }
- (IBAction)okModifyPrinter:(id)sender      { [self applyModifyChangesAndClose:YES sender:sender]; }

/* ═══════════════════════════════════════════════════════════════════
   NSTextFieldDelegate
   ═══════════════════════════════════════════════════════════════════ */

- (void)controlTextDidChange:(NSNotification *)notification
{
    id obj = [notification object];
    if (obj == createHostTextField || obj == createPortTextField ||
        obj == createQueuePathTextField) {

        _createURITyped = NO;
        [self refreshCreatePrinterDeviceURI];
        return;
    }
    if (obj == createDeviceURITextField) _createURITyped = YES;

    if (obj == modifyHostNameTextField || obj == modifyPortTextField ||
        obj == modifyQueuePathTextField) {
        _modifyURITyped = NO;
        [self updateModifyWindowURIFromConnectionFields];
    }
    if (obj == modifyURITextField) _modifyURITyped = YES;
}


@end
