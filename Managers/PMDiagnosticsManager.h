#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMDiagnosticsManager : NSObject

- (NSString *)environmentDiagnosticsSummary;
- (NSString *)pathForExecutableNamed:(NSString *)name;
- (BOOL)resourceExistsInMainBundle:(NSString *)resourceName;


NS_ASSUME_NONNULL_END
@end
