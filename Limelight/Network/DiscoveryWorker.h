//
//  DiscoveryWorker.h
//  Moonlight
//
//  Created by Diego Waxemberg on 1/2/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "TemporaryHost.h"

@interface DiscoveryWorker : NSOperation

- (id) initWithHost:(TemporaryHost*)host;
- (void) discoverHost;
- (TemporaryHost*) getHost;
// Asks one address for its serverinfo (blocking). YES when this PC (same uuid) answered there;
// the host and its database record are then updated.
- (BOOL) tryAddress:(NSString*)address;

@end
