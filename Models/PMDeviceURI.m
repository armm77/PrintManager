/*
   Project: PrintManager
   Module:  PMDeviceURI
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import "PMDeviceURI.h"

static NSString *PMTrim(NSString *text)
{
    return [text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

@implementation PMDeviceURI

+ (NSArray<NSString *> *)protocolTitles
{
    return @[ @"Internet Printing Protocol - IPP",
              @"Internet Printing Protocol - IPPS",
              @"Internet Printing Protocol - HTTPS",
              @"Line Printer Daemon - LPD",
              @"HP JetDirect - Socket" ];
}

+ (NSString *)defaultPortForProtocol:(PMProtocol)protocol
{
    switch (protocol) {
        case PMProtocolLPD:    return @"515";
        case PMProtocolSocket: return @"9100";
        default:               return @"631";
    }
}

+ (NSString *)defaultQueueForProtocol:(PMProtocol)protocol
{
    switch (protocol) {
        case PMProtocolLPD:    return @"queue";
        case PMProtocolSocket: return @"";
        default:               return @"ipp/print";
    }
}

+ (PMProtocol)protocolOfURI:(NSString *)uri
{
    uri = [PMTrim(uri) lowercaseString];
    if ([uri hasPrefix:@"ipps://"])   return PMProtocolIPPS;
    if ([uri hasPrefix:@"https://"])  return PMProtocolHTTPS;
    if ([uri hasPrefix:@"lpd://"])    return PMProtocolLPD;
    if ([uri hasPrefix:@"socket://"]) return PMProtocolSocket;
    return PMProtocolIPP;
}

/* What goes after "://"; nil if there is none, as in "hp:/usb/…". */
+ (NSString *)restOfURI:(NSString *)uri
{
    uri = PMTrim(uri);
    NSRange scheme = [uri rangeOfString:@"://"];
    if (scheme.location == NSNotFound) return nil;
    return [uri substringFromIndex:NSMaxRange(scheme)];
}

/* The "host:port", without user and password. */
+ (NSString *)hostAndPortOfURI:(NSString *)uri
{
    NSString *rest  = [self restOfURI:uri] ?: @"";
    NSRange   slash = [rest rangeOfString:@"/"];
    if (slash.location != NSNotFound) rest = [rest substringToIndex:slash.location];
    NSRange at = [rest rangeOfString:@"@" options:NSBackwardsSearch];
    if (at.location != NSNotFound && NSMaxRange(at) < [rest length])
        rest = [rest substringFromIndex:NSMaxRange(at)];
    return rest;
}

/* The colon before the port. Those inside the brackets of an IPv6 address,
 * as in "[fe80::1]:631", are part of the host. */
+ (NSRange)portColonIn:(NSString *)hostAndPort
{
    NSRange colon   = [hostAndPort rangeOfString:@":" options:NSBackwardsSearch];
    NSRange bracket = [hostAndPort rangeOfString:@"]" options:NSBackwardsSearch];
    if (colon.location != NSNotFound && bracket.location != NSNotFound
        && colon.location < bracket.location)
        colon = NSMakeRange(NSNotFound, 0);
    return colon;
}

+ (NSString *)hostOfURI:(NSString *)uri
{
    NSString *text  = [self hostAndPortOfURI:uri];
    NSRange   colon = [self portColonIn:text];
    if (colon.location != NSNotFound) text = [text substringToIndex:colon.location];
    return PMTrim(text);
}

+ (NSString *)portOfURI:(NSString *)uri
{
    NSString *text  = [self hostAndPortOfURI:uri];
    NSRange   colon = [self portColonIn:text];
    if (colon.location != NSNotFound && NSMaxRange(colon) < [text length])
        return [text substringFromIndex:NSMaxRange(colon)];

    PMProtocol protocol = [self protocolOfURI:uri];
    if (protocol == PMProtocolHTTPS) return @"443";
    if (protocol == PMProtocolIPP
        && ![[PMTrim(uri) lowercaseString] hasPrefix:@"ipp://"]) return @"";
    return [self defaultPortForProtocol:protocol];
}

+ (NSString *)queueOfURI:(NSString *)uri
{
    NSString *rest  = [self restOfURI:uri] ?: @"";
    NSRange   slash = [rest rangeOfString:@"/"];
    return slash.location == NSNotFound ? @"" : [rest substringFromIndex:slash.location];
}

+ (BOOL)URINeedsHost:(NSString *)uri
{
    NSString *scheme = [[[PMTrim(uri) componentsSeparatedByString:@":"]
                            objectAtIndex:0] lowercaseString];
    if ([self URIIsBonjour:uri]) return NO;
    return [@[ @"ipp", @"ipps", @"http", @"https", @"lpd", @"socket" ]
               containsObject:scheme];
}

+ (BOOL)URIIsBonjour:(NSString *)uri
{
    return [[PMTrim(uri) lowercaseString] hasPrefix:@"dnssd:"]
        || [[self hostOfURI:uri] rangeOfString:@"._tcp."].location != NSNotFound;
}

+ (NSString *)URIWithHost:(NSString *)host
                     port:(NSString *)port
                    queue:(NSString *)queue
                 protocol:(PMProtocol)protocol
{
    if ([host length] == 0) return @"";

    /* An IPv6 address goes between brackets, or its colons look like a port. */
    if ([[host componentsSeparatedByString:@":"] count] > 2 && ![host hasPrefix:@"["])
        host = [NSString stringWithFormat:@"[%@]", host];
    BOOL hasQueue = ([queue length] > 0);
    if ([queue hasPrefix:@"/"]) queue = [queue substringFromIndex:1];

    if (protocol == PMProtocolSocket)
        return [NSString stringWithFormat:@"socket://%@:%@", host,
            [port length] > 0 ? port : [self defaultPortForProtocol:protocol]];
    if (protocol == PMProtocolLPD)
        return [NSString stringWithFormat:@"lpd://%@/%@", host, queue];

    /* The port is left out if it is the one that the protocol has. */
    NSString *scheme  = protocol == PMProtocolHTTPS ? @"https"
                      : protocol == PMProtocolIPPS  ? @"ipps" : @"ipp";
    NSString *implied = protocol == PMProtocolHTTPS ? @"443" : @"631";
    if ([port length] > 0 && ![port isEqualToString:implied])
        host = [NSString stringWithFormat:@"%@:%@", host, port];
    if (!hasQueue) queue = [self defaultQueueForProtocol:protocol];
    return [NSString stringWithFormat:@"%@://%@/%@", scheme, host, queue];
}

+ (NSString *)normalizedURI:(NSString *)uri
{
    uri = PMTrim(uri);
    NSString *queue = [self queueOfURI:uri];
    if (![self restOfURI:uri]) return uri;
    NSString *start = [uri substringToIndex:[uri length] - [queue length]];
    return [[start lowercaseString] stringByAppendingString:queue];
}

@end
