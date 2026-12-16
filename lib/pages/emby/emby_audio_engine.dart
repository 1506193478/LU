import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:media_kit/media_kit.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/emby/emby_badges.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/pages/emby/emby_widgets.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:path_provider/path_provider.dart';

import 'package:XL/services/player/audio_controller.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/theme/rex_design.dart';

/// 音频播放模式：音乐 / 电台 / 有声书。
///
/// 电台与有声书共用一套播放器（Clara 定），音乐同一骨架多歌词与
/// 随机/循环。模式决定全屏播放器露哪些控件，不决定引擎行为。
enum LuAudioMode { music, radio, audiobook }

/// 全局音频引擎：迷你条与全屏播放器共用，退出全屏不停止，
/// 切页面继续播（后台走现有 [AudioController] 的 audio_service 会话，
/// 锁屏/通知栏控制可用；进程被杀后不恢复队列）。
class LuAudioEngine extends ChangeNotifier {
  LuAudioEngine._();
  static final LuAudioEngine instance = LuAudioEngine._();

  final Player _player = Player();
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _bound = false;

  EmbyServer? server;

  /// 由页面 context 注入的全局音频会话（audio_service）。
  AudioController? audioController;
  List<EmbyItem> queue = const [];
  int index = 0;
  LuAudioMode mode = LuAudioMode.music;
  bool loading = false;
  bool playing = false;
  bool buffering = false;
  String error = '';
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  double speed = 1;
  bool shuffle = false;
  int repeat = 0; // 0 关 / 1 列表循环 / 2 单曲循环
  List<EmbyChapter> chapters = const [];
  List<({Duration? start, String text})> lyrics = const [];
  final Set<String> favoriteIds = {};
  int sleepMinutes = 0;
  bool sleepAtTrackEnd = false;

  String? _mediaSourceId;
  String? _liveStreamId;
  // ignore: unused_field
  Timer? _progressTimer;
  Timer? _sleepTimer;
  bool _advancing = false;
  int _openSerial = 0;

  /// player.open 串行链：快速切歌时旧 open 不许后完成覆盖新歌。
  Future<void> _openChain = Future<void>.value();

  /// 睡眠渐弱 generation：取消/重设后旧渐弱循环立即失效。
  int _sleepGeneration = 0;

  EmbyItem? get item =>
      queue.isEmpty ? null : queue[index.clamp(0, queue.length - 1)];
  bool get hasItem => item != null;
  EmbyClient? get _client =>
      server == null ? null : EmbyService.instance.clientFor(server!);

  String get subtitleLine {
    final it = item;
    if (it == null) return '';
    final line = currentLyric;
    if (line.isNotEmpty) return line;
    return it.cardSubtitle;
  }

  String get currentLyric {
    String current = '';
    for (final line in lyrics) {
      final start = line.start;
      if (start == null) continue;
      if (position >= start) current = line.text;
    }
    return current;
  }

