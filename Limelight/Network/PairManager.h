//
//  PairManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "HttpManager.h"

@protocol PairCallback <NSObject>

- (void) startPairing:(NSString*)PIN;
- (void) pairSuccessful:(NSData*)serverCert;
- (void) pairFailed:(NSString*)message;
- (void) alreadyPaired;

@end

// pairFailed: messages the UI may react to
FOUNDATION_EXPORT NSString* const PairManagerIncorrectPinError;
FOUNDATION_EXPORT NSString* const PairManagerBusyError;

@interface PairManager : NSOperation
- (id) initWithManager:(HttpManager*)httpManager clientCert:(NSData*)clientCert callback:(id<PairCallback>)callback;
// 9D Mobile: pair with a PIN the host already knows (from the launcher's QR code)
// instead of a random one. presetPin = nil behaves like the initializer above.
- (id) initWithManager:(HttpManager*)httpManager clientCert:(NSData*)clientCert callback:(id<PairCallback>)callback presetPin:(NSString*)presetPin;
// 9D Mobile: same, plus the device name to send for a pairing WITHOUT a preset PIN
// (read UIDevice.currentDevice.name on the main thread and pass it here).
// With a preset PIN the name is always "9DMobile": the 9D launcher answers only that name
// by itself. Without one the phone's own name is sent, so the launcher never answers it
// automatically and the user types the PIN in the launcher. deviceName = nil: read here.
- (id) initWithManager:(HttpManager*)httpManager clientCert:(NSData*)clientCert callback:(id<PairCallback>)callback presetPin:(NSString*)presetPin deviceName:(NSString*)deviceName;
@end
