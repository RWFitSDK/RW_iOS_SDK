# RW iOS SDK

RWFit iOS BLE SDK — 用于智能戒指/手环设备的蓝牙通信开发套件。

RWFit iOS BLE SDK — Bluetooth communication SDK for smart ring/band devices.

## 文档 / Documentation

- [中文文档](doc/blesdkios_zh.md)
- [English Documentation](doc/blesdkios_en.md)

## SDK 集成 / Integration

**RW_SDK_V2_261215** · [DHBleSDK.xcframework](Frameworks/DHBleSDK.xcframework)

将 `DHBleSDK.xcframework` 添加到工程，设置为 **Do Not Embed**。同一份库支持真机和模拟器，OTA 升级无需额外依赖。

Add `DHBleSDK.xcframework` to your project and select **Do Not Embed**. The same framework supports devices and simulators. OTA updates require no additional dependencies.

## 运行 Demo / Run the Demo

在 `RW_SDK_DEMO` 目录执行 `pod install`，用 Xcode 打开 [DHBleSDKDemo.xcworkspace](RW_SDK_DEMO/DHBleSDKDemo.xcworkspace)，等待 Swift Package Manager 解析完成后在真机上运行。Demo 使用 ZIPFoundation 压缩和分享日志。

Run `pod install` in `RW_SDK_DEMO`, open [DHBleSDKDemo.xcworkspace](RW_SDK_DEMO/DHBleSDKDemo.xcworkspace) in Xcode, and let Swift Package Manager resolve dependencies before running on a physical device. The Demo uses ZIPFoundation to compress and share logs.

## Demo 展示 / Demo Preview

<p align="center">
  <img src="doc/demo-health-data.png" alt="RW iOS SDK health data Demo" width="45%" />
  <img src="doc/demo-device-features.png" alt="RW iOS SDK device features Demo" width="45%" />
</p>

## License

[MIT License](LICENSE)