  void _bind() {
    if (_bound) return;
    _bound = true;
    void bind<T>(Stream<T> stream, void Function(T) onData) =>
        _subs.add(stream.listen(onData));
    bind(_player.stream.position, (v) {
      position = v;
      notifyListeners();
      _syncSession();
    });
    bind(_player.stream.duration, (v) {
      duration = v;
      notifyListeners();
    });
    bind(_player.stream.playing, (v) {
      playing = v;
      notifyListeners();
      _syncSession();
    });
    bind(_player.stream.buffering, (v) {
      buffering = v;
      notifyListeners();
    });
    bind(_player.stream.completed, (v) {
      if (v) unawaited(_onCompleted());
    });
    bind(_player.stream.error, (v) {
      KazumiLogger().w('LU audio engine error: $v');
      // player.open 返回后 loading 已复位，但 mpv 的起播失败可能稍后才
      // 从 error 流冒出来；只要还没真正播起来，就按起播失败处理，
      // 否则界面只剩 buffering 转圈、没有任何错误提示。
      if (hasItem && (loading || !playing)) {
        loading = false;
        buffering = false;
        error = '音频打开失败，请检查服务器和网络后重试';
        notifyListeners();
      }
    });
    _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (playing) unawaited(_reportProgress());
    });
  }

  Future<void> playQueue(
    EmbyServer server,
    List<EmbyItem> items,
    int startIndex, {
    required LuAudioMode mode,
    Duration? startPosition,
    bool shuffleStart = false,
  }) async {
    if (items.isEmpty) return;
    _bind();
    this.server = server;
    queue = List.of(items);
    this.mode = mode;
    shuffle = shuffleStart;
    favoriteIds
      ..clear()
      ..addAll([
        for (final i in items)
          if (i.isFavorite) i.id,
      ]);
    await _open(
      shuffleStart
          ? Random().nextInt(queue.length)
          : startIndex.clamp(0, queue.length - 1),
      startPosition: startPosition,
    );
  }

  Future<void> _open(int target, {Duration? startPosition}) async {
    if (queue.isEmpty) {
      loading = false;
      buffering = false;
      notifyListeners();
      return;
    }
    final clampedTarget = target.clamp(0, queue.length - 1);
    final it = queue[clampedTarget];
    final client = _client;
    if (client == null || server == null) {
      // 之前一首可能还挂着 loading，这里不复位就会一直转圈。
      loading = false;
      buffering = false;
      error = '音频打开失败：服务器未连接';
      notifyListeners();
      return;
    }
    final serial = ++_openSerial;
    index = clampedTarget;
    loading = true;
    error = '';
    position = Duration.zero;
    duration = it.runTime ?? Duration.zero;
    chapters = it.chapters;
    lyrics = const [];
    _mediaSourceId = null;
    notifyListeners();

    // 电台换台：先关上一路直播流释放调谐器，再开新台。
    final previousLiveStreamId = _liveStreamId;
    _liveStreamId = null;
    if (previousLiveStreamId != null) {
      unawaited(client.closeLiveStream(previousLiveStreamId));
    }
    String streamUrl = '';
    final direct = it.directUrl;
    if (mode == LuAudioMode.radio && it.isLiveChannel) {
      try {
        final stream = await client.openLiveStream(
          userId: server!.userId,
          channelId: it.id,
        );
        if (serial != _openSerial) {
          unawaited(client.closeLiveStream(stream.liveStreamId));
          return;
        }
        _liveStreamId = stream.liveStreamId;
        _mediaSourceId = stream.mediaSourceId;
        streamUrl = stream.url;
      } catch (e) {
        KazumiLogger().w('LU radio open stream failed', error: e);
        if (serial == _openSerial) {
          loading = false;
          buffering = false;
          error = '电台打开失败：${embyErrorMessage(e)}';
          notifyListeners();
        }
        return;
      }
    } else {
      try {
        final source = await client.fetchPlaybackInfo(
          itemId: it.id,
          userId: server!.userId,
        );
        if (serial != _openSerial) return;
        _mediaSourceId = source?.id;
        if (source != null && source.chapters.isNotEmpty) {
          chapters = source.chapters;
        }
        streamUrl = (direct != null && direct.isNotEmpty)
            ? direct
            : client.audioStreamUrl(it.id, mediaSourceId: _mediaSourceId);
        // 离线缓存命中就播本地文件。
        try {
          final cached = await _cacheFile(it.id);
          if (cached.existsSync() && cached.lengthSync() > 0) {
            streamUrl = cached.path;
            cachedIds.add(_cacheKey(it.id));
          }
        } catch (_) {}
      } catch (e) {
        // 以前这里裸 await：请求一抛错就穿出 _open，
        // loading 永远不复位，界面卡在转圈且无错误提示。
        KazumiLogger().w('LU audio playback info failed', error: e);
        if (serial == _openSerial) {
          loading = false;
          buffering = false;
          error = '音频打开失败：${embyErrorMessage(e)}';
          notifyListeners();
        }
        return;
      }
    }
    if (mode == LuAudioMode.music) {
      unawaited(
        client.fetchLyrics(it.id).then(
          (lines) {
            if (serial == _openSerial) {
              lyrics = lines;
              notifyListeners();
            }
          },
          // 歌词拉不到不挡播放，也别变成未处理异步错误。
          onError: (Object _) {},
        ),
      );
    }
    // 每本书/每首歌记住自己的倍速；没存过就是 1x，
    // 不能把上一首的倍速串到这一首。
    speed = 1;
    try {
      final raw = GStorage.getSetting(SettingsKeys.luAudioSpeeds);
      if (raw.isNotEmpty) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        final saved = (map[it.id] as num?)?.toDouble();
        if (saved != null && saved.isFinite && saved > 0) speed = saved;
      }
    } catch (_) {}
    final start =
        startPosition ??
        (it.isInProgress ? it.resumePosition : null) ??
        Duration.zero;
    try {
      // open 串行化 + 进临界区再查 serial：快速切歌时排队的旧 open
      // 直接跳过，不会后完成把新歌顶掉。
      final opened = _openChain.then((_) async {
        if (serial != _openSerial) return;
        await _player.open(
          Media(
            streamUrl,
            start: start,
            // 外部 directUrl / 本地缓存不带 Emby token 头。
            httpHeaders: embyAuthHeadersForUrl(server, streamUrl),
          ),
          play: true,
        );
        // 每首无条件应用倍速（含 1x），防止上一首倍速残留。
        await _player.setRate(speed);
      });
      _openChain = opened.catchError((_) {});
      await opened;
      if (serial != _openSerial) return;
    } catch (e) {
      KazumiLogger().w('LU audio open failed', error: e);
      if (serial == _openSerial) {
        loading = false;
        buffering = false;
        error = '音频打开失败：${embyErrorMessage(e)}';
        notifyListeners();
      }
      return;
    }
    if (serial != _openSerial) return;
    loading = false;
    notifyListeners();
    unawaited(_reportStart(start));
    unawaited(_bindSession());
  }

  Future<void> _bindSession() async {
    final it = item;
    if (it == null || server == null) return;
    await audioController?.bindCallbacks(
      onPlay: () => _player.play(),
      onPause: () => _player.pause(),
      onSkipToNext: next,
      onSkipToPrevious: previous,
      onSeek: (p) => _player.seek(p),
      artworkUrl: luAudioCoverUrl(server!, it, maxHeight: 600),
    );
    _syncSession();
  }

  void _syncSession() {
    final it = item;
    if (it == null) return;
    unawaited(
      audioController?.updateSession(
        mediaId: it.id,
        title: it.name,
        album: it.album,
        artist: it.artistLine.isEmpty ? null : it.artistLine,
        duration: duration > Duration.zero ? duration : it.runTime,
        playing: playing,
        loading: loading,
        buffering: buffering,
        completed: false,
        updatePosition: position,
        bufferedPosition: position,
        speed: speed,
        queueIndex: index,
        canSkipToNext: queue.length > 1,
        canSkipToPrevious: queue.length > 1,
      ),
    );
  }

  Future<void> _onCompleted() async {
    if (_advancing || queue.isEmpty) return;
    _advancing = true;
    try {
      await _onCompletedInner();
    } finally {
      _advancing = false;
    }
  }

  Future<void> _onCompletedInner() async {
    await _reportStopped();
    // 有声书听完自动标记已听。
    if (mode == LuAudioMode.audiobook && item != null && server != null) {
      unawaited(
        _client
                ?.setPlayed(item!.id, true, userId: server!.userId)
                .catchError((_) {}) ??
            Future<void>.value(),
      );
    }
    if (sleepAtTrackEnd) {
      sleepAtTrackEnd = false;
      playing = false;
      notifyListeners();
      return;
    }
    if (repeat == 2) {
      await _open(index, startPosition: Duration.zero);
      return;
    }
    final target = _nextIndex();
    if (target != null) {
      await _open(target);
    } else {
      playing = false;
      notifyListeners();
    }
  }

  int? _nextIndex() {
    if (queue.length <= 1) return repeat == 1 ? index : null;
    if (shuffle) {
      var next = Random().nextInt(queue.length);
      if (next == index) next = (next + 1) % queue.length;
      return next;
    }
    if (index + 1 < queue.length) return index + 1;
    return repeat == 1 ? 0 : null;
  }

  Future<void> togglePlay() => playing ? _player.pause() : _player.play();

  Future<void> next() async {
    if (queue.isEmpty) return;
    final target = _nextIndex() ?? (index + 1) % queue.length;
    // 不 await 上报再切：连点下一首时 index 必须同步推进，
    // 否则两次都算出同一首。上报用快照参数，不读已变的当前项。
    unawaited(_reportStoppedSnapshot());
    await _open(target);
  }

  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (position > const Duration(seconds: 3) && mode != LuAudioMode.radio) {
      await _player.seek(Duration.zero);
      return;
    }
    final target = index > 0 ? index - 1 : queue.length - 1;
    unawaited(_reportStoppedSnapshot());
    await _open(target);
  }

  Future<void> jumpTo(int target) async {
    if (queue.isEmpty || target < 0 || target >= queue.length) return;
    if (target == index) return;
    unawaited(_reportStoppedSnapshot());
    await _open(target);
  }

  Future<void> seek(Duration target) => _player.seek(target);

  void reorderQueue(int oldIndex, int newIndex) {
    if (queue.isEmpty) return;
    // ReorderableListView 的 onReorder 语义：newIndex 是移除前的位置，
    // 向下拖（newIndex > oldIndex）时要减 1 才是移除后的插入点；
    // 拖到末尾时 newIndex == queue.length，不减 1 直接 insert 会越界崩。
    final from = oldIndex.clamp(0, queue.length - 1);
    var to = newIndex.clamp(0, queue.length);
    if (to > from) to--;
    if (from == to) return;
    final list = List.of(queue);
    final moved = list.removeAt(from);
    list.insert(to, moved);
    if (index == from) {
      index = to;
    } else if (from < index && to >= index) {
      index--;
    } else if (from > index && to <= index) {
      index++;
    }
    queue = list;
    notifyListeners();
  }

  void removeFromQueue(int target) {
    if (target < 0 || target >= queue.length) return;
    if (target == index || queue.length <= 1) return;
    final list = List.of(queue)..removeAt(target);
    if (target < index) index--;
    queue = list;
    notifyListeners();
  }

  // ---- 有声书书签（本地持久化，按条目 id） ----
  Map<String, List<int>> get _bookmarkMap {
    try {
      final raw = GStorage.getSetting(SettingsKeys.luAudioBookmarks);
      if (raw.isEmpty) return {};
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in decoded.entries)
          e.key: [for (final v in e.value as List) (v as num).toInt()],
      };
    } catch (_) {
      return {};
    }
  }

  List<Duration> get bookmarks {
    final it = item;
    if (it == null) return const [];
    return [
      for (final sec in _bookmarkMap[it.id] ?? const <int>[])
        Duration(seconds: sec),
    ]..sort();
  }

  Future<void> addBookmark() async {
    final it = item;
    if (it == null) return;
    final map = _bookmarkMap;
    final list = {...?map[it.id], position.inSeconds}.toList()..sort();
    map[it.id] = list;
    await GStorage.putSetting(SettingsKeys.luAudioBookmarks, jsonEncode(map));
    notifyListeners();
  }

  Future<void> removeBookmark(Duration at) async {
    final it = item;
    if (it == null) return;
    final map = _bookmarkMap;
    map[it.id] = [
      for (final sec in map[it.id] ?? const <int>[])
        if (sec != at.inSeconds) sec,
    ];
    await GStorage.putSetting(SettingsKeys.luAudioBookmarks, jsonEncode(map));
    notifyListeners();
  }

  // ---- 离线缓存 ----
  bool caching = false;
  final Set<String> cachedIds = {};

  /// 缓存键带 serverId：不同服务器同 itemId 不能串文件。
  String cacheKeyOf(String id) => '${server?.id ?? 'local'}_$id'.replaceAll(
    RegExp(r'[^A-Za-z0-9_.-]'),
    '_',
  );

  String _cacheKey(String id) => cacheKeyOf(id);

  Future<File> _cacheFile(String id) async {
    final dir = await getApplicationDocumentsDirectory();
    final cacheDir = Directory('${dir.path}/lu_audio_cache');
    if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
    return File('${cacheDir.path}/${_cacheKey(id)}.audio');
  }

  Future<bool> isCached(String id) async =>
      cachedIds.contains(_cacheKey(id)) || (await _cacheFile(id)).existsSync();

  Future<void> cacheCurrent() async {
    final it = item;
    final client = _client;
    // 电台是直播流，不缓存。
    if (mode == LuAudioMode.radio) return;
    if (it == null || client == null || server == null || caching) return;
    caching = true;
    notifyListeners();
    File? part;
    try {
      final url = client.audioStreamUrl(it.id, mediaSourceId: _mediaSourceId);
      final http = HttpClient();
      try {
        final request = await http.getUrl(Uri.parse(url));
        request.headers.set('X-Emby-Token', server!.accessToken);
        final response = await request.close();
        // 状态码不对（401/404 的错误页）不能当音频文件存下来。
        if (response.statusCode < 200 || response.statusCode >= 300) {
          await response.drain<void>();
          throw HttpException('cache download HTTP ${response.statusCode}');
        }
        final file = await _cacheFile(it.id);
        // 先写临时文件，完整落盘后原子改名，半截文件不会被当缓存播。
        part = File('${file.path}.part');
        await response.pipe(part.openWrite());
        if (part.lengthSync() <= 0) {
          throw const HttpException('cache download empty');
        }
        await part.rename(file.path);
        part = null;
        cachedIds.add(_cacheKey(it.id));
      } finally {
        http.close(force: true);
      }
    } catch (e) {
      KazumiLogger().w('LU audio cache failed', error: e);
      try {
        if (part != null && part.existsSync()) part.deleteSync();
      } catch (_) {}
    } finally {
      caching = false;
      notifyListeners();
    }
  }

  Future<void> setSpeed(double value) async {
    speed = value;
    await _player.setRate(value);
    final it = item;
    if (it != null) {
      try {
        final raw = GStorage.getSetting(SettingsKeys.luAudioSpeeds);
        final map = raw.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(raw) as Map<String, dynamic>;
        map[it.id] = value;
        await GStorage.putSetting(SettingsKeys.luAudioSpeeds, jsonEncode(map));
      } catch (_) {}
    }
    notifyListeners();
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    notifyListeners();
  }

  void cycleRepeat() {
    repeat = (repeat + 1) % 3;
    notifyListeners();
  }

  Future<void> toggleFavorite() async {
    final it = item;
    final client = _client;
    if (it == null || client == null || server == null) return;
    final next = !favoriteIds.contains(it.id);
    if (next) {
      favoriteIds.add(it.id);
    } else {
      favoriteIds.remove(it.id);
    }
    notifyListeners();
    try {
      await client.setFavorite(it.id, next, userId: server!.userId);
    } catch (e) {
      KazumiLogger().w('LU audio favorite failed', error: e);
      if (next) {
        favoriteIds.remove(it.id);
      } else {
        favoriteIds.add(it.id);
      }
      notifyListeners();
    }
  }

  void setSleep(int minutes, {bool atTrackEnd = false}) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    // generation token：取消/重设后，正在渐弱的旧循环立刻失效，
    // 并把音量恢复，避免取消了还被旧循环暂停。
    final generation = ++_sleepGeneration;
    unawaited(_player.setVolume(100));
    sleepMinutes = minutes;
    sleepAtTrackEnd = atTrackEnd;
    notifyListeners();
    if (minutes > 0) {
      // 最后 30 秒渐弱音量再停，不突然断。
      final fadeAt = Duration(minutes: minutes) - const Duration(seconds: 30);
      _sleepTimer = Timer(fadeAt.isNegative ? Duration.zero : fadeAt, () async {
        for (var v = 100; v >= 0; v -= 10) {
          if (generation != _sleepGeneration) return;
          await _player.setVolume(v.toDouble());
          await Future<void>.delayed(const Duration(seconds: 3));
        }
        if (generation != _sleepGeneration) return;
        await _player.pause();
        await _player.setVolume(100);
        await _reportProgress();
        sleepMinutes = 0;
        notifyListeners();
      });
    }
  }

  Future<void> stopAndClear() async {
    // 让在途的 _open 失效，别在清空后又把 loading/错误态写回来。
    _openSerial++;
    _sleepGeneration++;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    await _reportStopped();
    final liveStreamId = _liveStreamId;
    _liveStreamId = null;
    if (liveStreamId != null) {
      unawaited(_client?.closeLiveStream(liveStreamId));
    }
    await _player.stop();
    unawaited(_player.setVolume(100));
    // 全复位：不留上一队列的 index/时长/章节/倍速/睡眠/收藏态。
    queue = const [];
    index = 0;
    server = null;
    playing = false;
    loading = false;
    buffering = false;
    error = '';
    position = Duration.zero;
    duration = Duration.zero;
    chapters = const [];
    lyrics = const [];
    speed = 1;
    shuffle = false;
    repeat = 0;
    sleepMinutes = 0;
    sleepAtTrackEnd = false;
    favoriteIds.clear();
    caching = false;
    _mediaSourceId = null;
    _advancing = false;
    unawaited(audioController?.deactivate());
    notifyListeners();
  }

  int get _ticks => position.inMicroseconds * 10;

  Future<void> _reportStart(Duration start) async {
    final id = _mediaSourceId;
    final it = item;
    if (id == null || id.isEmpty || it == null) return;
    await _client?.reportPlaybackStart(
      itemId: it.id,
      mediaSourceId: id,
      positionTicks: start.inMicroseconds * 10,
    );
  }

  Future<void> _reportProgress() async {
    final id = _mediaSourceId;
    final it = item;
    if (id == null || id.isEmpty || it == null) return;
    await _client?.reportPlaybackProgress(
      itemId: it.id,
      mediaSourceId: id,
      positionTicks: _ticks,
      isPaused: !playing,
    );
  }

  /// 切歌前快照上报：参数先定格，异步完成时当前项已变也不串。
  Future<void> _reportStoppedSnapshot() {
    final it = item;
    final id = _mediaSourceId;
    final ticks = _ticks;
    final client = _client;
    if (id == null || id.isEmpty || it == null || client == null) {
      return Future<void>.value();
    }
    return client.reportPlaybackStopped(
      itemId: it.id,
      mediaSourceId: id,
      positionTicks: ticks,
    );
  }

  Future<void> _reportStopped() async {
    final id = _mediaSourceId;
    final it = item;
    if (id == null || id.isEmpty || it == null) return;
    await _client?.reportPlaybackStopped(
      itemId: it.id,
      mediaSourceId: id,
      positionTicks: _ticks,
    );
  }
}

