//
//  NineDFrame.m
//  Moonlight
//
//  9D Mobile: the game frame chosen before each fresh launch of the 9D game.
//

#import "NineDFrame.h"

#if TARGET_OS_IOS

#import "NineDKeyDefaults.h"

NSString *const NineDFrameFit = @"fit";
NSString *const NineDRunningAppNotedNotification = @"NineDRunningAppNoted";

// How long a picker request (resume that found no game) waits for the PC list screen
static const NSTimeInterval kNineDPickerRequestMaxAge = 60.0;

// In memory only, guarded by @synchronized(NineDFrameNotes()):
// "run_" + PC uuid -> app id ("0" = none); "pick_" + PC uuid -> @[app id, NSDate]
static NSMutableDictionary *NineDFrameNotes(void) {
    static NSMutableDictionary *notes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        notes = [NSMutableDictionary dictionary];
    });
    return notes;
}

// NSUserDefaults keys: + PC uuid (last choice), + PC uuid + "_" + app id (session frame)
static NSString *const kNineDFrameLastPrefix = @"9d_frame_last_";
static NSString *const kNineDFrameSessionPrefix = @"9d_frame_session_";

// Limits of a valid exact frame (same as the launcher's check)
static const int kNineDFrameMinWidth = 1024;
static const int kNineDFrameMaxWidth = 7680;
static const int kNineDFrameMinHeight = 720;
static const int kNineDFrameMaxHeight = 4320;

// Picker sizes with the shape shown next to them (1366x768 is shown as 16:9 like on PCs)
static NSArray<NSArray<NSString *> *> *NineDFrameTable(void) {
    return @[
        @[@"1024x768", @"4:3"],
        @[@"1280x720", @"16:9"],
        @[@"1280x800", @"16:10"],
        @[@"1280x1024", @"5:4"],
        @[@"1366x768", @"16:9"],
        @[@"1440x900", @"16:10"],
        @[@"1600x900", @"16:9"],
        @[@"1680x1050", @"16:10"],
        @[@"1920x1080", @"16:9"],
    ];
}

@implementation NineDFrame

+ (NSArray<NSString *> *)frameSizes {
    NSMutableArray<NSString *> *sizes = [NSMutableArray array];
    for (NSArray<NSString *> *row in NineDFrameTable()) {
        [sizes addObject:row[0]];
    }
    return sizes;
}

+ (BOOL)parseFrame:(NSString *)frame width:(int *)width height:(int *)height {
    if (![frame isKindOfClass:[NSString class]]) {
        return NO;
    }
    NSArray<NSString *> *parts = [frame componentsSeparatedByString:@"x"];
    if (parts.count != 2) {
        return NO;
    }
    int w = [parts[0] intValue];
    int h = [parts[1] intValue];
    // Exactly "<digits>x<digits>" (intValue would also accept "12ab" or " 12")
    if (![frame isEqualToString:[NSString stringWithFormat:@"%dx%d", w, h]]) {
        return NO;
    }
    if (w < kNineDFrameMinWidth || w > kNineDFrameMaxWidth ||
        h < kNineDFrameMinHeight || h > kNineDFrameMaxHeight ||
        w <= h || (w % 2) != 0 || (h % 2) != 0) {
        return NO;
    }
    if (width != NULL) {
        *width = w;
    }
    if (height != NULL) {
        *height = h;
    }
    return YES;
}

+ (BOOL)isValidFrame:(NSString *)frame {
    if (![frame isKindOfClass:[NSString class]]) {
        return NO;
    }
    return [frame isEqualToString:NineDFrameFit] || [self parseFrame:frame width:NULL height:NULL];
}

+ (NSString *)titleForFrame:(NSString *)frame {
    int w = 0, h = 0;
    if (![self parseFrame:frame width:&w height:&h]) {
        return NineDText(@"frame_fit");
    }
    NSString *shape = nil;
    for (NSArray<NSString *> *row in NineDFrameTable()) {
        if ([row[0] isEqualToString:frame]) {
            shape = row[1];
            break;
        }
    }
    if (shape == nil) {
        return [NSString stringWithFormat:@"%d × %d", w, h];
    }
    return [NSString stringWithFormat:@"%d × %d  (%@)", w, h, shape];
}

