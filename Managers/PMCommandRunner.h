#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@class PMCommandResult;

/** Privilege escalation method used for CUPS write operations. */
typedef NS_ENUM(NSInteger, PMCommandPrivilegeMode) {
    /** Run as the current user — no privilege escalation. */
    PMCommandPrivilegeModeNone   = 0,
    /** Escalate via sudo(8). Requires a sudoers entry for the helper. */
    PMCommandPrivilegeModeSudo   = 1,
    /** Escalate via pkexec(1). Requires a polkit policy file. */
    PMCommandPrivilegeModePkexec = 2,
};

@interface PMCommandRunner : NSObject

- (PMCommandResult *)runCommand:(NSString *)launchPath
                      arguments:(NSArray *)arguments
                          error:(NSError * _Nullable * _Nullable)error;

- (PMCommandResult *)runCommand:(NSString *)launchPath
                      arguments:(NSArray *)arguments
                  privilegeMode:(PMCommandPrivilegeMode)privilegeMode
                          error:(NSError * _Nullable * _Nullable)error;

- (NSString *)firstExistingExecutableFromCandidates:(NSArray *)candidates;


NS_ASSUME_NONNULL_END
@end