String luAudioCoverUrl(
  EmbyServer server,
  EmbyItem item, {
  int maxHeight = 400,
}) {
  final hasOwn = (item.primaryImageTag ?? '').isNotEmpty;
  final albumId = item.albumId;
  return embyImageUrl(
    serverUrl: server.url,
    itemId: !hasOwn && albumId != null && albumId.isNotEmpty
        ? albumId
        : item.id,
    accessToken: server.accessToken,
    maxHeight: maxHeight,
    tag: hasOwn ? item.primaryImageTag : null,
  );
}

String luDurationLabel(Duration? duration) {
  if (duration == null || duration <= Duration.zero) return '';
  final h = duration.inHours;
  final m = duration.inMinutes % 60;
  final s = duration.inSeconds % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '$m:${s.toString().padLeft(2, '0')}';
}

class LuAudioCover extends StatelessWidget {
  const LuAudioCover({
    super.key,
    required this.server,
    required this.item,
    required this.size,
    this.radius = 12,
  });

  final EmbyServer server;
  final EmbyItem item;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: p.surfaceSunken,
              child: Icon(
                item.isAudioBook
                    ? Icons.headphones_rounded
                    : Icons.music_note_rounded,
                size: size * 0.42,
                color: p.inkTertiary,
              ),
            ),
            EmbyImage(
              url: luAudioCoverUrl(server, item),
              headers: embyAuthHeaders(server),
            ),
          ],
        ),
      ),
    );
  }
}

