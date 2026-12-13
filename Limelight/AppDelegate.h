//
//  AppDelegate.h
//  Moonlight
//
//  Created by Diego Waxemberg on 1/17/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import <UIKit/UIKit.h>

@interface AppDelegate : UIResponder <UIApplicationDelegate>

@property (strong, nonatomic) UIWindow *window;
@property (strong, nonatomic) NSString *pcUuidToLoad;
@property (strong, nonatomic) void (^shortcutCompletionHandler)(BOOL);

// 9D Mobile: ninedm:// (or 9dm://) pair link waiting for the PC list screen, or nil
@property (strong, nonatomic) NSString *nineDPendingQrLink;
// 9D Mobile: the app was opened by a link or a shortcut, not from its icon (no auto start)
@property (nonatomic) BOOL nineDOpenedWithAction;

@property (readonly, strong, nonatomic) NSManagedObjectContext *managedObjectContext;
@property (readonly, strong, nonatomic) NSManagedObjectModel *managedObjectModel;
@property (readonly, strong, nonatomic) NSPersistentStoreCoordinator *persistentStoreCoordinator;

- (void)saveContext;
- (NSURL *)applicationDocumentsDirectory;
- (NSURL*) getStoreURL;

@end

// 9D Mobile: posted on the main thread when nineDPendingQrLink is set
FOUNDATION_EXPORT NSString *const NineDQrLinkNotification;

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>

@property (strong, nonatomic) UIWindow *window;

@end
