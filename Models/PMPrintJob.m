#import "PMPrintJob.h"
#import "PMMemory.h"

@implementation PMPrintJob

- (instancetype)copyWithZone:(NSZone *)zone
{
    PMPrintJob *copy = [[[self class] allocWithZone:zone] init];
    copy.jobID           = _jobID;
    copy.printerName     = _printerName;
    copy.owner           = _owner;
    copy.title           = _title;
    copy.status          = _status;
    copy.applicationName = _applicationName;
    copy.pages           = _pages;
    copy.feed            = _feed;
    copy.submittedAt     = _submittedAt;
    copy.sizeBytes       = _sizeBytes;
    return copy;
}

- (BOOL)isEqual:(id)object
{
    if (self == object) return YES;
    if (![object isKindOfClass:[PMPrintJob class]]) return NO;
    PMPrintJob *other = (PMPrintJob *)object;
    if (_jobID == nil && other->_jobID == nil) return YES;
    return [_jobID isEqualToString:other->_jobID];
}

- (NSUInteger)hash
{
    return [_jobID hash];
}

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_jobID           release];
    [_printerName     release];
    [_owner           release];
    [_title           release];
    [_status          release];
    [_applicationName release];
    [_pages           release];
    [_feed            release];
    [_submittedAt     release];
    [super dealloc];
#endif
}

@end
