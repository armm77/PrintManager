#import "PMDevice.h"
#import "PMMemory.h"

@implementation PMDevice

- (instancetype)copyWithZone:(NSZone *)zone
{
    PMDevice *copy = [[[self class] allocWithZone:zone] init];
    copy.className    = _className;
    copy.uri          = _uri;
    copy.makeAndModel = _makeAndModel;
    copy.info         = _info;
    return copy;
}

- (BOOL)isEqual:(id)object
{
    if (self == object) return YES;
    if (![object isKindOfClass:[PMDevice class]]) return NO;
    PMDevice *other = (PMDevice *)object;
    if (_uri == nil && other->_uri == nil) return YES;
    return [_uri isEqualToString:other->_uri];
}

- (NSUInteger)hash
{
    return [_uri hash];
}

- (void)dealloc
{
#if !__has_feature(objc_arc)
    [_className    release];
    [_uri          release];
    [_makeAndModel release];
    [_info         release];
    [super dealloc];
#endif
}

@end
