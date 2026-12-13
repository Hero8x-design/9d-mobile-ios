//
//  NineDKeySpec.m
//  Moonlight
//
//  9D Mobile: default definition of one on-screen 9D key.
//

#import "NineDKeySpec.h"

#if TARGET_OS_IOS

@implementation NineDKeySpec

- (instancetype)initWithId:(NSInteger)keyId
                     label:(NSString *)label
                      hint:(NSString *)hint
                        vk:(int)vk
                      kind:(NineDKeyKind)kind
                     group:(NSInteger)group
                         x:(CGFloat)x
                         y:(CGFloat)y
                      size:(CGFloat)size
                    modBit:(uint8_t)modBit {
    self = [super init];
    if (self) {
        _keyId = keyId;
        _label = [label copy];
        _hint = [hint copy];
        _vk = vk;
        _kind = kind;
        _group = group;
        _x = x;
        _y = y;
        _size = size;
        _modBit = modBit;
    }
    return self;
}

- (BOOL)sendsKey {
    return _kind == NineDKeyKindTap || _kind == NineDKeyKindHold;
}

@end

#endif
