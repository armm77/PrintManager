#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMPrintJob : NSObject <NSCopying>

@property (nonatomic, copy) NSString *jobID;
@property (nonatomic, copy) NSString *printerName;
@property (nonatomic, copy) NSString *owner;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSString *applicationName;
@property (nonatomic, copy) NSString *pages;
@property (nonatomic, copy) NSString *feed;
@property (nonatomic, copy) NSString *submittedAt;
@property (nonatomic, assign) NSInteger sizeBytes;

@end

NS_ASSUME_NONNULL_END
