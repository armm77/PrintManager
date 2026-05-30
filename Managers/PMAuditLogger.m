#import "PMAuditLogger.h"
#import "../Models/PMErrorDomain.h"

@implementation PMAuditLogger

- (NSString *)logDirectoryPath
{
    NSString *home = NSHomeDirectory();
    if (![home length]) home = @"/tmp";
    return [home stringByAppendingPathComponent:@"Library/Logs/PrintManager"];
}

- (NSString *)logFilePath
{
    return [[self logDirectoryPath] stringByAppendingPathComponent:@"admin-operations.log"];
}

- (BOOL)ensureLogDirectoryWithError:(NSError **)error
{
    NSString *directory = [self logDirectoryPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;

    if ([fm fileExistsAtPath:directory isDirectory:&isDir]) {
        if (isDir) return YES;
        if (error) {
            *error = [NSError errorWithDomain:PMAuditLoggerErrorDomain
                                         code:1
                                     userInfo:[NSDictionary dictionaryWithObject:@"Audit log path exists but is not a directory."
                                                                          forKey:NSLocalizedDescriptionKey]];
        }
        return NO;
    }

    return [fm createDirectoryAtPath:directory
          withIntermediateDirectories:YES
                           attributes:nil
                                error:error];
}

- (NSString *)timestampString
{
    /* Static formatter — NSDateFormatter alloc/init is expensive because it
     * initializes an ICU calendar and locale.  Allocating it on every audit
     * log call accumulates heap pressure that can corrupt malloc internals.
     * dispatch_once guarantees thread-safe single initialization. */
    static NSDateFormatter *sFormatter = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sFormatter = [[NSDateFormatter alloc] init];
        [sFormatter setDateFormat:@"yyyy-MM-dd HH:mm:ss.SSS ZZZZ"];
    });
    return [sFormatter stringFromDate:[NSDate date]];
}

- (NSString *)stringForPrivilegeMode:(PMCommandPrivilegeMode)mode
{
    switch (mode) {
        case PMCommandPrivilegeModeSudo: return @"sudo";
        case PMCommandPrivilegeModePkexec: return @"pkexec";
        case PMCommandPrivilegeModeNone:
        default: return @"current-user";
    }
}

- (NSString *)safeField:(NSString *)value
{
    if (![value length]) return @"-";
    NSMutableString *copy = [NSMutableString stringWithString:value];
    [copy replaceOccurrencesOfString:@"\n" withString:@" " options:0 range:NSMakeRange(0, [copy length])];
    [copy replaceOccurrencesOfString:@"\r" withString:@" " options:0 range:NSMakeRange(0, [copy length])];
    [copy replaceOccurrencesOfString:@"\t" withString:@" " options:0 range:NSMakeRange(0, [copy length])];
    return copy;
}


- (NSUInteger)maximumLogSizeBytes
{
    return 1024 * 1024;
}

- (NSUInteger)maximumRotatedLogFiles
{
    return 5;
}

- (BOOL)rotateLogIfNeededWithError:(NSError **)error
{
    NSString *path = [self logFilePath];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSDictionary *attributes = [fm attributesOfItemAtPath:path error:nil];
    if (!attributes) return YES;

    unsigned long long size = [[attributes objectForKey:NSFileSize] unsignedLongLongValue];
    if (size < [self maximumLogSizeBytes]) return YES;

    NSUInteger maxFiles = [self maximumRotatedLogFiles];
    NSInteger i;
    for (i = (NSInteger)maxFiles; i >= 1; i--) {
        NSString *current = [NSString stringWithFormat:@"%@.%ld", path, (long)i];
        NSString *next = [NSString stringWithFormat:@"%@.%ld", path, (long)(i + 1)];

        if (![fm fileExistsAtPath:current]) continue;

        if ((NSUInteger)i >= maxFiles) {
            if (![fm removeItemAtPath:current error:error]) return NO;
        } else {
            if ([fm fileExistsAtPath:next]) {
                if (![fm removeItemAtPath:next error:error]) return NO;
            }
            if (![fm moveItemAtPath:current toPath:next error:error]) return NO;
        }
    }

    NSString *first = [NSString stringWithFormat:@"%@.1", path];
    if ([fm fileExistsAtPath:first]) {
        if (![fm removeItemAtPath:first error:error]) return NO;
    }

    if ([fm fileExistsAtPath:path]) {
        if (![fm moveItemAtPath:path toPath:first error:error]) return NO;
    }

    NSData *empty = [@"" dataUsingEncoding:NSUTF8StringEncoding];
    if (![fm createFileAtPath:path contents:empty attributes:nil]) {
        if (error) {
            *error = [NSError errorWithDomain:PMAuditLoggerErrorDomain
                                         code:5
                                     userInfo:[NSDictionary dictionaryWithObject:@"Unable to create a new audit log after rotation."
                                                                          forKey:NSLocalizedDescriptionKey]];
        }
        return NO;
    }

    return YES;
}

