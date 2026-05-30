#import <Foundation/Foundation.h>
#import "PMCommandRunner.h"

NS_ASSUME_NONNULL_BEGIN

@interface PMAuditLogger : NSObject

- (NSString *)logDirectoryPath;
- (NSString *)logFilePath;
- (BOOL)ensureLogDirectoryWithError:(NSError * _Nullable * _Nullable)error;
- (BOOL)logOperation:(NSString *)operation
              target:(NSString *)target
             command:(NSString *)command
       privilegeMode:(PMCommandPrivilegeMode)privilegeMode
              status:(NSString *)status
             message:(NSString *)message;
- (NSString *)tailWithMaximumLines:(NSUInteger)maximumLines;
- (NSUInteger)maximumLogSizeBytes;
- (NSUInteger)maximumRotatedLogFiles;
- (BOOL)rotateLogIfNeededWithError:(NSError * _Nullable * _Nullable)error;
- (BOOL)clearLogWithError:(NSError * _Nullable * _Nullable)error;


NS_ASSUME_NONNULL_END
@end
