/*
   Project: PrintManager
   Module:  PMDeviceURI
   Copyright (C) 2020-2026 Andres Morales
   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.
*/

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/** The protocols that Create and Modify offer, in the order of their popups. */
typedef NS_ENUM(NSInteger, PMProtocol) {
    PMProtocolIPP    = 0,
    PMProtocolIPPS   = 1,
    PMProtocolHTTPS  = 2,
    PMProtocolLPD    = 3,
    PMProtocolSocket = 4,
};

/**
 * PMDeviceURI
 *
 * Takes apart and puts together the address of a printer, such as
 * "ipp://host:631/ipp/print".
 */
@interface PMDeviceURI : NSObject

/** The names of the protocols, in the order of PMProtocol. */
+ (NSArray<NSString *> *)protocolTitles;

/** The port and the queue proposed for a protocol. */
+ (NSString *)defaultPortForProtocol:(PMProtocol)protocol;
+ (NSString *)defaultQueueForProtocol:(PMProtocol)protocol;

/** The protocol of an address; PMProtocolIPP for those not offered. */
+ (PMProtocol)protocolOfURI:(nullable NSString *)uri;

/** The host, without user or port. An IPv6 one keeps its brackets. */
+ (NSString *)hostOfURI:(nullable NSString *)uri;

/** The port or, if there is none, that of the protocol. */
+ (NSString *)portOfURI:(nullable NSString *)uri;

/** What follows the host, with its first slash. */
+ (NSString *)queueOfURI:(nullable NSString *)uri;

/** YES if the address is one of a network protocol, with a host. */
+ (BOOL)URINeedsHost:(NSString *)uri;

/** YES if what it has as host is the name of a printer in Bonjour, as in
 *  "dnssd://HP%20Laser._ipp._tcp.local/". */
+ (BOOL)URIIsBonjour:(NSString *)uri;

/** The address; empty if there is no host. */
+ (NSString *)URIWithHost:(NSString *)host
                     port:(NSString *)port
                    queue:(NSString *)queue
                 protocol:(PMProtocol)protocol;

/** To compare two addresses: case matters in the queue, but neither in the
 *  protocol nor in the host (RFC 3986). */
+ (NSString *)normalizedURI:(nullable NSString *)uri;

@end

NS_ASSUME_NONNULL_END