- (BOOL)clearLogWithError:(NSError **)error
{
    if (![self ensureLogDirectoryWithError:error]) return NO;

    NSString *path = [self logFilePath];
    NSData *empty = [@"" dataUsingEncoding:NSUTF8StringEncoding];
    NSFileManager *fm = [NSFileManager defaultManager];

    if ([fm fileExistsAtPath:path]) {
        if (![fm removeItemAtPath:path error:error]) return NO;
    }

    if (![fm createFileAtPath:path contents:empty attributes:nil]) {
        if (error) {
            *error = [NSError errorWithDomain:PMAuditLoggerErrorDomain
                                         code:6
                                     userInfo:[NSDictionary dictionaryWithObject:@"Unable to recreate audit log file."
                                                                          forKey:NSLocalizedDescriptionKey]];
        }
        return NO;
    }

    return YES;
}

- (BOOL)appendLine:(NSString *)line error:(NSError **)error
{
    if (![self ensureLogDirectoryWithError:error]) return NO;

    NSString *path = [self logFilePath];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) {
        NSData *empty = [@"" dataUsingEncoding:NSUTF8StringEncoding];
        if (![fm createFileAtPath:path contents:empty attributes:nil]) {
            if (error) {
                *error = [NSError errorWithDomain:PMAuditLoggerErrorDomain
                                             code:2
                                         userInfo:[NSDictionary dictionaryWithObject:@"Unable to create audit log file."
                                                                              forKey:NSLocalizedDescriptionKey]];
            }
            return NO;
        }
    }

    if (![self rotateLogIfNeededWithError:error]) return NO;

    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) {
        if (error) {
            *error = [NSError errorWithDomain:PMAuditLoggerErrorDomain
                                         code:3
                                     userInfo:[NSDictionary dictionaryWithObject:@"Unable to open audit log file for writing."
                                                                          forKey:NSLocalizedDescriptionKey]];
        }
        return NO;
    }

    @try {
        [handle seekToEndOfFile];
        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    }
    @catch (NSException *exception) {
        [handle closeFile];
        if (error) {
            *error = [NSError errorWithDomain:PMAuditLoggerErrorDomain
                                         code:4
                                     userInfo:[NSDictionary dictionaryWithObject:[exception reason]
                                                                          forKey:NSLocalizedDescriptionKey]];
        }
        return NO;
    }

    return YES;
}

- (BOOL)logOperation:(NSString *)operation
              target:(NSString *)target
             command:(NSString *)command
       privilegeMode:(PMCommandPrivilegeMode)privilegeMode
              status:(NSString *)status
             message:(NSString *)message
{
    NSString *user = NSUserName();
    if (![user length]) user = @"unknown";

    NSString *line = [NSString stringWithFormat:@"%@ user=%@ mode=%@ status=%@ operation=%@ target=%@ command=%@ message=%@\n",
                      [self timestampString],
                      [self safeField:user],
                      [self stringForPrivilegeMode:privilegeMode],
                      [self safeField:status],
                      [self safeField:operation],
                      [self safeField:target],
                      [self safeField:command],
                      [self safeField:message]];

    NSError *error = nil;
    BOOL ok = [self appendLine:line error:&error];
    if (!ok) {
        NSLog(@"Unable to write PrintManager audit log: %@", [error localizedDescription]);
    }
    return ok;
}

- (NSString *)tailWithMaximumLines:(NSUInteger)maximumLines
{
    NSString *path = [self logFilePath];
    NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (![content length]) return @"";

    NSArray *lines = [content componentsSeparatedByString:@"\n"];
    NSUInteger count = [lines count];
    if (count == 0) return @"";

    NSUInteger start = 0;
    if (maximumLines > 0 && count > maximumLines) start = count - maximumLines;

    NSMutableArray *tail = [NSMutableArray array];
    NSUInteger i;
    for (i = start; i < count; i++) {
        NSString *line = [lines objectAtIndex:i];
        if ([line length] > 0) [tail addObject:line];
    }
    return [tail componentsJoinedByString:@"\n"];
}

@end