#pragma mark - Stored choices

+ (NSString *)lastChoiceKeyForPc:(NSString *)pcUuid {
    if (pcUuid.length == 0) {
        return nil;
    }
    return [kNineDFrameLastPrefix stringByAppendingString:pcUuid];
}

+ (NSString *)sessionKeyForPc:(NSString *)pcUuid appId:(NSString *)appId {
    if (pcUuid.length == 0 || appId.length == 0) {
        return nil;
    }
    return [NSString stringWithFormat:@"%@%@_%@", kNineDFrameSessionPrefix, pcUuid, appId];
}

+ (NSString *)storedFrameForKey:(NSString *)key {
    if (key == nil) {
        return nil;
    }
    NSString *value = [[NSUserDefaults standardUserDefaults] stringForKey:key];
    return [self isValidFrame:value] ? value : nil;
}

+ (void)storeFrame:(NSString *)frame forKey:(NSString *)key {
    if (key == nil) {
        return;
    }
    if ([self isValidFrame:frame]) {
        [[NSUserDefaults standardUserDefaults] setObject:frame forKey:key];
    }
    else {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    }
}

+ (NSString *)lastChoiceForPc:(NSString *)pcUuid {
    return [self storedFrameForKey:[self lastChoiceKeyForPc:pcUuid]];
}

+ (void)setLastChoice:(NSString *)frame forPc:(NSString *)pcUuid {
    [self storeFrame:frame forKey:[self lastChoiceKeyForPc:pcUuid]];
}

+ (NSString *)sessionFrameForPc:(NSString *)pcUuid appId:(NSString *)appId {
    return [self storedFrameForKey:[self sessionKeyForPc:pcUuid appId:appId]];
}

+ (void)setSessionFrame:(NSString *)frame forPc:(NSString *)pcUuid appId:(NSString *)appId {
    [self storeFrame:frame forKey:[self sessionKeyForPc:pcUuid appId:appId]];
}

+ (void)clearSessionFrameForPc:(NSString *)pcUuid appId:(NSString *)appId {
    [self storeFrame:nil forKey:[self sessionKeyForPc:pcUuid appId:appId]];
}

#pragma mark - Running app / picker request notes

+ (void)noteRunningApp:(NSString *)appId forPc:(NSString *)pcUuid {
    if (pcUuid.length == 0) {
        return;
    }
    NSString *value = appId.length > 0 ? appId : @"0";
    NSMutableDictionary *notes = NineDFrameNotes();
    @synchronized (notes) {
        notes[[@"run_" stringByAppendingString:pcUuid]] = value;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:NineDRunningAppNotedNotification object:nil];
    });
}

+ (NSString *)takeNotedRunningAppForPc:(NSString *)pcUuid {
    if (pcUuid.length == 0) {
        return nil;
    }
    NSString *key = [@"run_" stringByAppendingString:pcUuid];
    NSMutableDictionary *notes = NineDFrameNotes();
    @synchronized (notes) {
        NSString *value = notes[key];
        [notes removeObjectForKey:key];
        return value;
    }
}

+ (void)requestPickerForPc:(NSString *)pcUuid appId:(NSString *)appId {
    if (pcUuid.length == 0 || appId.length == 0) {
        return;
    }
    NSMutableDictionary *notes = NineDFrameNotes();
    @synchronized (notes) {
        notes[[@"pick_" stringByAppendingString:pcUuid]] = @[appId, [NSDate date]];
    }
}

