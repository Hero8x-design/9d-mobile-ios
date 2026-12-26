//
//  NineDQrPayload.m
//  Moonlight
//
//  9D Mobile: parser for the launcher's pairing QR code (port of QrPayload.java).
//  NSURL is not used because the legacy scheme "9dm" starts with a digit.
//

#import "NineDQrPayload.h"

#if TARGET_OS_IOS

#import "Utils.h"

NSString *const NineDQrScheme = @"ninedm";
NSString *const NineDQrLegacyScheme = @"9dm";
const int NineDQrDefaultPort = 47989;

static const int kSupportedVersion = 1;
static const NSUInteger kMaxHosts = 3;
static const NSUInteger kMaxRawLength = 2048;
static const NSUInteger kMaxNameLength = 64;

@interface NineDQrPayload ()
@property (nonatomic, readwrite, copy) NSArray<NSString *> *hosts;
@property (nonatomic, readwrite) int port;
@property (nonatomic, readwrite, copy) NSString *pin;
@property (nonatomic, readwrite, copy) NSString *pcName;
@end

// True when s is 1..maxLen ASCII digits
static BOOL isDigits(NSString *s, NSUInteger minLen, NSUInteger maxLen) {
    if (s.length < minLen || s.length > maxLen) {
        return NO;
    }
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') {
            return NO;
        }
    }
    return YES;
}

// Like java.net.URLDecoder: '+' is a space, a bad %-escape is an error (nil)
static NSString *urlDecode(NSString *s) {
    NSString *spaced = [s stringByReplacingOccurrencesOfString:@"+" withString:@" "];
    if ([spaced rangeOfString:@"%"].location == NSNotFound) {
        return spaced;
    }
    return [spaced stringByRemovingPercentEncoding];
}

// Java String.trim(): drops chars <= U+0020 at both ends
static NSString *javaTrim(NSString *s) {
    NSUInteger start = 0, end = s.length;
    while (start < end && [s characterAtIndex:start] <= ' ') {
        start++;
    }
    while (end > start && [s characterAtIndex:end - 1] <= ' ') {
        end--;
    }
    return [s substringWithRange:NSMakeRange(start, end - start)];
}

// True when s starts with prefix, ignoring case
static BOOL hasPrefixNoCase(NSString *s, NSString *prefix) {
    return s.length >= prefix.length &&
        [[s substringToIndex:prefix.length] caseInsensitiveCompare:prefix] == NSOrderedSame;
}

// Drops ISO control chars (U+0000..U+001F, U+007F..U+009F) like Character.isISOControl
static NSString *stripControl(NSString *s) {
    NSMutableString *out = [NSMutableString stringWithCapacity:s.length];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c <= 0x1F || (c >= 0x7F && c <= 0x9F)) {
            continue;
        }
        [out appendFormat:@"%C", c];
    }
    return out;
}

@implementation NineDQrPayload

