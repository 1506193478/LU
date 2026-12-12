# LU

私人媒体库播放器：Bangumi 追番（热门 / 时间表 / 收藏 / 历史 / 搜索）+
Emby/Jellyfin 媒体库、WebDAV 与各家网盘、本地文件与网络链接，统一用
内置播放器（media_kit/mpv）播放。应用本身不提供任何内容，所有媒体都来自
你自己添加的服务器与账号。

## 主线与仓库结构

**Flutter 是主线**，iOS / Android / macOS / Windows / Linux 都从这一套
代码出包：

- `lib/` — Flutter 应用代码（页面、服务、存储）
- `ios/`、`android/`、`macos/`、`windows/`、`linux/`、`web/` — 各平台工程
- `test/` — 单元测试

`capacitor/` 是另一条实验线（Capacitor + Electron 的 Web 实现，含自己的
`www/` 前端与桌面打包脚本），与 Flutter 主线独立演进、互不依赖。日常开发、
发版与问题修复都以 Flutter 为准；Capacitor 目录的改动请单独确认，不要和
Flutter 的提交混在一起。

## 构建与运行

环境：Flutter 3.47.8（见 `pubspec.yaml` 的 `environment.flutter`），
Dart SDK `>=3.10.0 <4.0.0`。iOS 部署目标 15.0。

```bash
flutter pub get
flutter run                 # 连真机/模拟器调试
flutter test                # 单元测试
flutter build ios --release # iOS（需 Xcode 与签名）
flutter build apk --release # Android
```

注意：部分依赖是 git 依赖（media_kit 等），`pub get` 需要能访问 GitHub。

## 液态玻璃与双材质

界面是「双材质」系统，基于开源包
[liquid_glass_widgets](https://pub.dev/packages/liquid_glass_widgets)
1.22.0（自绘实现，不依赖系统 Liquid Glass，所以 iOS 16 也能用）：

- **设置 → 主题 → 液态玻璃** 是总开关。开 = 液态玻璃（折射/透镜/果冻
  形变）；关 = 优化实色/毛玻璃。两种模式**布局、间距、圆角、字号完全
  一致**，只换材质，不会退回旧界面。
- 同页还有「毛玻璃」强度与「轮播毛玻璃背景」两个子开关。
- 底栏、二级导航胶囊、设置页、弹层、菜单、长按面板、播放器控制层都跟随
  总开关即时切换材质；弹层/菜单进出是弹簧形变动画，不是瞬间弹出。
- 系统开启「减弱动态效果」时，形变动画自动降为无动画。

## 资源库与扫码添加

Emby 页签的二级导航是「首页 / 资源库 / 搜索 / 设置 / 管理」。
资源库支持网格/列表切换、长按卡片打开液态玻璃上下文面板（打开、测试
连接/延迟、切换线路、重命名、管理/编辑、删除），卡片状态点表示连接状态
（绿=已测通、红=连不上、灰=未检测），右下角是延迟或最近使用时间。

右上角扫码按钮可扫服务器二维码添加，认得：普通 `http(s)://` 地址、
`emby://` / `jellyfin://` / `webdav://`、以及
`{"server": "...", "username": "...", "password": "..."}` 这类 JSON。
扫码只是**预填添加表单**，确认后保存时仍会真实登录验证。相机不可用
（桌面端、权限被拒）时可手动粘贴二维码内容。iOS 首次扫码会请求相机
权限（`NSCameraUsageDescription`），Android 同理（`CAMERA`）。

## 离线缓存与下拉刷新

热门、时间表（按季度）、Emby 首页有本地快照（Hive，带时间戳）：
打开先显示上次内容、后台刷新；刷新失败保留缓存并显示「显示 X 前的
缓存」提示条可重试；只有从没拉到过且刷新失败才是错误态。热门、时间线、
收藏、历史、资源库、Emby 搜索结果等主列表都支持下拉刷新。

## Emby 画中画（PiP）说明

iOS 画中画走原生桥（`ios/Runner/AppDelegate.swift` 的
`EmbyPipController`）：mpv 纹理挂不了 `AVPictureInPictureController`，
所以进入 PiP 时由 AVPlayer 接管一条 AVPlayer 能解的地址（HLS/MP4），
退出时把位置/播放状态回传给 Dart 播放器续播。mkv 等 AVPlayer 解不了的
格式会回退到服务器 HLS 转码地址；服务器不支持转码时 PiP 会明确报错，
不会假装启动。真机验证时请确认系统设置里已开启画中画。

## 凭据与第三方授权说明

- 服务器密码、Emby token、网盘 token 等凭据存放在系统安全存储
  （iOS/macOS Keychain、Android KeyStore 加密），不落 Hive 明文；
  安全存储不可用时才回退明文并在日志中提示。
- 网盘接入方式各家不同：123 云盘账号密码、115 扫码、阿里/百度/
  OneDrive/Dropbox 目前是**粘贴各家开放平台签发的 access token**
  （这些家的 OAuth 需要应用方自备注册的 client_id，仓库里没有内置
  凭据占位以外的任何密钥；接入正式 OAuth 时把 client_id 等配置填入
  对应实现并走系统浏览器授权回跳）。光鸭云盘暂无公开接口，只能保存
  账号。网盘侧没有搜索接口，所以搜索页只搜媒体库，不提供网盘搜索入口。
- Bangumi 同步、WebDAV 同步等账号都在各自设置页填写，互不混用。

## 许可证

见 `LICENSE`；第三方组件许可证见 `licenses/`。
