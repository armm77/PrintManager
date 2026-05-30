#import <Foundation/Foundation.h>
#import "PMCommandRunner.h"
#import "PMWritableManager.h"
#import "PMPrinterManagerDelegate.h"

NS_ASSUME_NONNULL_BEGIN

@class PMCommandRunner;
@class PMPrivilegedHelperClient;

@interface PMPrinterManager : NSObject <PMWritableManager>
{
@private
    PMCommandRunner *_commandRunner;
    PMPrivilegedHelperClient *_privilegedHelperClient;
    PMCommandPrivilegeMode _writePrivilegeModeOverride;
    BOOL _hasWritePrivilegeModeOverride;
}

/**
 * Delegate that receives notifications after read and write operations.
 * Weak reference — the delegate is typically the owning controller.
 */
@property (nonatomic, assign) id<PMPrinterManagerDelegate> delegate;

/* ── Read operations ─────────────────────────────────────────────── */

- (NSArray *)availablePrintersWithError:(NSError * _Nullable * _Nullable)error;
- (NSString *)defaultPrinterNameWithError:(NSError * _Nullable * _Nullable)error;
- (NSArray *)availableDevicesWithError:(NSError * _Nullable * _Nullable)error;
- (NSArray *)availableDriverModelsWithError:(NSError * _Nullable * _Nullable)error;

/* ── PMWritableManager (required) ────────────────────────────────── */

- (BOOL)writeOperationsEnabled;
- (PMCommandPrivilegeMode)writePrivilegeMode;
- (void)setWritePrivilegeModeOverride:(PMCommandPrivilegeMode)mode;
- (void)clearWritePrivilegeModeOverride;

/* ── PMWritableManager (optional) ────────────────────────────────── */

- (NSString *)writePrivilegeModeName;

/* ── Write operations ────────────────────────────────────────────── */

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
- (BOOL)deletePrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;
- (BOOL)pausePrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;
- (BOOL)resumePrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name enabled:(BOOL)enabled error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name acceptingJobs:(BOOL)accepting error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name shared:(BOOL)shared error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setPrinterWithName:(NSString *)name paperSize:(NSString *)mediaFlag error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setDefaultPrinterWithName:(NSString *)name error:(NSError * _Nullable * _Nullable)error;

/** Reads PPD keys for a printer via privileged helper (can read root-owned PPD files).
 *  Returns dict with keys: NickName, ModelName, PCFileName, DefaultPageSize */
- (NSDictionary *)readPPDForPrinterName:(NSString *)name;
- (BOOL)printTestPageForPrinter:(NSString *)name error:(NSError * _Nullable * _Nullable)error;


NS_ASSUME_NONNULL_END
@end
