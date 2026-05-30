#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMDevice : NSObject <NSCopying>

@property (nonatomic, copy) NSString *className;
@property (nonatomic, copy) NSString *uri;
@property (nonatomic, copy) NSString *makeAndModel;
@property (nonatomic, copy) NSString *info;

@end

NS_ASSUME_NONNULL_END
