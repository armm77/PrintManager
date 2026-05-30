#import <Foundation/Foundation.h>
#import "PMCommandRunner.h"

NS_ASSUME_NONNULL_BEGIN

@interface PMPrivilegedHelperClient : NSObject
{
@private
    PMCommandRunner *_commandRunner;
    PMCommandPrivilegeMode _privilegeMode;
    NSString *_helperPathOverride;
    /* Daemon socket client — used when PM_USE_DAEMON=1.
     * Allocated lazily on first use; nil in legacy mode. */
    id _connection;  /* PMHelperConnection — typed as id to avoid import in header */
}

- (void)setPrivilegeMode:(PMCommandPrivilegeMode)mode;
- (PMCommandPrivilegeMode)privilegeMode;

- (void)setHelperPathOverride:(NSString *)path;
- (NSString *)helperPath;
- (NSString *)pkexecWrapperPath;
- (BOOL)helperAvailable;
- (BOOL)pkexecWrapperAvailable;
- (NSString *)helperVersionWithError:(NSError * _Nullable * _Nullable)error;
- (NSString *)minimumSupportedHelperVersion;
- (BOOL)helperVersionMeetsMinimumRequirementWithMessage:(NSString * _Nullable * _Nullable)message;
- (BOOL)runHelperSelfTestWithOutput:(NSString * _Nullable * _Nullable)output error:(NSError * _Nullable * _Nullable)error;
- (BOOL)runHelperDryRunWithActionArguments:(NSArray *)actionArguments output:(NSString * _Nullable * _Nullable)output error:(NSError * _Nullable * _Nullable)error;
- (BOOL)runHelperWithArguments:(NSArray *)arguments error:(NSError * _Nullable * _Nullable)error;
/** Reads key=value pairs from a printer's PPD file (runs as root via helper).
 *  Returns a dictionary with keys: NickName, ModelName, PCFileName, DefaultPageSize */
- (NSDictionary *)readPPDForPrinter:(NSString *)name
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


NS_ASSUME_NONNULL_END
@end
