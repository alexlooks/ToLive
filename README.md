# ToLive

ToLive 是一个 macOS 15+ 原生 SwiftUI 工具：选择本地视频、截取一段短片并导入 macOS“照片”图库。通过 iCloud 照片同步后，可在同一 Apple 账户的 iPhone 上使用。

## 当前 MVP

- 导入 MP4、MOV、M4V
- 选择片段的起点和时长（最长 3 秒）
- 生成 JPEG 封面与 H.264/AAC MOV
- 为资源写入同一 Live Photo content identifier
- 使用 Photos 框架作为“静态照片 + 配对视频”导入图库

## iPhone 版

项目同时包含原生 iOS Target：[ToLiveiOS.xcodeproj](ToLiveiOS.xcodeproj)。它在 iPhone 上直接从照片中选择视频，完全在本地生成资源，再使用 Photos 的 `.photo` 与 `.pairedVideo` 资源接口存入相册。

1. 在 Xcode 打开 `ToLiveiOS.xcodeproj`。
2. 连接自己的 iPhone，在 Target 的 Signing & Capabilities 中选择你的 `Personal Team`。
3. 选择手机作为 Run Destination 后运行。免费 Personal Team 可用于自己的设备测试，签名有效期为 7 天。

当前最低系统版本是 iOS 18。已完成 iPhone Simulator 与 iPhoneOS arm64 编译；照片图库写入和最终 Live Photo 识别必须在连接的真机上验证。

## 开发运行

1. 安装完整 Xcode（当前机器仅有 Command Line Tools，无法构建 macOS App bundle）。
2. 在 Xcode 中打开本目录的 `Package.swift`。
3. 选择自己的 `Personal Team`，并在目标的 Info 设置中加入 `ToLive/Info.plist` 里的照片图库用途说明。
4. 运行后授予“仅添加照片”权限。

免费 Personal Team 可以将应用安装到自己的设备用于测试；若要面向他人分发，需要另行处理签名、公证或 App Store 发布。

## 注意

Live Photo 的文件结构与 iOS 的接受条件并非完整公开。ToLive 将封面与视频作为配对资源写入 Photos，并在写入前加入匹配的 content identifier。请在目标 macOS/iOS 版本验证导入后的实况与锁屏兼容性。
