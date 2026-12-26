//
//  Utils.m
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "Utils.h"

#if TARGET_OS_IOS
#import <Network/Network.h>
#import "NineDKeyDefaults.h"
#endif

#include <arpa/inet.h>
#include <netinet/in.h>
#include <netdb.h>

@implementation Utils

+ (NSData*) randomBytes:(NSInteger)length {
    char* bytes = malloc(length);
    arc4random_buf(bytes, length);
    NSData* randomData = [NSData dataWithBytes:bytes length:length];
    free(bytes);
    return randomData;
}

+ (NSData*) hexToBytes:(NSString*) hex {
    unsigned long len = [hex length];
    NSMutableData* data = [NSMutableData dataWithCapacity:len / 2];
    char byteChars[3] = {'\0','\0','\0'};
    unsigned long wholeByte;
    
    const char *chars = [hex UTF8String];
    int i = 0;
    while (i < len) {
        byteChars[0] = chars[i++];
        byteChars[1] = chars[i++];
        wholeByte = strtoul(byteChars, NULL, 16);
        [data appendBytes:&wholeByte length:1];
    }
    
    return data;
}

+ (NSString*) bytesToHex:(NSData*)data {
    const unsigned char* bytes = [data bytes];
    NSMutableString *hex = [[NSMutableString alloc] init];
    for (int i = 0; i < [data length]; i++) {
        [hex appendFormat:@"%02X" , bytes[i]];
    }
    return hex;
}

+ (BOOL)isActiveNetworkVPN {
    NSDictionary *dict = CFBridgingRelease(CFNetworkCopySystemProxySettings());
    NSArray *keys = [dict[@"__SCOPED__"] allKeys];
    for (NSString *key in keys) {
        if ([key containsString:@"tap"] ||
            [key containsString:@"tun"] ||
            [key containsString:@"ppp"] ||
            [key containsString:@"ipsec"]) {
            return YES;
        }
    }
    return NO;
}

#if !TARGET_OS_TV
+ (void) launchUrl:(NSString*)urlString {
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:urlString] options:@{} completionHandler:nil];
}
#endif

+ (void) addHelpOptionToDialog:(UIAlertController*)dialog {
#if TARGET_OS_IOS
    // 9D Mobile: help is the 9D website (same page as the Android app's Help)
    [dialog addAction:[UIAlertAction actionWithTitle:NineDText(@"help_button") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
        [Utils launchUrl:NINED_URL_HELP];
    }]];
#elif !TARGET_OS_TV
    // tvOS doesn't have a browser
    [dialog addAction:[UIAlertAction actionWithTitle:@"Help" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
        [Utils launchUrl:@"https://github.com/moonlight-stream/moonlight-docs/wiki/Troubleshooting"];
    }]];
#endif
}

+ (BOOL) parseAddressPortString:(NSString*)addressPort address:(NSRange*)address port:(NSRange*)port {
    if (![addressPort containsString:@":"]) {
        // If there's no port or IPv6 separator, the whole thing is an address
        *address = NSMakeRange(0, [addressPort length]);
        *port = NSMakeRange(NSNotFound, 0);
        return TRUE;
    }
    
    NSInteger locationOfOpeningBracket = [addressPort rangeOfString:@"["].location;
    NSInteger locationOfClosingBracket = [addressPort rangeOfString:@"]"].location;
    if (locationOfOpeningBracket != NSNotFound || locationOfClosingBracket != NSNotFound) {
        // If we have brackets, it's an IPv6 address
        if (locationOfOpeningBracket == NSNotFound || locationOfClosingBracket == NSNotFound ||
            locationOfClosingBracket < locationOfOpeningBracket) {
            // Invalid address format
            return FALSE;
        }
        
        // Cut at the brackets
        *address = NSMakeRange(locationOfOpeningBracket + 1, locationOfClosingBracket - locationOfOpeningBracket - 1);
    }
    else {
        // It's an IPv4 address, so just cut at the port separator
        *address = NSMakeRange(0, [addressPort rangeOfString:@":"].location);
    }
    
    NSUInteger remainingStringLocation = address->location + address->length;
    NSRange remainingStringRange = NSMakeRange(remainingStringLocation, [addressPort length] - remainingStringLocation);
    NSInteger locationOfPortSeparator = [addressPort rangeOfString:@":" options:0 range:remainingStringRange].location;
    if (locationOfPortSeparator != NSNotFound) {
        *port = NSMakeRange(locationOfPortSeparator + 1, [addressPort length] - locationOfPortSeparator - 1);
    }
    else {
        *port = NSMakeRange(NSNotFound, 0);
    }
    
    return TRUE;
}

+ (NSString*) addressPortStringToAddress:(NSString*)addressPort {
    NSRange addressRange, portRange;
    if (![self parseAddressPortString:addressPort address:&addressRange port:&portRange]) {
        return nil;
    }
    
    return [addressPort substringWithRange:addressRange];
}

+ (unsigned short) addressPortStringToPort:(NSString*)addressPort {
    NSRange addressRange, portRange;
    if (![self parseAddressPortString:addressPort address:&addressRange port:&portRange] || portRange.location == NSNotFound) {
        return 47989;
    }
    
    return [[addressPort substringWithRange:portRange] integerValue];
}

