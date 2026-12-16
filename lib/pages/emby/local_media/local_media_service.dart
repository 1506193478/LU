import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'package:XL/services/storage/storage.dart';

import 'local_media_native.dart';

/// 本地媒体一项（导入条目或挂载文件夹里扫到的文件，统一成这个形状喂网格）。
class LocalMediaItem {
  const LocalMediaItem({required this.name, required this.path, this.id});

  final String name;

  /// 本地绝对路径（播放直接用；挂载文件靠页面持有的 access scope）。
  final String path;

  /// 导入条目在 LuMediaVault 里的 id（挂载文件为 null，不能单删）。
  final String? id;
}

/// 挂载文件夹扫描出的目录树节点。
class LocalFolderNode {
  LocalFolderNode({required this.name, required this.path});

  final String name;
  final String path;
  final List<LocalFolderNode> folders = [];
  final List<LocalMediaItem> videos = [];

  /// 递归视频总数（文件夹卡片副标题用）。
  int get totalVideos =>
      videos.length + folders.fold(0, (sum, f) => sum + f.totalVideos);
}

/// 封面 + 时长缓存、文件夹扫描、私密 PIN。
///
/// 封面：沙盒 ApplicationSupport/local_media_covers/`<hash>.jpg`，
/// hash = sha256(路径|mtime|size)，文件变了自动换封面。
/// 时长：同目录 durations.json，key 同上。两者都懒加载——网格 tile
/// 建出来才请求，[LocalMediaMetaService] 内部限并发 2 并去重，
/// 滚动时不会一口气抽几百帧。
class LocalMediaMetaService {
  LocalMediaMetaService._();

  static final LocalMediaMetaService instance = LocalMediaMetaService._();

  static const videoExtensions = {
    'mp4',
    'mkv',
    'mov',
    'm4v',
    'avi',
    'webm',
    'flv',
    'ts',
    'm2ts',
    'mpg',
    'mpeg',
    'wmv',
    'rmvb',
    'rm',
    '3gp',
    'ogv',
    'vob',
    'divx',
  };

  static bool isVideoName(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return false;
    return videoExtensions.contains(name.substring(dot + 1).toLowerCase());
  }

