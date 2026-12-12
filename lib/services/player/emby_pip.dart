import 'dart:io';

import 'package:flutter/services.dart';
import 'package:XL/services/logging/logger.dart';

/// Emby 播放器 iOS 画中画桥。
///
/// 根因记录：LU 的 PiP 此前只有 Android（MainActivity 通道）和桌面小窗，
/// iOS 原生层没有任何 AVPictureInPictureController，Emby 播放器也没有
/// PiP 入口，所以 iOS 上画中画从来起不来。而且 Emby 走 media_kit/mpv
/// 渲染到 Flutter 纹理，AVPictureInPictureController 无法挂到纹理上，
/// 必须由原生 AVPlayer 另开一条 AVPlayer 能解的流（HLS）接管播放，
/// 退出 PiP 时把位置/播放状态同步回 mpv。见 AppDelegate.swift 的
/// EmbyPipController 与 EmbyPlayerController.pipUrl。
class EmbyPip {
  EmbyPip._();

  static const MethodChannel _channel =
      MethodChannel('com.predidit.kazumi/emby_pip');

  static bool get isIOS => Platform.isIOS;

  /// 注册原生事件回调。同一时刻只有一个 Emby 播放器页，重复注册直接覆盖。
  static void setHandlers({
    required void Function() onStarted,
    required void Function(Duration position, bool playing) onStopped,
    required void Function(String message) onFailed,
    required void Function() onRestoreUserInterface,
  }) {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments is Map ? call.arguments as Map : const {};
      switch (call.method) {
        case 'onPipStarted':
          onStarted();
        case 'onPipStopped':
          final ms = (args['positionMs'] as num?)?.toInt() ?? 0;
          onStopped(
            Duration(milliseconds: ms),
            args['playing'] as bool? ?? false,
          );
        case 'onPipFailed':
          onFailed(args['message']?.toString() ?? '画中画启动失败');
        case 'restoreUserInterface':
          onRestoreUserInterface();
      }
      return null;
    });
  }

  static void clearHandlers() {
    _channel.setMethodCallHandler(null);
  }

  static Future<bool> isSupported() async {
    if (!Platform.isIOS) return false;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on PlatformException catch (e) {
      KazumiLogger().e('EmbyPip isSupported failed: ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 启动 PiP。成功返回 null，失败返回给用户看的中文原因（不静默失败）。
  static Future<String?> start({
    required String url,
    required Map<String, String> headers,
    required Duration position,
    required bool playing,
    required double rate,
  }) async {
    if (!Platform.isIOS) return '当前平台不支持画中画';
    if (url.isEmpty) return '当前没有可用的播放地址，无法开启画中画';
    try {
      await _channel.invokeMethod<void>('start', {
        'url': url,
        'headers': headers,
        'positionMs': position.inMilliseconds,
        'playing': playing,
        'rate': rate,
      });
      return null;
    } on PlatformException catch (e) {
      KazumiLogger().e('EmbyPip start failed: ${e.code} ${e.message}');
      return e.message ?? '画中画启动失败';
    } on MissingPluginException {
      return '画中画组件未就绪，请更新 App 后重试';
    }
  }

  static Future<void> stop() async {
    if (!Platform.isIOS) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException catch (e) {
      KazumiLogger().e('EmbyPip stop failed: ${e.message}');
    } on MissingPluginException {
      // 原生层未注册时无事可做。
    }
  }
}
