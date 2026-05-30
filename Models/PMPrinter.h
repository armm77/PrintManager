#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PMPrinter : NSObject <NSCopying>

@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *deviceURI;
@property (nonatomic, copy) NSString *location;
@property (nonatomic, copy) NSString *printerDescription;
@property (nonatomic, copy) NSString *state;
@property (nonatomic, copy) NSString *stateMessage;
@property (nonatomic, copy) NSString *paperSize;
@property (nonatomic, assign, getter=isDefaultPrinter) BOOL defaultPrinter;
@property (nonatomic, assign, getter=isPaused) BOOL paused;
@property (nonatomic, assign, getter=isAcceptingJobs) BOOL acceptingJobs;
@property (nonatomic, assign, getter=isShared) BOOL shared;

- (instancetype)initWithName:(NSString *)name;

@end

NS_ASSUME_NONNULL_END
