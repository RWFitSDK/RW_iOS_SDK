#import "AppDelegate.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [self initBleSDK];
    return YES;
}

- (UIInterfaceOrientationMask)application:(UIApplication*)application supportedInterfaceOrientationsForWindow:(UIWindow*)window{
    return UIInterfaceOrientationMaskPortrait;//默认全局不支持横屏
}

- (void)initBleSDK{
    [DHBleCentralManager setLogStatus:YES];
    //可在任意连接发生前提前设置；Demo使用4567测试设备密码认证。
    [DHBleCommand prepareAutoPassword:@"4567"];
    //Demo里工具类初始化,可选择;
    [DHBluetoothManager shareInstance];
    [DHBleCentralManager initWithServiceUuids:@[]];

//    [DHBleCommand preparePasswordReset:@"2345"];
}

@end