/// 全局迷你播放条：底栏上方，封面 + 标题 + 歌词/副标题行 +
/// 上一首/播放/下一首/关闭，底部头发丝进度。点开全屏播放器。
class LuMiniPlayer extends StatelessWidget {
  const LuMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    if (LuAudioEngine.instance.audioController == null) {
      try {
        LuAudioEngine.instance.audioController = context
            .read<AudioController>();
      } catch (_) {
        // 当前作用域没有音频会话时只播不挂锁屏控制，不挡播放。
      }
    }
    return ListenableBuilder(
      listenable: LuAudioEngine.instance,
      builder: (context, _) {
        final engine = LuAudioEngine.instance;
        final item = engine.item;
        final server = engine.server;
        if (item == null || server == null) return const SizedBox.shrink();
        final p = RexPalette.of(context);
        final total = engine.duration > Duration.zero
            ? engine.duration
            : (item.runTime ?? Duration.zero);
        final ratio = total.inMilliseconds <= 0
            ? 0.0
            : (engine.position.inMilliseconds / total.inMilliseconds).clamp(
                0.0,
                1.0,
              );
        return LuGlassBuilder(
          builder: (context, glass) {
            final bar = Container(
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: luGroupDecoration(
                context,
                card: LuColors.card(context),
                hair: p.hairline,
                glassEnabled: glass.enabled,
                frostEnabled: glass.frostEnabled,
                radius: 20,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () => openLuAudioPlayer(context),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                        child: Row(
                          children: [
                            LuAudioCover(server: server, item: item, size: 44),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: RexText.bodyStrong.copyWith(
                                      color: p.inkPrimary,
                                    ),
                                  ),
                                  if (engine.subtitleLine.isNotEmpty)
                                    Text(
                                      engine.subtitleLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: RexText.caption.copyWith(
                                        color: p.accent,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '上一首',
                              onPressed: engine.queue.length > 1
                                  ? engine.previous
                                  : null,
                              icon: const Icon(Icons.skip_previous_rounded),
                            ),
                            IconButton(
                              tooltip: engine.playing ? '暂停' : '播放',
                              onPressed: engine.togglePlay,
                              icon: engine.loading || engine.buffering
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                      ),
                                    )
                                  : Icon(
                                      engine.playing
                                          ? Icons.pause_circle_filled_rounded
                                          : Icons.play_circle_filled_rounded,
                                      size: 36,
                                    ),
                            ),
                            IconButton(
                              tooltip: '下一首',
                              onPressed: engine.queue.length > 1
                                  ? engine.next
                                  : null,
                              icon: const Icon(Icons.skip_next_rounded),
                            ),
                            IconButton(
                              tooltip: '关闭',
                              onPressed: engine.stopAndClear,
                              icon: const Icon(Icons.close_rounded, size: 20),
                            ),
                          ],
                        ),
                      ),
                    ),
                    LinearProgressIndicator(
                      value: ratio,
                      minHeight: 2,
                      backgroundColor: Colors.transparent,
                      color: p.accent,
                    ),
                  ],
                ),
              ),
            );
            if (!glass.enabled) return bar;
            return ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: bar,
              ),
            );
          },
        );
      },
    );
  }
}