  static String formatDuration(int? ms) {
    if (ms == null || ms <= 0) return '';
    final total = ms ~/ 1000;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  Directory? _coverDir;
  Map<String, int>? _durations;
  Timer? _saveTimer;

  /// path -> 进行中的探测，同一文件多 tile/重建只探一次。
  final Map<String, Future<LocalMediaMeta>> _inflight = {};
  final Map<String, LocalMediaMeta> _memory = {};

  int _running = 0;
  final List<Completer<void>> _waiters = [];

  Future<Directory> _dir() async {
    if (_coverDir != null) return _coverDir!;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/local_media_covers');
    await dir.create(recursive: true);
    return _coverDir = dir;
  }

  Future<Map<String, int>> _durationCache() async {
    if (_durations != null) return _durations!;
    try {
      final file = File('${(await _dir()).path}/durations.json');
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is Map) {
          return _durations = raw.map(
            (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? -1),
          );
        }
      }
    } catch (_) {
      // 缓存坏了就重建，不挡播放。
    }
    return _durations = {};
  }

  void _scheduleSaveDurations() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () async {
      try {
        final file = File('${(await _dir()).path}/durations.json');
        await file.writeAsString(jsonEncode(_durations ?? const {}));
      } catch (_) {}
    });
  }

  Future<void> _acquire() async {
    if (_running < 2) {
      _running++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
    _running++;
  }

  void _release() {
    _running--;
    if (_waiters.isNotEmpty) _waiters.removeAt(0).complete();
  }

  /// 拿封面文件 + 时长。封面抽失败 coverFile=null（UI 占位图标），
  /// 时长探不到 durationMs=null。结果进内存缓存，失败也缓存（本会话内
  /// 不反复重试抽帧；文件 mtime 变了 key 就变，会重新探）。
  Future<LocalMediaMeta> metaFor(String path) {
    final hit = _memory[path];
    if (hit != null) return Future.value(hit);
    return _inflight[path] ??= _probe(path).whenComplete(() {
      _inflight.remove(path);
    });
  }

  Future<LocalMediaMeta> _probe(String path) async {
    LocalMediaMeta done(LocalMediaMeta meta) => _memory[path] = meta;
    try {
      final stat = await File(path).stat();
      if (stat.type == FileSystemEntityType.notFound) {
        return done(const LocalMediaMeta(missing: true));
      }
      final key = sha256
          .convert(
            utf8.encode(
              '$path|${stat.modified.millisecondsSinceEpoch}|${stat.size}',
            ),
          )
          .toString();
      final dir = await _dir();
      final cover = File('${dir.path}/$key.jpg');
      final durations = await _durationCache();
      final cachedMs = durations[key];
      final hasCover = await cover.exists() && await cover.length() > 0;
      if (hasCover && cachedMs != null) {
        return done(
          LocalMediaMeta(
            coverFile: cover,
            durationMs: cachedMs > 0 ? cachedMs : null,
          ),
        );
      }
      if (!LocalMediaNative.supported) {
        return done(
          LocalMediaMeta(
            coverFile: hasCover ? cover : null,
            durationMs: (cachedMs ?? 0) > 0 ? cachedMs : null,
          ),
        );
      }
      await _acquire();
      try {
        final result = await LocalMediaNative.probe(
          path,
          outputPath: hasCover ? '' : cover.path,
        );
        if (result.durationMs >= 0 && durations[key] != result.durationMs) {
          durations[key] = result.durationMs;
          _scheduleSaveDurations();
        }
        final okCover =
            hasCover ||
            (result.thumbnail &&
                await cover.exists() &&
                await cover.length() > 0);
        return done(
          LocalMediaMeta(
            coverFile: okCover ? cover : null,
            durationMs: result.durationMs > 0 ? result.durationMs : null,
          ),
        );
      } finally {
        _release();
      }
    } on MissingPluginException {
      return done(const LocalMediaMeta());
    } catch (_) {
      // 抽帧/探测失败只影响封面与时长角标，绝不挡列表和播放。
      return done(const LocalMediaMeta());
    }
  }

  /// 递归扫描挂载目录，建目录树。调用前须已 startAccess（iOS）。
  /// 上限 [maxFiles] 防超大目录卡死；隐藏文件/目录跳过。
  Future<LocalFolderNode> scanFolder(
    String rootPath, {
    required String rootName,
    int maxFiles = 5000,
  }) async {
    final root = LocalFolderNode(name: rootName, path: rootPath);
    var seen = 0;

    Future<void> walk(LocalFolderNode node) async {
      final List<FileSystemEntity> children;
      try {
        children = await Directory(node.path).list(followLinks: false).toList();
      } catch (_) {
        return; // 读不到的子目录跳过，不整页报错。
      }
      children.sort(
        (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
      );
      for (final child in children) {
        if (seen >= maxFiles) return;
        final name = child.path.split('/').last;
        if (name.startsWith('.')) continue;
        if (child is Directory) {
          final sub = LocalFolderNode(name: name, path: child.path);
          await walk(sub);
          if (sub.totalVideos > 0) node.folders.add(sub);
        } else if (child is File && isVideoName(name)) {
          seen++;
          node.videos.add(LocalMediaItem(name: name, path: child.path));
        }
      }
    }

    await walk(root);
    return root;
  }

  /// 导入文件拷进沙盒持久目录。file_picker / image_picker 在 iOS 给的
  /// 是临时副本路径，系统清缓存后旧条目就播不了；拷一份自己的才稳。
  /// 已在导入目录里的不重复拷。返回持久路径，失败返回原路径。
  Future<String> persistImport(String sourcePath, String kind) async {
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/local_media_imports/$kind');
      await dir.create(recursive: true);
      if (sourcePath.startsWith('${dir.path}/')) return sourcePath;
      final name = sourcePath.split('/').last;
      var target = File('${dir.path}/$name');
      if (await target.exists()) {
        final dot = name.lastIndexOf('.');
        final stem = dot > 0 ? name.substring(0, dot) : name;
        final ext = dot > 0 ? name.substring(dot) : '';
        var i = 1;
        while (await target.exists()) {
          target = File('${dir.path}/$stem (${i++})$ext');
        }
      }
      await File(sourcePath).copy(target.path);
      return target.path;
    } catch (_) {
      return sourcePath;
    }
  }

  /// 删除导入条目时顺带删沙盒副本（只删自己导入目录里的，挂载/外部
  /// 文件绝不动）。
  Future<void> deletePersistedImport(String path) async {
    try {
      final support = await getApplicationSupportDirectory();
      if (!path.startsWith('${support.path}/local_media_imports/')) return;
      final file = File(path);
      if (await file.exists()) await file.delete();
      _memory.remove(path);
    } catch (_) {}
  }
}

class LocalMediaMeta {
  const LocalMediaMeta({this.coverFile, this.durationMs, this.missing = false});

  final File? coverFile;
  final int? durationMs;

  /// 文件已不存在（导入副本被清/挂载文件被删），UI 标「已失效」。
  final bool missing;
}

/// 私密 PIN。现有代码没有私密验证（只有 kind='private' 的条目分类），
/// 这里补最小实现：4–6 位数字，salt+sha256 存设置盒，不存明文；
/// 解锁状态只在内存，离开私密页即锁。没有找回通道——忘了只能清数据，
/// 设置/修改入口在私密页内（解锁后）。
class LocalPrivatePin {
  LocalPrivatePin._();

  static const _key = SettingKey<String>(
    'luLocalPrivatePinHash',
    '',
    group: SettingGroup.emby,
  );

  static bool _unlocked = false;
  static bool get unlocked => _unlocked;
  static void lock() => _unlocked = false;

  static bool get isSet => GStorage.getSetting(_key).isNotEmpty;

  static String _hash(String salt, String pin) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  static Future<void> setPin(String pin) async {
    final random = Random.secure();
    final salt = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await GStorage.putSetting(_key, '$salt:${_hash(salt, pin)}');
    _unlocked = true;
  }

  static bool verify(String pin) {
    final stored = GStorage.getSetting(_key);
    final cut = stored.indexOf(':');
    if (cut <= 0) return false;
    final ok =
        _hash(stored.substring(0, cut), pin) == stored.substring(cut + 1);
    if (ok) _unlocked = true;
    return ok;
  }

  static Future<void> clear() async {
    await GStorage.putSetting(_key, '');
    _unlocked = false;
  }
}