+ (NSString*) addressAndPortToAddressPortString:(NSString*)address port:(unsigned short)port {
    if ([address containsString:@":"]) {
        // IPv6 addresses require escaping
        return [NSString stringWithFormat:@"[%@]:%u", address, port];
    }
    else {
        return [NSString stringWithFormat:@"%@:%u", address, port];
    }
}

// 9D Mobile: Tailscale gives its devices addresses in 100.64.0.0/10 (RFC 6598 shared
// address space). The 9D QR code may carry the PC's one for play away from home.
+ (BOOL) isTailscaleAddress:(NSString*)addressPort {
    if (addressPort == nil) {
        return NO;
    }
    NSString* address = [self addressPortStringToAddress:addressPort];
    if (address == nil) {
        return NO;
    }
    struct in_addr addr;
    if (inet_pton(AF_INET, [address UTF8String], &addr) != 1) {
        return NO;
    }
    return (ntohl(addr.s_addr) & 0xFFC00000) == 0x64400000;
}

+ (BOOL) isPrivateLanAddress:(NSString*)addressPort {
    if (addressPort.length == 0) {
        return NO;
    }
    NSString* address = [self addressPortStringToAddress:addressPort];
    struct in_addr addr;
    if (address == nil || inet_pton(AF_INET, [address UTF8String], &addr) != 1) {
        return NO;
    }
    uint32_t ip = ntohl(addr.s_addr);
    return (ip & 0xFF000000) == 0x0A000000 || (ip & 0xFFF00000) == 0xAC100000 || (ip & 0xFFFF0000) == 0xC0A80000;
}

#if TARGET_OS_IOS
// iOS has no call that tells the state of the permission. Apple's way (TN3179) is a
// Network.framework connection: without the permission it is "waiting" and its path says
// "local network denied". Only addresses of the Wi-Fi the device is on count as local for
// iOS: one behind another router is never refused, and this then returns NO.
+ (BOOL) isLocalNetworkDeniedForAddress:(NSString*)addressPort {
    NSString* address = addressPort.length > 0 ? [self addressPortStringToAddress:addressPort] : nil;
    if (address.length == 0) {
        return NO;
    }
    NSString* port = [NSString stringWithFormat:@"%u", (unsigned int)[self addressPortStringToPort:addressPort]];
    nw_endpoint_t endpoint = nw_endpoint_create_host([address UTF8String], [port UTF8String]);
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    __block nw_connection_t connection = nw_connection_create(endpoint, parameters);
    if (connection == nil) {
        return NO;
    }

    dispatch_queue_t queue = dispatch_queue_create("online.ninedragons.lancheck", DISPATCH_QUEUE_SERIAL);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block BOOL denied = NO; // only touched on the queue, like connection from here on
    nw_connection_set_queue(connection, queue);
    nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
        if (connection == nil) {
            return; // over
        }
        if (state == nw_connection_state_waiting) {
            nw_path_t path = nw_connection_copy_current_path(connection);
            if (path != nil && nw_path_get_unsatisfied_reason(path) == nw_path_unsatisfied_reason_local_network_denied) {
                denied = YES;
                dispatch_semaphore_signal(done);
            }
        }
        else if (state == nw_connection_state_ready || state == nw_connection_state_failed) {
            dispatch_semaphore_signal(done);
        }
    });
    nw_connection_start(connection);
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC));

    __block BOOL result = NO;
    dispatch_sync(queue, ^{
        result = denied;
        nw_connection_cancel(connection);
        connection = nil; // the handler and the connection hold each other
    });
    return result;
}
#endif

+ (CGSize) getDisplayResolutionForWindow:(UIWindow*)window safeArea:(BOOL)safeArea {
    if (window == nil) {
        // The caller may not be in a window yet, so use the first one we can find
        for (UIScene* scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                window = ((UIWindowScene*)scene).windows.firstObject;
                if (window != nil) {
                    break;
                }
            }
        }
    }

    UIScreen* screen = window.windowScene.screen ?: window.screen ?: [UIScreen mainScreen];
    CGRect bounds = window != nil ? window.bounds : screen.bounds;

    CGFloat width = bounds.size.width;
    if (safeArea && window != nil) {
        // The video is centered, so leave room for the larger inset on both sides
        // (the insets are one-sided on displays like those of iPhone Duo)
        width -= 2 * MAX(window.safeAreaInsets.left, window.safeAreaInsets.right);
    }

    // Use the native scale rather than the UI scale, so we match the physical pixels
    // of displays that downsample the UI (like the inner display of iPhone Duo, which
    // renders at 3x but has a 2670x1878 panel). Video encoders require even dimensions.
    CGFloat nativeScale = screen.nativeScale > 0 ? screen.nativeScale : screen.scale;
    NSInteger pixelWidth = MAX(256L, lround(width * nativeScale) & ~1L);
    NSInteger pixelHeight = MAX(256L, lround(bounds.size.height * nativeScale) & ~1L);
    return CGSizeMake(pixelWidth, pixelHeight);
}

@end

@implementation NSString (NSStringWithTrim)

- (NSString *)trim {
    return [self stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@end
