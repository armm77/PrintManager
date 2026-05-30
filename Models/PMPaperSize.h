#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMPaperSize : NSObject <NSCopying>

@property (nonatomic, copy)   NSString *keyword;
@property (nonatomic, copy)   NSString *displayName;
@property (nonatomic, assign) double    widthPts;
@property (nonatomic, assign) double    heightPts;

- (instancetype)initWithKeyword:(NSString *)keyword
                    displayName:(NSString *)displayName
                       widthPts:(double)w
                      heightPts:(double)h;

- (instancetype)initWithKeyword:(NSString *)keyword
                    displayName:(NSString *)displayName;

+ (NSArray<PMPaperSize *> *)builtinPaperSizes;

+ (nullable instancetype)builtinPaperSizeForKeyword:(NSString *)keyword;

@end

NS_ASSUME_NONNULL_END
