import 'dart:io';

import 'package:flutter/services.dart';

/// iOS 原生通道客户端：封面抽帧/时长探测 + 文件夹挂载（security-scoped
/// bookmark）。原生实现见 ios/Runner/AppDelegate.swift 的
/// `LuLocalMediaController`，通道名 `com.predidit.kazumi/local_media`。
///
/// 协议（全部 Map 进出，失败抛 PlatformException，code 见原生）：
/// - `probe`        {path, outputPath(String, ''=不抽帧), maxWidth}
///                  -> {durationMs:int(-1=未知), thumbnail:bool}
/// - `pickFolder`   {scope:'local'|'private'}
///                  -> {id,name,path,scope,stale:false} | null(用户取消)
/// - `listMounts`   {scope} -> [{id,name,path,scope,stale,accessible}]
/// - `startAccess`  {id} -> {path,stale,accessible}（引用计数，须配对 stop）
/// - `stopAccess`   {id} -> null
/// - `unmount`      {id} -> null（删 bookmark 并停掉全部 access）
///
/// 非 iOS 平台没有这个通道：所有方法返回空/抛 [MissingPluginException]，
/// 调用方降级为占位封面、无时长、不能挂载。
class LocalMediaNative {
  LocalMediaNative._();

  static const _channel = MethodChannel('com.predidit.kazumi/local_media');

  static bool get supported => Platform.isIOS;

  /// 一次打开 AVAsset 同时拿时长 + 抽一帧写到 [outputPath]（JPEG）。
  /// [outputPath] 为空字符串时只探时长。
  static Future<({int durationMs, bool thumbnail})> probe(
    String path, {
    String outputPath = '',
    int maxWidth = 480,
  }) async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('probe', {
      'path': path,
      'outputPath': outputPath,
      'maxWidth': maxWidth,
    });
    return (
      durationMs: (raw?['durationMs'] as num?)?.toInt() ?? -1,
      thumbnail: raw?['thumbnail'] == true,
    );
  }

  /// 弹 UIDocumentPicker 选目录并存 bookmark。取消返回 null。
  static Future<LocalMount?> pickFolder({required String scope}) async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('pickFolder', {
      'scope': scope,
    });
    return raw == null ? null : LocalMount.fromMap(raw);
  }

  static Future<List<LocalMount>> listMounts({required String scope}) async {
    final raw = await _channel.invokeListMethod<dynamic>('listMounts', {
      'scope': scope,
    });
    return (raw ?? const [])
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => LocalMount.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// 开始 security-scoped access（引用计数 +1）。返回最新状态：
  /// stale=true 表示 bookmark 已失效（文件夹被移走/改名/权限收回），
  /// accessible=false 表示现在读不到，UI 应提示重新选择或卸载。
  static Future<LocalMount> startAccess(String id) async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('startAccess', {
      'id': id,
    });
    return LocalMount.fromMap(raw ?? const {});
  }

  static Future<void> stopAccess(String id) async {
    try {
      await _channel.invokeMethod<void>('stopAccess', {'id': id});
    } on MissingPluginException {
      // 非 iOS 无通道，忽略。
    }
  }

  static Future<void> unmount(String id) async {
    await _channel.invokeMethod<void>('unmount', {'id': id});
  }
}

/// 一个已挂载的 iOS 文件夹（bookmark 在原生 UserDefaults 里，这里只是视图）。
class LocalMount {
  const LocalMount({
    required this.id,
    required this.name,
    required this.path,
    required this.scope,
    this.stale = false,
    this.accessible = true,
  });

  final String id;
  final String name;

  /// 当前解析出的绝对路径（bookmark 解析结果，重启后可能变）。
  final String path;

  /// `local` 本地文件页 / `private` 私密页（私密挂载不出现在本地页）。
  final String scope;

  /// bookmark 失效，需要用户重新选择该文件夹。
  final bool stale;

  /// 当前是否读得到（startAccess 成功且目录存在）。
  final bool accessible;

  factory LocalMount.fromMap(Map<String, dynamic> map) => LocalMount(
    id: map['id']?.toString() ?? '',
    name: map['name']?.toString() ?? '',
    path: map['path']?.toString() ?? '',
    scope: map['scope']?.toString() ?? 'local',
    stale: map['stale'] == true,
    accessible: map['accessible'] != false,
  );
}