+ (instancetype)parse:(NSString *)raw error:(NineDQrError *)error {
    NineDQrError dummy;
    if (error == NULL) {
        error = &dummy;
    }
    *error = NineDQrErrorInvalid;

    if (raw == nil) {
        return nil;
    }
    raw = javaTrim(raw);
    if (raw.length == 0 || raw.length > kMaxRawLength) {
        return nil;
    }

    // Scheme and host are case-insensitive; both schemes are accepted
    NSString *prefix = [NSString stringWithFormat:@"%@://pair", NineDQrScheme];
    if (!hasPrefixNoCase(raw, prefix)) {
        prefix = [NSString stringWithFormat:@"%@://pair", NineDQrLegacyScheme];
        if (!hasPrefixNoCase(raw, prefix)) {
            return nil;
        }
    }
    NSString *rest = [raw substringFromIndex:prefix.length];
    if ([rest hasPrefix:@"/"]) {
        rest = [rest substringFromIndex:1];
    }
    if (![rest hasPrefix:@"?"]) {
        return nil;
    }
    NSString *query = [rest substringFromIndex:1];
    NSRange hash = [query rangeOfString:@"#"];
    if (hash.location != NSNotFound) {
        query = [query substringToIndex:hash.location];
    }

    NSString *v = nil, *h = nil, *p = nil, *pinStr = nil, *n = nil;
    for (NSString *part in [query componentsSeparatedByString:@"&"]) {
        if (part.length == 0) {
            continue;
        }
        NSRange eq = [part rangeOfString:@"="];
        NSString *key = urlDecode(eq.location != NSNotFound ? [part substringToIndex:eq.location] : part);
        NSString *value = eq.location != NSNotFound ? urlDecode([part substringFromIndex:eq.location + 1]) : @"";
        if (key == nil || value == nil) {
            return nil; // bad escape
        }
        // First value wins; unknown parameters are ignored
        if ([key isEqualToString:@"v"]) {
            if (v == nil) v = value;
        } else if ([key isEqualToString:@"h"]) {
            if (h == nil) h = value;
        } else if ([key isEqualToString:@"p"]) {
            if (p == nil) p = value;
        } else if ([key isEqualToString:@"pin"]) {
            if (pinStr == nil) pinStr = value;
        } else if ([key isEqualToString:@"n"]) {
            if (n == nil) n = value;
        }
    }

    if (v == nil || !isDigits(v, 1, 9)) {
        return nil;
    }
    if ([v intValue] != kSupportedVersion) {
        *error = NineDQrErrorUnsupportedVersion;
        return nil;
    }

    if (pinStr == nil || !isDigits(pinStr, 4, 4)) {
        return nil;
    }

    int port = NineDQrDefaultPort;
    if (p != nil && p.length > 0) {
        if (!isDigits(p, 1, 9)) {
            return nil;
        }
        port = [p intValue];
        if (port < 1 || port > 65535) {
            return nil;
        }
    }

    NSMutableArray<NSString *> *hosts = [NSMutableArray array];
    if (h != nil) {
        for (NSString *item in [h componentsSeparatedByString:@","]) {
            NSString *host = javaTrim(item);
            // Only LAN IPv4 literals: a link can be fired by any web page,
            // so never let it point the phone at an outside host.
            if ([self isLanIPv4:host] && ![hosts containsObject:host]) {
                [hosts addObject:host];
                if (hosts.count == kMaxHosts) {
                    break;
                }
            }
        }
    }
    if (hosts.count == 0) {
        return nil;
    }

    NSString *name = n != nil ? javaTrim(stripControl(n)) : @"";
    if (name.length > kMaxNameLength) {
        // Do not cut a character (emoji / combined accent) in half
        NSRange keep = [name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, kMaxNameLength)];
        if (keep.length > kMaxNameLength) {
            keep = [name rangeOfComposedCharacterSequenceAtIndex:kMaxNameLength - 1];
            keep = NSMakeRange(0, keep.location);
        }
        name = [name substringWithRange:keep];
    }
    if (name.length == 0) {
        name = hosts[0];
    }

    NineDQrPayload *payload = [[NineDQrPayload alloc] init];
    payload.hosts = hosts;
    payload.port = port;
    payload.pin = pinStr;
    payload.pcName = name;
    *error = NineDQrErrorNone;
    return payload;
}

+ (BOOL)hasPairingScheme:(NSString *)text {
    if (text == nil) {
        return NO;
    }
    return hasPrefixNoCase(text, [NineDQrScheme stringByAppendingString:@":"]) ||
        hasPrefixNoCase(text, [NineDQrLegacyScheme stringByAppendingString:@":"]);
}

+ (BOOL)isLanIPv4:(NSString *)host {
    NSArray<NSString *> *parts = [host componentsSeparatedByString:@"."];
    if (parts.count != 4) {
        return NO;
    }
    int b[4];
    for (int i = 0; i < 4; i++) {
        NSString *octet = parts[i];
        // 0 or [1-9] followed by up to 2 digits (no leading zeros)
        if (!isDigits(octet, 1, 3)) {
            return NO;
        }
        if (octet.length > 1 && [octet characterAtIndex:0] == '0') {
            return NO;
        }
        b[i] = [octet intValue];
        if (b[i] > 255) {
            return NO;
        }
    }
    return b[0] == 10
        || (b[0] == 172 && b[1] >= 16 && b[1] <= 31)
        || (b[0] == 192 && b[1] == 168)
        || (b[0] == 100 && b[1] >= 64 && b[1] <= 127)
        || (b[0] == 169 && b[1] == 254);
}

- (NSString *)hostsForDisplay {
    return [self.hosts componentsJoinedByString:@", "];
}

- (NSString *)addressForHost:(NSString *)host {
    if (self.port == NineDQrDefaultPort) {
        return host;
    }
    return [Utils addressAndPortToAddressPortString:host port:(unsigned short)self.port];
}

- (NSString *)tailscaleAddressForAnsweredHost:(NSString *)answeredHost {
    for (NSString *host in self.hosts) {
        if ([Utils isTailscaleAddress:host] && ![host isEqualToString:answeredHost]) {
            return [self addressForHost:host];
        }
    }
    // Scanned while already on Tailscale: keep that address too, so a later LAN scan
    // (which moves the main address to the LAN) does not lose it
    if ([Utils isTailscaleAddress:answeredHost]) {
        return [self addressForHost:answeredHost];
    }
    return nil;
}

- (NSArray<NSString *> *)lanAddresses {
    NSMutableArray<NSString *> *addresses = [NSMutableArray array];
    for (NSString *host in self.hosts) {
        if ([Utils isPrivateLanAddress:host]) {
            // Always with the port, like the local address a serverinfo reply gives
            [addresses addObject:[Utils addressAndPortToAddressPortString:host port:(unsigned short)self.port]];
        }
    }
    return addresses;
}

@end

#endif
