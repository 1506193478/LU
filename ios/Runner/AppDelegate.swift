import UIKit
import Flutter
import AVKit
import AVFoundation
import app_links
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Unclaimed URLs make Flutter replay launch callbacks to legacy plugins,
        // registering flutter_foreground_task's background task twice.
        // 追番更新本地通知：前台展示与点击回调需要 delegate。
        if #available(iOS 10.0, *) {
            UNUserNotificationCenter.current().delegate =
                self as? UNUserNotificationCenterDelegate
        }
        AppLinks.shared.urlHandledCallBack = { url in
            url.scheme?.lowercased() == "kazumi"
        }
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

        let channel = FlutterMethodChannel(
            name: "com.predidit.kazumi/intent",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        channel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
            if call.method == "openWithReferer" {
                guard let args = call.arguments else { return }
                if let myArgs = args as? [String: Any],
                   let url = myArgs["url"] as? String,
                   let referer = myArgs["referer"] as? String {
                    self?.openVideoWithReferer(url: url, referer: referer)
                }
                result(nil)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }

        let storageChannel = FlutterMethodChannel(
            name: "com.predidit.kazumi/storage",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        storageChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
            if call.method == "getAvailableStorage" {
                do {
                    let attrs = try FileManager.default.attributesOfFileSystem(
                        forPath: NSHomeDirectory()
                    )
                    if let freeSize = attrs[.systemFreeSize] as? Int64 {
                        result(freeSize)
                    } else {
                        result(-1)
                    }
                } catch {
                    result(-1)
                }
            } else {
                result(FlutterMethodNotImplemented)
            }
        }

        let castChannel = FlutterMethodChannel(
            name: "com.predidit.kazumi/cast",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        castChannel.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
            if call.method == "openRoutePicker" {
                result(NSNumber(value: self?.showRoutePicker() ?? false))
            } else {
                result(FlutterMethodNotImplemented)
            }
        }

        // Emby 画中画：media_kit/mpv 纹理挂不了 AVPictureInPictureController，
        // 由 EmbyPipController 用 AVPlayer 另开 HLS 流接管，退出时同步回 Dart。
        let pipChannel = FlutterMethodChannel(
            name: "com.predidit.kazumi/emby_pip",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        EmbyPipController.shared.channel = pipChannel
        pipChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
            switch call.method {
            case "isSupported":
                result(NSNumber(value: AVPictureInPictureController.isPictureInPictureSupported()))
            case "start":
                guard let args = call.arguments as? [String: Any],
                      let urlString = args["url"] as? String,
                      !urlString.isEmpty else {
                    result(FlutterError(code: "bad_args", message: "画中画地址为空", details: nil))
                    return
                }
                let headers = args["headers"] as? [String: String] ?? [:]
                let positionMs = (args["positionMs"] as? NSNumber)?.doubleValue ?? 0
                let playing = (args["playing"] as? NSNumber)?.boolValue ?? true
                let rate = (args["rate"] as? NSNumber)?.floatValue ?? 1.0
                EmbyPipController.shared.start(
                    urlString: urlString,
                    headers: headers,
                    positionSeconds: positionMs / 1000.0,
                    playing: playing,
                    rate: rate,
                    result: result
                )
            case "stop":
                EmbyPipController.shared.stop()
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }

        // 本地媒体：封面抽帧/时长探测 + 文件夹挂载（security-scoped
        // bookmark）。Dart 侧见 lib/pages/emby/local_media/。
        let localMediaChannel = FlutterMethodChannel(
            name: "com.predidit.kazumi/local_media",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        localMediaChannel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
            LuLocalMediaController.shared.handle(call, result: result)
        }
    }

    // 系统自带的 AirPlay 设备列表。AVRoutePickerView 没有公开的直接弹出方法，
    // 只能把它临时挂到 window 上再触发它内部按钮的点击。
    private func showRoutePicker() -> Bool {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let window = windowScene.windows.first else {
            return false
        }
        let picker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.alpha = 0.01
        window.addSubview(picker)
        var tapped = false
        for subview in picker.subviews {
            if let button = subview as? UIButton {
                button.sendActions(for: .touchUpInside)
                tapped = true
                break
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            picker.removeFromSuperview()
        }
        return tapped
    }

    // TODO: ADD VLC SUPPORT
    // VLC can be downloaded from iOS App Store, but don't know how to build selectable app lists, while checking if it is installled.
    // VLC supports more video formats than AVPlayer but does not support referer while AVPlayer does
    private func openVideoWithReferer(url: String, referer: String) {
        guard let videoUrl = URL(string: url) else { return }

        let headers: [String: String] = [
            "Referer": referer,
        ]
        let asset = AVURLAsset(url: videoUrl, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let playerItem = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: playerItem)
        let playerViewController = AVPlayerViewController()
        playerViewController.player = player
        playerViewController.videoGravity = AVLayerVideoGravity.resizeAspect

        // Use UIScene API instead of deprecated keyWindow
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootViewController = windowScene.windows.first?.rootViewController else {
            return
        }

        rootViewController.present(playerViewController, animated: true) {
            playerViewController.player?.play()
        }

//        guard let appURL = URL(string: "vlc-x-callback://x-callback-url/stream?url=" + url) else {
//            return
//        }
//        if UIApplication.shared.canOpenURL(appURL) && referer.isEmpty {
//            UIApplication.shared.open(appURL, options: [:], completionHandler: nil)
//        }
    }
}

// MARK: - Emby 画中画
//
// 为什么需要这一层：Emby 播放走 media_kit/mpv，画面是 Flutter 纹理；
// AVPictureInPictureController 只能挂 AVPlayerLayer（或 iOS 15+ 的
// AVSampleBufferDisplayLayer，mpv 的帧拿不到），纹理挂不上去——这就是
// iOS 画中画此前从来起不来的根因（原生层根本没有 PiP 实现，Dart 侧也
// 没有入口）。这里用 AVPlayer 另开一条 HLS 流（Dart 侧保证给的是
// AVPlayer 能解的地址）接管播放，退出 PiP 时把位置/播放状态回传 Dart
// 同步回 mpv。
//
// 前置条件（已核对）：Info.plist 已有 UIBackgroundModes=audio；
// 启动时把 AVAudioSession 设为 .playback 并激活。
final class EmbyPipController: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = EmbyPipController()

    var channel: FlutterMethodChannel?

    private var player: AVPlayer?
    private var playerLayer: AVPlayerLayer?
    private var pipController: AVPictureInPictureController?
    private var statusObservation: NSKeyValueObservation?
    private var pendingResult: FlutterResult?
    private var pendingPlaying = true
    private var pendingRate: Float = 1.0
    private var startTimeout: DispatchWorkItem?
    private var didStart = false

    private override init() { super.init() }

    func start(
        urlString: String,
        headers: [String: String],
        positionSeconds: Double,
        playing: Bool,
        rate: Float,
        result: @escaping FlutterResult
    ) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            result(FlutterError(
                code: "unsupported",
                message: "当前设备不支持画中画（请在系统设置里开启画中画）",
                details: nil
            ))
            return
        }
        // 本地文件可能是裸路径；远程地址直接用。
        let url: URL?
        if urlString.hasPrefix("/") {
            url = URL(fileURLWithPath: urlString)
        } else {
            url = URL(string: urlString)
        }
        guard let mediaURL = url else {
            result(FlutterError(code: "bad_url", message: "画中画地址无效", details: nil))
            return
        }
        // AVPlayer 解不了的容器直接明说，不静默失败。HLS/MP4/MOV 放行；
        // 无扩展名的 Emby 直连地址 Dart 侧已换成 HLS，不会走到这里。
        let ext = mediaURL.pathExtension.lowercased()
        let unsupported: Set<String> = ["mkv", "avi", "flv", "rmvb", "rm", "wmv", "mpg", "mpeg", "webm"]
        if unsupported.contains(ext) {
            result(FlutterError(
                code: "unsupported_format",
                message: "该格式（.\(ext)）不支持画中画，换一条 HLS/MP4 片源再试",
                details: nil
            ))
            return
        }

        cleanup(notify: false)
        pendingResult = result
        pendingPlaying = playing
        pendingRate = rate > 0 ? rate : 1.0
        didStart = false

        // PiP 要求音频会话为 playback 且已激活。
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            failStart(message: "音频会话激活失败：\(error.localizedDescription)")
            return
        }

        let asset = AVURLAsset(
            url: mediaURL,
            options: headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        )
        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.allowsExternalPlayback = false
        player = avPlayer

        // AVPlayerLayer 必须在视图层级里 PiP 才可能。挂一个 1×1、
        // 近乎透明的层到 key window，避免盖住 Flutter 画面。
        guard let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene }).first,
              let window = windowScene.windows.first(where: { $0.isKeyWindow })
                ?? windowScene.windows.first else {
            failStart(message: "找不到可挂载画中画的窗口")
            return
        }
        let layer = AVPlayerLayer(player: avPlayer)
        layer.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        layer.opacity = 0.01
        layer.videoGravity = .resizeAspect
        window.layer.addSublayer(layer)
        playerLayer = layer

        guard let controller = AVPictureInPictureController(playerLayer: layer) else {
            failStart(message: "画中画控制器创建失败")
            return
        }
        controller.delegate = self
        if #available(iOS 14.0, *) {
            controller.canStartPictureInPictureAutomaticallyFromInline = true
        }
        pipController = controller

        // 等 item ready、seek 到 mpv 当前位置并起播后，再检查 possible 并启动。
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            guard let self = self else { return }
            switch observedItem.status {
            case .readyToPlay:
                self.statusObservation?.invalidate()
                self.statusObservation = nil
                let target = CMTime(seconds: max(0, positionSeconds), preferredTimescale: 600)
                avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        if self.pendingPlaying {
                            avPlayer.playImmediately(atRate: self.pendingRate)
                        }
                        self.beginPictureInPicture()
                    }
                }
            case .failed:
                let message = observedItem.error?.localizedDescription ?? "未知错误"
                DispatchQueue.main.async {
                    self.failStart(message: "画中画流加载失败：\(message)")
                }
            default:
                break
            }
        }

        // 超时兜底：8 秒还没 ready 就报错并恢复 mpv，不让用户干等。
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, !self.didStart, self.pendingResult != nil else { return }
            self.failStart(message: "画中画启动超时，请检查网络后重试")
        }
        startTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
    }

    private func beginPictureInPicture() {
        guard let controller = pipController else {
            failStart(message: "画中画控制器已释放")
            return
        }
        // possible 依赖 item ready + 正在播放 + layer 在层级里；
        // 刚 play 时可能还没翻真，给它一点时间重试几次。
        attemptStart(controller: controller, retriesLeft: 10)
    }

    private func attemptStart(controller: AVPictureInPictureController, retriesLeft: Int) {
        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
            startTimeout?.cancel()
            startTimeout = nil
            pendingResult?(nil)
            pendingResult = nil
            return
        }
        if retriesLeft <= 0 {
            failStart(message: "系统暂不允许开启画中画（可能未在设置中开启，或当前流未就绪）")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self, self.pipController === controller else { return }
            self.attemptStart(controller: controller, retriesLeft: retriesLeft - 1)
        }
    }

    func stop() {
        if let controller = pipController, controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            cleanup(notify: true)
        }
    }

    private func failStart(message: String) {
        startTimeout?.cancel()
        startTimeout = nil
        if let result = pendingResult {
            pendingResult = nil
            cleanup(notify: false)
            result(FlutterError(code: "pip_failed", message: message, details: nil))
        } else {
            cleanup(notify: false)
            channel?.invokeMethod("onPipFailed", arguments: ["message": message])
        }
    }

    private func cleanup(notify: Bool) {
        startTimeout?.cancel()
        startTimeout = nil
        statusObservation?.invalidate()
        statusObservation = nil
        let positionMs: Int
        let wasPlaying: Bool
        if let avPlayer = player {
            let seconds = avPlayer.currentTime().seconds
            positionMs = seconds.isFinite ? Int(seconds * 1000) : 0
            wasPlaying = avPlayer.rate != 0
            avPlayer.pause()
            avPlayer.replaceCurrentItem(with: nil)
        } else {
            positionMs = 0
            wasPlaying = false
        }
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
        pipController?.delegate = nil
        pipController = nil
        player = nil
        if notify {
            channel?.invokeMethod("onPipStopped", arguments: [
                "positionMs": positionMs,
                "playing": wasPlaying,
            ])
        }
        didStart = false
    }

    // MARK: AVPictureInPictureControllerDelegate

    func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        didStart = true
        channel?.invokeMethod("onPipStarted", arguments: nil)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        failStart(message: "画中画启动失败：\(error.localizedDescription)")
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // Flutter 播放器页一直都在，通知 Dart 同步状态后立即确认恢复。
        channel?.invokeMethod("restoreUserInterface", arguments: nil)
        completionHandler(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        cleanup(notify: true)
    }
}


