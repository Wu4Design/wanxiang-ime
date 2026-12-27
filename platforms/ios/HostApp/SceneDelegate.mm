// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "SceneDelegate.h"
#import "MainViewController.h"

@implementation WXSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    MainViewController *vc = [[MainViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];

    NSURL *firstURL = connectionOptions.URLContexts.anyObject.URL;
    if (firstURL) [self handleURL:firstURL];
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
    (void)scene;
    for (UIOpenURLContext *ctx in URLContexts) [self handleURL:ctx.URL];
}

- (void)handleURL:(NSURL *)url {
    UIViewController *root = self.window.rootViewController;
    if ([root isKindOfClass:UINavigationController.class]) {
        root = [(UINavigationController *)root topViewController];
    }
    if ([root isKindOfClass:MainViewController.class]) {
        MainViewController *vc = (MainViewController *)root;
        if ([url.host isEqualToString:@"deploy"]) [vc requestDeploy:YES];
        else if ([url.host isEqualToString:@"model"]) [vc requestModelDownload];
    }
}

@end
