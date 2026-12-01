#import "DemoSceneDelegate.h"
#import "NewHomeController.h"
#import "RWHealthHomeController.h"

@implementation DemoSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    self.window.rootViewController = [self buildRootViewController];
    [self.window makeKeyAndVisible];
}

- (UIViewController *)buildRootViewController
{
    RWHealthHomeController *homeController = [[RWHealthHomeController alloc] init];
    UINavigationController *homeNavigation = [[UINavigationController alloc] initWithRootViewController:homeController];
    [self configureNavigationController:homeNavigation];
    homeNavigation.tabBarItem.title = NSLocalizedString(@"rw_tab_home", nil);
    homeNavigation.tabBarItem.accessibilityIdentifier = @"demo.tab.home";

    NewHomeController *deviceController = [[NewHomeController alloc] init];
    UINavigationController *deviceNavigation = [[UINavigationController alloc] initWithRootViewController:deviceController];
    [self configureNavigationController:deviceNavigation];
    deviceNavigation.tabBarItem.title = NSLocalizedString(@"rw_tab_device", nil);
    deviceNavigation.tabBarItem.accessibilityIdentifier = @"demo.tab.device";

    if (@available(iOS 13.0, *)) {
        homeNavigation.tabBarItem.image = [UIImage systemImageNamed:@"heart.text.square"];
        deviceNavigation.tabBarItem.image = [UIImage systemImageNamed:@"circle.grid.2x2"];
    }

    UITabBarController *tabBarController = [[UITabBarController alloc] init];
    tabBarController.viewControllers = @[homeNavigation, deviceNavigation];
    tabBarController.tabBar.tintColor = COLOR(@"#3568D4");
    tabBarController.tabBar.backgroundColor = UIColor.whiteColor;
    if (@available(iOS 13.0, *)) {
        UITabBarAppearance *appearance = [[UITabBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = UIColor.whiteColor;
        tabBarController.tabBar.standardAppearance = appearance;
        if (@available(iOS 15.0, *)) {
            tabBarController.tabBar.scrollEdgeAppearance = appearance;
        }
    }
    return tabBarController;
}

- (void)configureNavigationController:(UINavigationController *)navigationController
{
    navigationController.navigationBar.translucent = NO;
    navigationController.navigationBar.barTintColor = UIColor.whiteColor;
    navigationController.navigationBar.tintColor = COLOR(@"#3568D4");
    navigationController.navigationBar.titleTextAttributes = @{NSForegroundColorAttributeName: COLOR(@"#172033")};
    if (@available(iOS 11.0, *)) {
        navigationController.navigationBar.prefersLargeTitles = NO;
    }
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = UIColor.whiteColor;
        appearance.shadowColor = UIColor.clearColor;
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: COLOR(@"#172033")};
        navigationController.navigationBar.standardAppearance = appearance;
        navigationController.navigationBar.compactAppearance = appearance;
        navigationController.navigationBar.scrollEdgeAppearance = appearance;
    }
}

@end