Future<void> openLuAudioPlayer(BuildContext context) {
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const LuAudioPlayerPage()));
}

/// 全屏音频播放器：音乐（歌词/队列/随机/循环/收藏）与
/// 电台/有声书（倍速/睡眠/章节/±15 秒）共用骨架。
class LuAudioPlayerPage extends StatelessWidget {
  const LuAudioPlayerPage({super.key});

  @override
  Widget build(BuildContext context) {
    if (LuAudioEngine.instance.audioController == null) {
      try {
        LuAudioEngine.instance.audioController = context
            .read<AudioController>();
      } catch (_) {
        // 当前作用域没有音频会话时只播不挂锁屏控制，不挡播放。
      }
    }
    return ListenableBuilder(
      listenable: LuAudioEngine.instance,
      builder: (context, _) {
        final engine = LuAudioEngine.instance;
        final item = engine.item;
        final server = engine.server;
        final p = RexPalette.of(context);
        if (item == null || server == null) {
          return EmbyPageShell(
            title: '正在播放',
            body: Center(
              child: Text(
                '没有正在播放的内容',
                style: RexText.body.copyWith(color: p.inkSecondary),
              ),
            ),
          );
        }
        final total = engine.duration > Duration.zero
            ? engine.duration
            : (item.runTime ?? Duration.zero);
        final title = switch (engine.mode) {
          LuAudioMode.music => '正在播放',
          LuAudioMode.radio => '电台',
          LuAudioMode.audiobook => '有声书',
        };
        return EmbyPageShell(
          title: title,
          subtitle: engine.queue.length > 1
              ? '${engine.index + 1} / ${engine.queue.length}'
              : null,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(
              LuSpace.page,
              12,
              LuSpace.page,
              32,
            ),
            children: [
              Center(
                child: LuAudioCover(
                  server: server,
                  item: item,
                  size: 240,
                  radius: 20,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                item.name,
                textAlign: TextAlign.center,
                style: RexText.title.copyWith(color: p.inkPrimary),
              ),
              if (item.cardSubtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  item.cardSubtitle,
                  textAlign: TextAlign.center,
                  style: RexText.body.copyWith(color: p.inkSecondary),
                ),
              ],
              if (embyBadgesFor(item).isNotEmpty) ...[
                const SizedBox(height: 8),
                EmbyBadgeRow(
                  badges: embyBadgesFor(item),
                  onDark: p.isDark,
                  maxCount: 5,
                ),
              ],
              if (engine.currentLyric.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  engine.currentLyric,
                  textAlign: TextAlign.center,
                  style: RexText.bodyStrong.copyWith(color: p.accent),
                ),
              ],
              if (engine.error.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  engine.error,
                  textAlign: TextAlign.center,
                  style: RexText.body.copyWith(color: p.danger),
                ),
              ],
              const SizedBox(height: 18),
              Slider(
                value: total.inSeconds <= 0
                    ? 0
                    : (engine.position.inSeconds / total.inSeconds).clamp(
                        0.0,
                        1.0,
                      ),
                onChanged:
                    total.inSeconds <= 0 || engine.mode == LuAudioMode.radio
                    ? null
                    : (value) => engine.seek(
                        Duration(seconds: (value * total.inSeconds).round()),
                      ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    luDurationLabel(engine.position).isEmpty
                        ? '0:00'
                        : luDurationLabel(engine.position),
                  ),
                  Text(
                    engine.mode == LuAudioMode.radio
                        ? '直播'
                        : engine.speed != 1 && total > engine.position
                        ? '剩 ${luDurationLabel(Duration(seconds: ((total - engine.position).inSeconds / engine.speed).round()))}'
                        : luDurationLabel(total),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (engine.mode == LuAudioMode.music)
                    IconButton(
                      tooltip: '随机播放',
                      onPressed: engine.toggleShuffle,
                      icon: Icon(
                        Icons.shuffle_rounded,
                        color: engine.shuffle ? p.accent : p.inkTertiary,
                      ),
                    ),
                  IconButton(
                    tooltip: '上一首',
                    iconSize: 34,
                    onPressed: engine.queue.length > 1 ? engine.previous : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  if (engine.mode != LuAudioMode.music)
                    IconButton(
                      tooltip: '快退 15 秒',
                      iconSize: 30,
                      onPressed: () => engine.seek(
                        engine.position - const Duration(seconds: 15) <
                                Duration.zero
                            ? Duration.zero
                            : engine.position - const Duration(seconds: 15),
                      ),
                      icon: const Icon(Icons.replay_10_rounded),
                    ),
                  const SizedBox(width: 6),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: const EdgeInsets.all(18),
                    ),
                    onPressed: engine.loading ? null : engine.togglePlay,
                    child: engine.loading || engine.buffering
                        ? const SizedBox(
                            width: 30,
                            height: 30,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            engine.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 30,
                          ),
                  ),
                  const SizedBox(width: 6),
                  if (engine.mode != LuAudioMode.music)
                    IconButton(
                      tooltip: '快进 15 秒',
                      iconSize: 30,
                      onPressed: () => engine.seek(
                        engine.position + const Duration(seconds: 15),
                      ),
                      icon: const Icon(Icons.forward_10_rounded),
                    ),
                  IconButton(
                    tooltip: '下一首',
                    iconSize: 34,
                    onPressed: engine.queue.length > 1 ? engine.next : null,
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                  if (engine.mode == LuAudioMode.music)
                    IconButton(
                      tooltip: engine.repeat == 2
                          ? '单曲循环'
                          : engine.repeat == 1
                          ? '列表循环'
                          : '循环关',
                      onPressed: engine.cycleRepeat,
                      icon: Icon(
                        engine.repeat == 2
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        color: engine.repeat > 0 ? p.accent : p.inkTertiary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (engine.mode == LuAudioMode.music)
                    OutlinedButton.icon(
                      onPressed: engine.toggleFavorite,
                      icon: Icon(
                        engine.favoriteIds.contains(item.id)
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 18,
                        color: engine.favoriteIds.contains(item.id)
                            ? Colors.redAccent
                            : null,
                      ),
                      label: const Text('喜欢'),
                    ),
                  if (engine.mode != LuAudioMode.radio)
                    OutlinedButton.icon(
                      onPressed: engine.caching ? null : engine.cacheCurrent,
                      icon: Icon(
                        engine.cachedIds.contains(engine.cacheKeyOf(item.id))
                            ? Icons.download_done_rounded
                            : Icons.download_outlined,
                        size: 18,
                      ),
                      label: Text(
                        engine.caching
                            ? '缓存中…'
                            : engine.cachedIds.contains(
                                engine.cacheKeyOf(item.id),
                              )
                            ? '已缓存'
                            : '离线缓存',
                      ),
                    ),
                  if (engine.mode == LuAudioMode.audiobook)
                    OutlinedButton.icon(
                      onPressed: engine.addBookmark,
                      icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                      label: const Text('加书签'),
                    ),
                  if (engine.mode != LuAudioMode.music) ...[
                    OutlinedButton.icon(
                      onPressed: () {
                        const speeds = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
                        final next =
                            speeds[(speeds.indexOf(engine.speed) + 1) %
                                speeds.length];
                        engine.setSpeed(next);
                      },
                      icon: const Icon(Icons.speed_rounded, size: 18),
                      label: Text('${engine.speed.toStringAsFixed(2)}×'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _pickSleep(context, engine),
                      icon: const Icon(Icons.bedtime_outlined, size: 18),
                      label: Text(
                        engine.sleepAtTrackEnd
                            ? '播完停止'
                            : engine.sleepMinutes > 0
                            ? '${engine.sleepMinutes} 分钟'
                            : '睡眠定时',
                      ),
                    ),
                  ],
                ],
              ),
              if (engine.lyrics.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  '歌词',
                  style: RexText.headline.copyWith(color: p.inkPrimary),
                ),
                const SizedBox(height: 8),
                for (final line in engine.lyrics)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      line.text,
                      style: RexText.body.copyWith(
                        color: line.text == engine.currentLyric
                            ? p.accent
                            : p.inkSecondary,
                        fontWeight: line.text == engine.currentLyric
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  ),
              ],
              if (engine.bookmarks.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  '书签',
                  style: RexText.headline.copyWith(color: p.inkPrimary),
                ),
                const SizedBox(height: 6),
                for (final mark in engine.bookmarks)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.bookmark_rounded, size: 20),
                    title: Text(luDurationLabel(mark)),
                    trailing: IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => engine.removeBookmark(mark),
                    ),
                    onTap: () => engine.seek(mark),
                  ),
              ],
              if (engine.chapters.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  '章节',
                  style: RexText.headline.copyWith(color: p.inkPrimary),
                ),
                const SizedBox(height: 6),
                for (final chapter in engine.chapters)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.bookmark_outline_rounded,
                      size: 20,
                      color: p.inkTertiary,
                    ),
                    title: Text(
                      chapter.name,
                      style: RexText.body.copyWith(color: p.inkPrimary),
                    ),
                    trailing: Text(
                      luDurationLabel(chapter.start),
                      style: RexText.caption.copyWith(color: p.inkTertiary),
                    ),
                    onTap: () => engine.seek(chapter.start),
                  ),
              ],
              if (engine.queue.length > 1) ...[
                const SizedBox(height: 24),
                Text(
                  engine.mode == LuAudioMode.radio ? '电台列表' : '播放队列',
                  style: RexText.headline.copyWith(color: p.inkPrimary),
                ),
                const SizedBox(height: 6),
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: engine.queue.length,
                  onReorder: engine.reorderQueue,
                  itemBuilder: (context, i) => ListTile(
                    key: ValueKey('q-${engine.queue[i].id}-$i'),
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      i == engine.index
                          ? Icons.equalizer_rounded
                          : Icons.music_note_outlined,
                      size: 20,
                      color: i == engine.index ? p.accent : p.inkTertiary,
                    ),
                    title: Text(
                      engine.queue[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RexText.body.copyWith(
                        color: i == engine.index ? p.accent : p.inkPrimary,
                      ),
                    ),
                    subtitle: engine.queue[i].cardSubtitle.isEmpty
                        ? null
                        : Text(
                            engine.queue[i].cardSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          luDurationLabel(engine.queue[i].runTime),
                          style: RexText.caption.copyWith(color: p.inkTertiary),
                        ),
                        if (i != engine.index)
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 17),
                            onPressed: () => engine.removeFromQueue(i),
                          ),
                        const Icon(Icons.drag_handle_rounded, size: 19),
                      ],
                    ),
                    onTap: () => engine.jumpTo(i),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickSleep(BuildContext context, LuAudioEngine engine) async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('睡眠定时')),
            for (final minutes in [0, 15, 30, 45, 60])
              ListTile(
                leading: Icon(
                  minutes == 0
                      ? Icons.timer_off_outlined
                      : Icons.timer_outlined,
                ),
                title: Text(minutes == 0 ? '关闭' : '$minutes 分钟后停止'),
                trailing:
                    engine.sleepMinutes == minutes && !engine.sleepAtTrackEnd
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(minutes),
              ),
            ListTile(
              leading: const Icon(Icons.skip_next_outlined),
              title: const Text('播完当前停止'),
              trailing: engine.sleepAtTrackEnd
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.of(sheetContext).pop(-1),
            ),
          ],
        ),
      ),
    );
    if (choice == null) return;
    if (choice == -1) {
      engine.setSleep(0, atTrackEnd: true);
    } else {
      engine.setSleep(choice);
    }
  }
}
