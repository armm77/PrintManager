#import <Foundation/Foundation.h>
#import "PMCommandRunner.h"

NS_ASSUME_NONNULL_BEGIN
@class PMPrivilegedHelperClient;

@interface PMSecurityManager : NSObject
{
@private
    PMCommandRunner *_commandRunner;
    PMPrivilegedHelperClient *_helperClient;
}

- (BOOL)writeOperationsEnabled;
- (PMCommandPrivilegeMode)defaultPrivilegeMode;
- (NSString *)defaultPrivilegeModeName;

/** Returns YES if the current user belongs to 'wheel' or 'lpadmin' group. */
- (BOOL)currentUserIsAdministrator;

/** Returns YES if writes are enabled AND current user is administrator. */
- (BOOL)currentUserCanAdministerPrinters;
- (NSString *)nameForPrivilegeMode:(PMCommandPrivilegeMode)mode;
- (BOOL)isPrivilegeModeAvailable:(PMCommandPrivilegeMode)mode errorMessage:(NSString * _Nullable * _Nullable)message;
- (NSString *)writeDisabledMessage;
- (BOOL)helperBackendEnabled;
- (NSString *)administrativeBackendName;
- (NSString *)privilegedHelperPath;
- (NSString *)privilegedHelperPkexecWrapperPath;
- (BOOL)privilegedHelperAvailable;
- (BOOL)privilegedHelperPkexecWrapperAvailable;
- (BOOL)polkitAuthenticationAgentRunning;
- (NSString *)polkitAuthenticationAgentStatusMessage;
- (BOOL)configuredPrivilegeModeReadyWithMessage:(NSString * _Nullable * _Nullable)message;
- (BOOL)operationExecutionReadyForPrivilegeMode:(PMCommandPrivilegeMode)mode errorMessage:(NSString * _Nullable * _Nullable)message;
- (NSString *)privilegeSetupInstructions;
- (NSString *)helperDryRunSummary;
- (NSString *)privilegeStatusSummary;
- (NSString *)controlledTestingReadinessSummary;


NS_ASSUME_NONNULL_END
@end