// MARK: - 本地媒体（封面抽帧 / 文件夹挂载）
//
// 通道 com.predidit.kazumi/local_media，Dart 侧协议见
// lib/pages/emby/local_media/local_media_native.dart。
//
// 挂载：UIDocumentPicker 选目录（asCopy=false）→ security-scoped
// bookmark 存 UserDefaults（id -> name/scope/bookmark base64），
// 重启后 resolvingBookmarkData 恢复，startAccessing 引用计数管理，
// Dart 浏览页持有期间播放器（mpv 按路径读文件）scope 一直有效。
// bookmark 失效（stale 且读不到）回报 stale/accessible=false，
// Dart 提示重新选择。AVFoundation 解不了的容器（mkv 等）抽帧/时长
// 失败回报 thumbnail=false/durationMs=-1，Dart 占位，不挡播放。
final class LuLocalMediaController: NSObject, UIDocumentPickerDelegate {
    static let shared = LuLocalMediaController()

    private let defaultsKey = "lu.localMedia.mounts.v1"
    private var accessed: [String: (url: URL, count: Int)] = [:]
    private var pendingPick: FlutterResult?
    private var pendingScope = "local"
    private let probeQueue = DispatchQueue(
        label: "lu.localMedia.probe", qos: .utility, attributes: .concurrent
    )

