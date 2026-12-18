# APTV

Flutter 直播客户端，支持 Android、macOS 和 Windows。界面参考 APTV 原型，提供频道分组、收藏、四屏播放、节目表、搜索和订阅管理。设置页显示应用版本。

## 使用

启动后加载默认 M3U 订阅。也可以在设置中手动添加 M3U 和 XMLTV 地址，或使用局域网扫码添加。频道可收藏、搜索、切换线路和查看节目单。节目提醒在应用运行时生效。直播源的可用性、节目数据和解码能力取决于源与设备，请使用有权访问的内容。

macOS 支持键盘方向键、回车、Esc 和数字选台。`/` 或 `F` 打开搜索。macOS 播放时按 `P` 切换置顶小窗，系统全屏时需先退出全屏。四屏模式需要足够的网络和解码能力。自定义订阅不会发送到默认源的首帧预览服务。

## 开发与构建

使用 `.flutter-version` 指定的 Flutter 版本，macOS 构建需要 Xcode 和 CocoaPods。依赖版本记录在 `pubspec.lock`。

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build macos --release
flutter build apk --release
```

macOS 产物位于 `build/macos/Build/Products/Release/APTV.app`。本地构建默认没有 Apple 开发者公证，分发到其他 Mac 时需按目标环境进行签名和公证。

## 版本与持续集成

版本在 `pubspec.yaml` 中维护，格式为 `主版本.次版本.修订号+构建号`。运行 `dart run tool/version.dart patch`、`minor` 或 `major` 可递增版本和构建号。更新 `CHANGELOG.md` 后提交并打 `v版本号` 标签。应用设置页读取安装包版本。

GitHub Actions 在 main 推送和 PR 时执行分析与测试，构建工作流生成 Android、macOS 和 Windows 产物。推送版本标签后会创建 GitHub Release。Android 发布签名可通过仓库 secrets 配置，具体变量见 `.github/workflows/build.yml`。正式发布必须安全备份签名密钥，后续更新需要使用同一密钥。

## 数据与限制

订阅、收藏和设置保存在本机，配置码包含订阅地址，应妥善保管。扫码添加使用临时局域网 HTTP 服务，建议在可信网络中使用。macOS 和 Android 平台的组播、硬件解码、开机启动与 DNS 能力受系统和设备限制。预览和节目表依赖外部服务，离线或服务不可用时可能缺失。

## 弱网播放测试

播放器最多预热一个相邻频道，按最近的上下切台方向选择。仅在当前画面正在播放且未缓冲时预热，暂停、发生缓冲或退出播放时释放预热资源。软解或自定义 DNS 模式下不启动相邻频道预热。线路排序参考本机记录的首帧耗时和近期失败，失败后短暂降低优先级。播放发生缓冲时增加缓存，稳定播放后逐步回落。

macOS 可运行 `tool/run_weak_network_benchmark.sh`，需要安装 ffmpeg、Xcode 和 Flutter。该测试生成本地测试视频，通过约 300 毫秒响应延迟、每条连接约 160 kbps 的限速 HTTP 服务运行真实播放器，输出首帧、预热切台、冷切台和失效线路切换耗时。测试素材是本地生成的短视频，并非真实直播源或共享带宽网络模拟。它用于回归比较，结果不代表真实直播源或所有设备的表现。网络不可达、源停止推流或带宽长期低于码率时，不能保证立即播放或完全不卡顿。
