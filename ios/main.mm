#import <UIKit/UIKit.h>
#include <signal.h>
#import "Launcher.h"
#import "Link.h"
#import "Theme.h"

@interface IDSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation IDSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)s options:(UISceneConnectionOptions *)o {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    _window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    _window.rootViewController = [IDLauncherController new];
    [IDTheme.shared applyTo:_window];
    [_window makeKeyAndVisible];
}
- (void)sceneWillEnterForeground:(UIScene *)s {
    if (!IDStore.shared.current) return;  // izin jaringan lokal baru diminta saat memang dibutuhkan
    [IDDiscovery.shared start];
    if (!IDLink.shared.connection) [IDLink.shared connect];
}
- (void)sceneDidEnterBackground:(UIScene *)s {
    // iOS akan membekukan soket. Tutup dengan rapi; beri waktu server di Android memulihkan setelannya.
    __block UIBackgroundTaskIdentifier t = [UIApplication.sharedApplication beginBackgroundTaskWithExpirationHandler:^{
        [UIApplication.sharedApplication endBackgroundTask:t];
        t = UIBackgroundTaskInvalid;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) {
            [IDLink.shared disconnect];
            [IDDiscovery.shared stop];
        }
        if (t == UIBackgroundTaskInvalid) return;
        [UIApplication.sharedApplication endBackgroundTask:t];
        t = UIBackgroundTaskInvalid;
    });
}
@end

@interface IDAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation IDAppDelegate
- (UISceneConfiguration *)application:(UIApplication *)a configurationForConnectingSceneSession:(UISceneSession *)s options:(UISceneConnectionOptions *)o {
    UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:nil sessionRole:s.role];
    c.delegateClass = IDSceneDelegate.class;
    return c;
}
@end

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(IDAppDelegate.class));
    }
}