    private override init() { super.init() }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "probe":
            guard let path = args["path"] as? String, !path.isEmpty else {
                result(FlutterError(code: "bad_args", message: "路径为空", details: nil))
                return
            }
            let outputPath = args["outputPath"] as? String ?? ""
            let maxWidth = (args["maxWidth"] as? NSNumber)?.doubleValue ?? 480
            probe(path: path, outputPath: outputPath, maxWidth: maxWidth, result: result)
        case "pickFolder":
            pickFolder(scope: args["scope"] as? String ?? "local", result: result)
        case "listMounts":
            let scope = args["scope"] as? String ?? "local"
            result(loadMounts().filter { $0.value["scope"] == scope }
                .map { describe(id: $0.key, record: $0.value) }
                .sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") })
        case "startAccess":
            guard let id = args["id"] as? String else {
                result(FlutterError(code: "bad_args", message: "id 为空", details: nil))
                return
            }
            result(startAccess(id: id))
        case "stopAccess":
            if let id = args["id"] as? String { stopAccess(id: id) }
            result(nil)
        case "unmount":
            if let id = args["id"] as? String { unmount(id: id) }
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: 封面 + 时长

    private func probe(
        path: String, outputPath: String, maxWidth: Double,
        result: @escaping FlutterResult
    ) {
        probeQueue.async {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            asset.loadValuesAsynchronously(forKeys: ["duration", "tracks"]) {
                var durationMs = -1
                let seconds = asset.duration.seconds
                if seconds.isFinite, seconds > 0 {
                    durationMs = Int(seconds * 1000)
                }
                var thumbnail = false
                if !outputPath.isEmpty {
                    thumbnail = self.writeThumbnail(
                        asset: asset, durationSeconds: seconds,
                        outputPath: outputPath, maxWidth: maxWidth
                    )
                }
                DispatchQueue.main.async {
                    result(["durationMs": durationMs, "thumbnail": thumbnail])
                }
            }
        }
    }

    private func writeThumbnail(
        asset: AVAsset, durationSeconds: Double,
        outputPath: String, maxWidth: Double
    ) -> Bool {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        // 先试 1 秒处（避开黑场片头），不行退回第 0 帧。
        var candidates = [CMTime.zero]
        if durationSeconds.isFinite, durationSeconds > 2 {
            candidates.insert(
                CMTime(seconds: min(1.0, durationSeconds * 0.1), preferredTimescale: 600),
                at: 0
            )
        }
        for time in candidates {
            guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil),
                  let data = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.8)
            else { continue }
            let output = URL(fileURLWithPath: outputPath)
            do {
                try FileManager.default.createDirectory(
                    at: output.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: output, options: .atomic)
                return true
            } catch {
                return false
            }
        }
        return false
    }

    // MARK: 挂载存储

    private func loadMounts() -> [String: [String: String]] {
        UserDefaults.standard.dictionary(forKey: defaultsKey)
            as? [String: [String: String]] ?? [:]
    }

    private func saveMounts(_ mounts: [String: [String: String]]) {
        UserDefaults.standard.set(mounts, forKey: defaultsKey)
    }

    /// 解析 bookmark。返回 (url, stale)；解析失败 url=nil。
    private func resolve(_ record: [String: String]) -> (url: URL?, stale: Bool) {
        guard let base64 = record["bookmark"],
              let data = Data(base64Encoded: base64) else { return (nil, true) }
        var stale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data, options: [],
                relativeTo: nil, bookmarkDataIsStale: &stale
            )
            return (url, stale)
        } catch {
            return (nil, true)
        }
    }

    private func describe(id: String, record: [String: String]) -> [String: Any] {
        let (url, stale) = resolve(record)
        var accessible = false
        if let url = url {
            let started = url.startAccessingSecurityScopedResource()
            accessible = FileManager.default.fileExists(atPath: url.path)
            if started { url.stopAccessingSecurityScopedResource() }
            // stale 但还读得到：顺手刷新 bookmark，下次不再报失效。
            if stale && accessible { refreshBookmark(id: id, url: url) }
        }
        return [
            "id": id,
            "name": record["name"] ?? url?.lastPathComponent ?? "",
            "path": url?.path ?? "",
            "scope": record["scope"] ?? "local",
            "stale": stale && !accessible,
            "accessible": accessible,
        ]
    }

    private func refreshBookmark(id: String, url: URL) {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil
        ) else { return }
        var mounts = loadMounts()
        mounts[id]?["bookmark"] = data.base64EncodedString()
        saveMounts(mounts)
    }

    // MARK: access 引用计数

    private func startAccess(id: String) -> [String: Any] {
        if var held = accessed[id] {
            held.count += 1
            accessed[id] = held
            return describeHeld(id: id, url: held.url)
        }
        guard let record = loadMounts()[id] else {
            return ["id": id, "name": "", "path": "", "scope": "local",
                    "stale": true, "accessible": false]
        }
        let (url, stale) = resolve(record)
        guard let url = url, url.startAccessingSecurityScopedResource() else {
            var info = describe(id: id, record: record)
            info["stale"] = true
            info["accessible"] = false
            return info
        }
        let accessible = FileManager.default.fileExists(atPath: url.path)
        if !accessible {
            url.stopAccessingSecurityScopedResource()
            var info = describe(id: id, record: record)
            info["stale"] = true
            info["accessible"] = false
            return info
        }
        if stale { refreshBookmark(id: id, url: url) }
        accessed[id] = (url: url, count: 1)
        return [
            "id": id, "name": record["name"] ?? url.lastPathComponent,
            "path": url.path, "scope": record["scope"] ?? "local",
            "stale": false, "accessible": true,
        ]
    }

    private func describeHeld(id: String, url: URL) -> [String: Any] {
        let record = loadMounts()[id] ?? [:]
        return [
            "id": id, "name": record["name"] ?? url.lastPathComponent,
            "path": url.path, "scope": record["scope"] ?? "local",
            "stale": false,
            "accessible": FileManager.default.fileExists(atPath: url.path),
        ]
    }

    private func stopAccess(id: String) {
        guard var held = accessed[id] else { return }
        held.count -= 1
        if held.count <= 0 {
            held.url.stopAccessingSecurityScopedResource()
            accessed.removeValue(forKey: id)
        } else {
            accessed[id] = held
        }
    }

    private func unmount(id: String) {
        if let held = accessed.removeValue(forKey: id) {
            held.url.stopAccessingSecurityScopedResource()
        }
        var mounts = loadMounts()
        mounts.removeValue(forKey: id)
        saveMounts(mounts)
    }

    // MARK: 选文件夹

    private func pickFolder(scope: String, result: @escaping FlutterResult) {
        guard pendingPick == nil else {
            result(FlutterError(code: "busy", message: "正在选择文件夹", details: nil))
            return
        }
        guard let presenter = topViewController() else {
            result(FlutterError(code: "no_window", message: "找不到可呈现的窗口", details: nil))
            return
        }
        pendingPick = result
        pendingScope = scope
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [UTType.folder], asCopy: false
        )
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first
        var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        let result = pendingPick
        pendingPick = nil
        guard let url = urls.first else {
            result?(nil)
            return
        }
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try url.bookmarkData(
                options: [], includingResourceValuesForKeys: nil, relativeTo: nil
            )
            var mounts = loadMounts()
            // 同 scope 同路径已挂载：直接返回旧的，不重复建。
            if let existing = mounts.first(where: {
                $0.value["scope"] == pendingScope
                    && resolve($0.value).url?.path == url.path
            }) {
                result?(describe(id: existing.key, record: existing.value))
                return
            }
            let id = UUID().uuidString
            let record = [
                "name": url.lastPathComponent,
                "scope": pendingScope,
                "bookmark": data.base64EncodedString(),
            ]
            mounts[id] = record
            saveMounts(mounts)
            result?([
                "id": id, "name": url.lastPathComponent, "path": url.path,
                "scope": pendingScope, "stale": false, "accessible": true,
            ])
        } catch {
            result?(FlutterError(
                code: "bookmark_failed",
                message: "保存文件夹访问权限失败：\(error.localizedDescription)",
                details: nil
            ))
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pendingPick?(nil)
        pendingPick = nil
    }
}