+ (BOOL)takePickerRequestForPc:(NSString *)pcUuid appId:(NSString **)appId {
    if (pcUuid.length == 0) {
        return NO;
    }
    NSString *key = [@"pick_" stringByAppendingString:pcUuid];
    NSArray *request = nil;
    NSMutableDictionary *notes = NineDFrameNotes();
    @synchronized (notes) {
        request = notes[key];
        [notes removeObjectForKey:key];
    }
    if (request.count != 2 || -[(NSDate *)request[1] timeIntervalSinceNow] > kNineDPickerRequestMaxAge) {
        return NO;
    }
    if (appId != NULL) {
        *appId = request[0];
    }
    return YES;
}

#pragma mark - Picker

+ (UIAlertController *)presentPickerFrom:(UIViewController *)presenter
                              sourceView:(UIView *)sourceView
                                  pcUuid:(NSString *)pcUuid
                              completion:(void (^)(NSString *frame))completion {
    if (presenter == nil) {
        return nil;
    }

    // First time on this PC: today's way is pre-selected
    NSString *selected = [self lastChoiceForPc:pcUuid];
    if (selected == nil) {
        selected = NineDFrameFit;
    }

    NSString *message = [NSString stringWithFormat:@"%@\n\n%@", NineDText(@"frame_explain"), NineDText(@"frame_fit_detail")];
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:NineDText(@"frame_title")
                                                                    message:message
                                                             preferredStyle:UIAlertControllerStyleActionSheet];

    // iPad: frames of the screen's own shape (1024 x 768 on a 4:3 iPad) fill it without bars
    // like "Fit": say so next to them
    CGFloat screenShape = 0;
    if (NineDIsPad()) {
        UIWindow *window = presenter.view.window;
        CGSize screenSize = window != nil ? window.bounds.size : presenter.view.bounds.size;
        if (screenSize.width > 0 && screenSize.height > 0) {
            screenShape = MAX(screenSize.width, screenSize.height) / MIN(screenSize.width, screenSize.height);
        }
    }

    NSMutableArray<NSString *> *choices = [NSMutableArray arrayWithObject:NineDFrameFit];
    [choices addObjectsFromArray:[self frameSizes]];
    for (NSString *choice in choices) {
        NSString *title = [self titleForFrame:choice];
        int frameWidth = 0, frameHeight = 0;
        if (screenShape > 0 && [self parseFrame:choice width:&frameWidth height:&frameHeight] &&
            fabs((CGFloat)frameWidth / frameHeight - screenShape) < 0.02 * screenShape) {
            title = [NSString stringWithFormat:@"%@ · %@", title, NineDText(@"frame_matches_screen")];
        }
        if ([choice isEqualToString:selected]) {
            // Action sheets have no preferred action: mark the last choice
            title = [@"✓ " stringByAppendingString:title];
        }
        [picker addAction:[UIAlertAction actionWithTitle:title
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *action) {
            if (completion != nil) {
                completion(choice);
            }
        }]];
    }
    // Also called when a tap outside the iPad popover dismisses the sheet
    [picker addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_quit_cancel")
                                               style:UIAlertActionStyleCancel
                                             handler:^(UIAlertAction *action) {
        if (completion != nil) {
            completion(nil);
        }
    }]];

    // Required on iPad (action sheets are popovers there)
    // Anchored to the presenter's view (at the game cell's place): the cell itself may be
    // replaced while the sheet is open (the app grid reloads), which would leave the arrow
    // pointing at nothing
    UIPopoverPresentationController *popover = picker.popoverPresentationController;
    if (popover != nil) {
        UIView *host = presenter.view;
        popover.sourceView = host;
        if (sourceView != nil && sourceView.window != nil && host.window != nil) {
            CGRect cell = [sourceView convertRect:sourceView.bounds toView:host];
            popover.sourceRect = CGRectMake(CGRectGetMidX(cell), CGRectGetMidY(cell), 1.0, 1.0);
        }
        else {
            popover.sourceRect = CGRectMake(host.bounds.size.width / 2.0, host.bounds.size.height / 2.0, 1.0, 1.0);
            popover.permittedArrowDirections = 0;
        }
    }

    [presenter presentViewController:picker animated:YES completion:nil];
    return picker;
}

@end

#endif
