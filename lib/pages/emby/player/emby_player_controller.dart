import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/emby/player/emby_player_args.dart';
import 'package:XL/pages/player/controller/player_debug_controller.dart';
import 'package:XL/pages/player/controller/player_playback_controller.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/emby_stream_resolver.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/services/emby/emby_subtitle_picker.dart';
import 'package:XL/services/emby/emby_watch_log.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/shaders/shader_asset_service.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/services/video_source/video_source_format.dart';

/// 播完一条后的行为。
enum EmbyPlaybackMode {
  order('顺序播放'),
  single('单个播放'),
  singleLoop('单个循环'),
  playlistLoop('列表循环'),
  shuffle('随机播放');

  const EmbyPlaybackMode(this.label);
  final String label;
}

/// 解码方式。
enum EmbyDecodeMode {
  hard('硬解码'),
  hardGpu('硬解码 (HW/GPU)'),
  soft('软解码 (SW/CPU)');

  const EmbyDecodeMode(this.label);
  final String label;
}

/// 字幕调节（延迟 / 偏移 / 缩放 / 不透明度）。
class EmbySubtitleSettings {
  const EmbySubtitleSettings({
    this.delay = 0,
    this.verticalOffset = 0,
    this.scale = 1,
    this.opacity = 1,
  });

  final double delay; // 秒，负数为提前
  final double verticalOffset; // 0~100，画面高度百分比
  final double scale; // 0.5~2
  final double opacity; // 0~1

  EmbySubtitleSettings copyWith({
    double? delay,
    double? verticalOffset,
    double? scale,
    double? opacity,
  }) => EmbySubtitleSettings(
    delay: delay ?? this.delay,
    verticalOffset: verticalOffset ?? this.verticalOffset,
    scale: scale ?? this.scale,
    opacity: opacity ?? this.opacity,
  );
}

/// Emby 专用播放器。
///
/// 为什么不复用番剧那条链路：`PlayerController` 背着一整套番剧语义
/// （弹幕、一起看、BangumiItem、假插件、历史落库）。Emby 只需要
/// 「一个地址 + 一条音轨 + 一条字幕轨 + 往服务端报进度」，塞进去反而要处处
/// 加空判断，而且会把一起看的重连逻辑带进来。
///
/// 但底层引擎（media_kit 的封装、硬解、缓存、代理、Android 渲染器选择）是通用的，
/// 直接复用 [PlayerPlaybackController]，不重写。
class EmbyPlayerController extends ChangeNotifier {
  EmbyPlayerController({
    required this.launch,
    required ShaderAssetService shaderAssetService,
  }) {
    playback = PlayerPlaybackController(
      shaderAssetService: shaderAssetService,
      debug: _debug,
      videoUrl: () => _url,
      isLocalPlayback: () => true,
    );
    _client = EmbyService.instance.clientFor(launch.server);
  }

  final EmbyPlaybackLaunch launch;
  final PlayerDebugController _debug = PlayerDebugController();
  late final PlayerPlaybackController playback;
  late final EmbyClient _client;

  String _url = '';
  bool _isHls = false;
  String? _mediaSourceId;
  String? _liveStreamId;
  int _index = 0;

  bool _disposed = false;
  bool _autoAdvanced = false;

  /// 每次 _open 递增。异步回填（字幕流补拉、错误回落）回来时先对序号，
  /// 换集后旧条目的结果不许写进新条目。
  int _openSerial = 0;

  /// 首帧是否已经出来。出来之前界面盖着 backdrop + 缓冲指示，
  /// 直连地址在首帧前报错也靠它判断要不要回落转码。
  bool hasVideoFrame = false;

  /// 回退候选队列：首选失败后逐条试（直连→转码），试完再逐条换线。
  List<EmbyStreamAttempt> _fallbacks = [];
  bool _fallbackInProgress = false;
  String? _playSessionId;
  Timer? _firstFrameWatchdog;
  DateTime? _engineOpenedAt;

  /// 已经为哪一集预热过下一集的 PlaybackInfo（片尾触发防重复）。
  int _prewarmedNextForIndex = -1;

  /// 起播计时（秒播日志）：_open 开始打表，首帧出来报总耗时。
  Stopwatch? _startupWatch;

  EmbyItem? get current {
    if (launch.episodes.isEmpty) return null;
    final safe = _index.clamp(0, launch.episodes.length - 1);
    return launch.episodes[safe];
  }

  int get index => _index;
  bool get hasNext => _index + 1 < launch.episodes.length;
  bool get hasPrevious => _index > 0;

  /// 播放器画布。`createVideoController` 成功后才有值。
  VideoController? get videoController => playback.videoController;

  /// 第一条真正能出流的地址，调试用。
  String get streamUrl => _url;

  /// 首帧出来之前盖在画面上的背景图（backdrop 优先，没有退回封面）。
  ///
  /// 详情页刚展示过同一张图，Flutter 图片缓存里大概率已有，点播放后
  /// 立刻有画面而不是黑屏转圈。本地直链条目没有服务端图片，返回 null。
  String? get backdropUrl {
    final item = current;
    if (item == null) return null;
    final direct = item.directUrl;
    if (direct != null && direct.isNotEmpty) return null;
    final backdropTag = item.backdropImageTag;
    if (backdropTag != null && backdropTag.isNotEmpty) {
      return embyBackdropUrl(
        serverUrl: _client.serverUrl,
        itemId: item.id,
        accessToken: launch.server.accessToken,
        maxWidth: 1280,
        tag: backdropTag,
      );
    }
    final primaryTag = item.primaryImageTag;
    if (primaryTag != null && primaryTag.isNotEmpty) {
      return embyImageUrl(
        serverUrl: _client.serverUrl,
        itemId: item.id,
        accessToken: launch.server.accessToken,
        maxHeight: 720,
        tag: primaryTag,
      );
    }
    return null;
  }

  /// 画中画专用地址。
  ///
  /// iOS 的 AVPictureInPictureController 只能挂 AVPlayerLayer，media_kit/mpv
  /// 的 Flutter 纹理挂不上去，所以 PiP 必须换一条 AVPlayer 能解的流：
  /// 当前已经是 HLS 就直接用；原盘直连（多为 mkv 容器、无扩展名的
  /// `/stream?static=true`）则向服务端要一条 HLS 转码地址（h264+aac），
  /// 保证 AVPlayer 能解。本地文件直接用原地址，格式不支持时由原生层报错。
  String get pipUrl {
    final item = current;
    if (item == null || _url.isEmpty) return '';
    final direct = item.directUrl;
    if (direct != null && direct.isNotEmpty) return direct;
    if (_isHls) return _url;
    return embyHlsStreamUrl(
      serverUrl: _client.serverUrl,
      itemId: item.id,
      accessToken: launch.server.accessToken,
      mediaSourceId: _mediaSourceId,
    );
  }

  /// PiP 的 AVURLAsset 请求头，与 mpv 起播时同一套鉴权。
  Map<String, String> get pipHeaders => _client.playbackHeaders;

  // ------------------------------------------------------------ 可观察状态

  bool loading = true;
  String error = '';
  bool playing = false;
  bool buffering = true;
  bool completed = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Duration buffer = Duration.zero;
  double speed = 1;
  bool controlsVisible = true;

  /// 0~100，和 media_kit 的 volume 一致（已含音频增强增益）。
  double volume = 100;

  /// 用户拖动滑杆的音量（不含增益），0~100。
  double baseVolume = 100;

  /// 音频增强倍率：1=关闭，1.5/3/5/10 对应 150%/300%/500%/1000%。
  /// 桌面端 media_kit 走 MPV，音量可超过 100 实现放大；移动端 ExoPlayer 上限 100。
  double audioGain = 1;

  /// 锁定后点击画面不再唤出控件（Rex 的 `player.action.lock_controls`）。
  bool locked = false;

  /// 当前视频的像素尺寸，用于「统计」里显示分辨率。
  int videoWidth = 0;
  int videoHeight = 0;

  // ------------------------------------------------------------ 播放设置

  EmbyPlaybackMode playbackMode = EmbyPlaybackMode.order;

  /// 0=不启用，1=播完当前后停止，>=5=分钟数。
  int sleepMode = 0;
  int sleepRemaining = 0;

  /// 进度条常显：控件不自动隐藏。
  bool progressAlwaysVisible = false;

  /// 后台音频：退出播放器后继续在后台放声音（架构限制，见说明）。
  bool backgroundAudio = false;

  /// 解码方式偏好。
  EmbyDecodeMode decodeMode = EmbyDecodeMode.hard;

  /// 字幕调节。
  EmbySubtitleSettings subtitleSettings = const EmbySubtitleSettings();

  /// 自动跳过片头 / 片尾。
  bool introSkip = false;
  bool outroSkip = false;

  /// 当前条目解析出的片头 / 片尾位置。
  Duration? _introStart;
  Duration? _introEnd;
  Duration? _outroStart;
  bool _outroSkipped = false;

  /// 用户手动标记的「片尾开始」（在「片头片尾」面板点「标记当前进度为片尾」）。
  Duration? _outroUserStart;

  /// 当前条目的章节（Emby 提供时才有）。
  List<EmbyChapter> chapters = const [];

  /// 解码方式。media_kit 在移动端会走硬解，桌面端视平台而定，
  /// 这里只按平台给一个大致标签，不假装精确。
  String get decodeLabel => decodeMode.label;

  /// 形如 `1920×1080`，拿不到时返回空串。
  String get resolutionLabel =>
      videoWidth > 0 && videoHeight > 0 ? '$videoWidth×$videoHeight' : '';

  /// 形如 `S01E03`，Emby 的单集条目才有。
  String get episodeLabel {
    final item = current;
    if (item == null || !item.isEpisode) return '';
    final s = item.parentIndexNumber;
    final e = item.indexNumber;
    if (s == null || e == null) return '';
    return 'S${s.toString().padLeft(2, '0')}E${e.toString().padLeft(2, '0')}';
  }

  List<AudioTrack> audioTracks = const [];

  /// media_kit 自己从容器里读出来的字幕轨。
  List<SubtitleTrack> subtitleTracks = const [];

  /// 从 Emby 的 `MediaSources[].MediaStreams` 里翻译过来的字幕轨。
  ///
  /// Emby 的外挂字幕（.srt/.ass）不在视频容器里，mpv 永远读不到，必须走
  /// `/Videos/{id}/{source}/Subtitles/{index}/Stream.srt` 这条地址单独加载。
  /// 这里把它们也做成 [SubtitleTrack]（URI 轨），面板就能和容器内字幕并排列出，
  /// 选中时 `setSubtitleTrack` 直接就把外挂字幕挂上了。
  List<SubtitleTrack> embySubtitleTracks = const [];

  /// 与 [embySubtitleTracks] 一一对应的 Emby 字幕流。
  ///
  /// 面板要显示「中文（简体）[Forced]」这类信息，也要按语言挑默认轨，
  /// 光有 media_kit 的 [SubtitleTrack] 拿不到 `IsForced` / `IsDefault`。
  List<EmbyMediaStream> embySubtitleStreams = const [];

  /// 用户从本地导入的字幕（这次播放有效，换集清空）。
  List<SubtitleTrack> importedSubtitleTracks = const [];

  /// 当前这一条是直连还是转码，给媒体信息面板用。
  String streamModeLabel = '';

  /// 面板上要展示的全部字幕轨：Emby 的在前（更全），用户导入的和容器内的在后。
  List<SubtitleTrack> get allSubtitleTracks => [
    ...embySubtitleTracks,
    ...importedSubtitleTracks,
    ...subtitleTracks,
  ];
  AudioTrack? currentAudio;
  SubtitleTrack? currentSubtitle;

  /// 副字幕（"双字幕"里的第二路）。见 [selectSecondarySubtitle]。
  SubtitleTrack? secondarySubtitle;

  Timer? _progressTimer;
  Timer? _hideTimer;
  Timer? _autoNextTimer;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  // ------------------------------------------------------------ 生命周期

  Future<void> start() async {
    await _open(launch.initialIndex);
  }

  /// 切到第 [target] 条。
  Future<void> openIndex(int target) async {
    if (target < 0 || target >= launch.episodes.length) return;
    // 已经在放这一条：重复点同一集不该重启引擎。失败状态下允许重来。
    if (target == _index &&
        !loading &&
        error.isEmpty &&
        playback.mediaPlayer != null) {
      return;
    }
    await _open(target);
  }

  Future<void> _open(
    int target, {
    bool forceTranscode = false,
    bool keepLineRotate = false,
    EmbyStreamAttempt? attempt,
  }) async {
    if (_disposed) return;
    final item = launch.episodes[target];
    final serial = ++_openSerial;
    // 拆除旧引擎时要上报「上一集停在哪」，必须在 _index/position 被
    // 新条目覆盖之前把旧值抓出来（旧逻辑在这里报的是新集的 id）。
    final previousItem = current;
    final previousSourceId = _mediaSourceId;
    final previousTicks = _positionTicks;
    _index = target;
    _autoAdvanced = false;
    _firstFrameWatchdog?.cancel();
    if (attempt == null && !keepLineRotate) {
      // 用户主动起播/换集：线路失败记录清零，候选队列重建。
      _client.resetLineRotation();
      _fallbacks = [];
    }
    _prewarmedNextForIndex = -1;
    hasVideoFrame = false;
    error = '';
    loading = true;
    completed = false;
    // 先把续播位置和总时长摆上界面：引擎还没起来，进度条/时间也已经是
    // 对的，不会出现「先显示 0:00 再跳到续播点」。真正的续播靠下面
    // Media(start:) 在首帧前定位，不靠起播后再 seek。
    position = item.resumePosition ?? Duration.zero;
    duration = item.runTime ?? Duration.zero;
    buffer = Duration.zero;
    _startupWatch = Stopwatch()..start();
    KazumiLogger().i(
      '[Emby秒播] open start item=${item.id} index=$target '
      'resume=${position.inSeconds}s forceTranscode=$forceTranscode',
    );
    _notify();

    // 本地文件 / 相册视频 / 网络链接 / 网盘直链：条目自带地址，不再问服务端。
    final direct = item.directUrl;
    final isDirectUrl = direct != null && direct.isNotEmpty;

    // 解析地址和拆除旧引擎并行：旧逻辑先等旧引擎停完（里面还有一次
    // 进度上报的网络请求）才开始问 PlaybackInfo，串行白等。
    // 解析不碰控制器状态，与拆除互不影响。
    final isLiveChannel = launch.isLive && item.isLiveChannel && !isDirectUrl;
    final resolutionFuture = isDirectUrl || isLiveChannel
        ? null
        : attempt != null
        ? null
        : EmbyStreamResolver.resolve(
            client: _client,
            itemId: item.id,
            userId: launch.server.userId,
            preferDirect: GStorage.getSetting(SettingsKeys.embyDirectPlay),
            mode: forceTranscode ? EmbyStreamMode.transcode : null,
            mediaSourceId: target == launch.initialIndex
                ? launch.initialMediaSourceId
                : null,
            startTimeTicks: launch.isLive
                ? null
                : (item.resumePosition?.inMicroseconds ?? 0) * 10,
          );
    // 换集前先停掉旧引擎，避免两个 Player 抢同一个音频输出。
    await _teardownPlayer(
      reportItem: previousItem,
      reportSourceId: previousSourceId,
      reportTicks: previousTicks,
    );
    if (_disposed || serial != _openSerial) return;

    var isHls = false;
    if (isLiveChannel) {
      // 直播换台：关上一路调谐器，开新频道流。
      final previousLiveStreamId = _liveStreamId;
      _liveStreamId = null;
      if (previousLiveStreamId != null) {
        unawaited(_client.closeLiveStream(previousLiveStreamId));
      }
      try {
        final stream = await _client.openLiveStream(
          userId: launch.server.userId,
          channelId: item.id,
        );
        if (_disposed || serial != _openSerial) {
          unawaited(_client.closeLiveStream(stream.liveStreamId));
          return;
        }
        _liveStreamId = stream.liveStreamId;
        _mediaSourceId = stream.mediaSourceId;
        _url = stream.url;
        _isHls = true;
        isHls = true;
        streamModeLabel = '直播';
        chapters = const [];
        embySubtitleTracks = const [];
        embySubtitleStreams = const [];
        importedSubtitleTracks = const [];
        _introStart = null;
        _introEnd = null;
        _outroStart = null;
      } catch (e) {
        KazumiLogger().w('Emby live open failed', error: e);
        if (_disposed || serial != _openSerial) return;
        loading = false;
        error = '直播打开失败，请检查直播源后重试';
        _notify();
        return;
      }
    } else if (isDirectUrl) {
      _url = direct;
      _isHls = direct.toLowerCase().contains('.m3u8');
      isHls = _isHls;
      _mediaSourceId = null;
      _introStart = null;
      _introEnd = null;
      _outroStart = null;
      _outroSkipped = false;
      _outroUserStart = null;
      chapters = const [];
      embySubtitleTracks = const [];
      embySubtitleStreams = const [];
      importedSubtitleTracks = const [];
      streamModeLabel = '本地文件';
    } else if (attempt != null) {
      // 回退候选：不重新协商，直接试下一条地址；媒体源/字幕信息沿用上一轮。
      _url = attempt.url;
      _isHls = attempt.hls;
      isHls = attempt.hls;
      streamModeLabel = attempt.hls ? '服务器转码' : '原盘直连';
      KazumiLogger().w(
        '[Emby秒播] fallback attempt ${attempt.label} '
        'url=${embyRedactUrl(attempt.url)}',
      );
    } else {
      final resolution = await resolutionFuture!;
      if (_disposed || serial != _openSerial) return;
      KazumiLogger().i(
        '[Emby秒播] resolve done +${_startupWatch?.elapsedMilliseconds}ms '
        'playbackInfo=${resolution.playbackInfoMs}ms '
        'mode=${resolution.modeLabel} ok=${resolution.isOk}',
      );

      if (!resolution.isOk) {
        loading = false;
        error = resolution.error;
        _notify();
        return;
      }

      isHls = resolution.isHls;
      _isHls = resolution.isHls;
      _url = resolution.url;
      _mediaSourceId = resolution.mediaSourceId;
      _playSessionId = resolution.playSessionId;
      _fallbacks = [...resolution.fallbacks];
      streamModeLabel = resolution.modeLabel;

      // 字幕轨要从 `MediaStreams` 里翻。极少数服务端的 PlaybackInfo 只回
      // 媒体源的壳、不带 MediaStreams，那种情况下字幕面板会是空的——看起来
      // 就像「这个播放器没有字幕功能」。空的时候再问一次条目详情，但
      // 不挡起播：旧逻辑在这里串行等一个 RTT 才开引擎，现在先起播，
      // 字幕流回来再回填（见 _fillSubtitleStreamsLater）。
      final source = resolution.mediaSource;
      if (source == null || source.subtitleStreams.isEmpty) {
        unawaited(_fillSubtitleStreamsLater(item, serial));
      }

      // 片头片尾 / 章节来自 Emby 的 PlaybackInfo，换集时刷新。
      _introStart = source?.introStart;
      _introEnd = source?.introEnd;
      _outroStart = source?.outroStart;
      _outroSkipped = false;
      _outroUserStart = null;
      chapters = (source?.chapters.isNotEmpty ?? false)
          ? source!.chapters
          : (current?.chapters ?? const []);

      // 外挂 / 内封字幕全部做成 URI 轨，选谁就把谁挂到引擎上。
      embySubtitleStreams = [
        for (final s in source?.subtitleStreams ?? const <EmbyMediaStream>[]) s,
      ];
      embySubtitleTracks = _buildSubtitleTracks(item.id, embySubtitleStreams);
      importedSubtitleTracks = const [];
    }

    // 服务端记着上次看到哪，直接接着播。
    final startAt = launch.isLive ? 0 : (item.resumePosition?.inSeconds ?? 0);

    Player? player;
    try {
      player = await playback.createVideoController(
        // 与 dio 同一套完整身份；HLS 分片请求会继承这些头。
        _client.playbackHeaders,
        false,
        canInstall: () => !_disposed && serial == _openSerial,
        offset: startAt,
        videoSourceFormat: isHls
            ? VideoSourceFormat.hls
            : VideoSourceFormat.auto,
        allowBadCertificate: _client.allowBadCertificate,
      );
    } catch (e) {
      KazumiLogger().w('Emby: createVideoController failed', error: e);
      if (_disposed || serial != _openSerial) return;
      _maybeFallback('播放器初始化失败：$e');
      return;
    }
    _engineOpenedAt = DateTime.now();
    _armFirstFrameWatchdog(serial);
    if (_disposed || serial != _openSerial) return;
    KazumiLogger().i(
      '[Emby秒播] player open returned '
      '+${_startupWatch?.elapsedMilliseconds}ms ok=${player != null}',
    );

    if (player == null) {
      if (_disposed || serial != _openSerial) return;
      _maybeFallback('播放器初始化失败');
      return;
    }

    _attachStreams(player);
    _applySubtitleSettings();
    _applyStartupMpvProperties(player);
    loading = false;
    _notify();

    // 起播就按偏好挂上默认字幕，别让用户每集都手动点一次。
    unawaited(_applyDefaultSubtitle());

    // 预热下一集的 PlaybackInfo：自动连播/手动切下一集时少等一个 RTT。
    // 缓存 TTL 60 秒，长片靠片尾 90 秒内的再次预热续上（见 position 流）。
    _prewarmNextEpisode();

    unawaited(_reportStart());
    unawaited(_logWatch());
    _startProgressTimer();
    _scheduleHideControls();
  }

  /// PlaybackInfo 没带 MediaStreams 时，起播后异步补拉字幕流。
  Future<void> _fillSubtitleStreamsLater(EmbyItem item, int serial) async {
    final fallback = await _client.fetchItemMediaSource(
      itemId: item.id,
      userId: launch.server.userId,
    );
    if (_disposed || serial != _openSerial) return;
    if (fallback == null || fallback.subtitleStreams.isEmpty) return;
    _mediaSourceId ??= fallback.id;
    embySubtitleStreams = fallback.subtitleStreams;
    embySubtitleTracks = _buildSubtitleTracks(item.id, embySubtitleStreams);
    if (chapters.isEmpty) chapters = fallback.chapters;
    _notify();
    // 字幕轨刚补回来，默认字幕的选择也要补做一次。
    unawaited(_applyDefaultSubtitle());
  }

  /// 预热下一集的 PlaybackInfo 进客户端缓存（60 秒 TTL）。
  void _prewarmNextEpisode() {
    if (launch.isLive) return;
    if (!hasNext || _prewarmedNextForIndex == _index) return;
    final next = launch.episodes[_index + 1];
    final direct = next.directUrl;
    if (direct != null && direct.isNotEmpty) return;
    _prewarmedNextForIndex = _index;
    _client.prefetchPlaybackInfo(itemId: next.id, userId: launch.server.userId);
  }

  /// 起播相关的 mpv 属性。引擎 open 之后写也生效（缓存策略类属性），
  /// 不挡首帧，所以全部 fire-and-forget。
  ///
  /// 属性名与仓库现有用法对齐：`cache-secs` / `demuxer-readahead-secs`
  /// 在 PlayerPlaybackController.setPrefetchSuspended 里用过，
  /// `demuxer-max-bytes` 在 PlaybackCachePolicy 里用过（这里不重复写，
  /// 免得和低内存模式的策略打架）。
  void _applyStartupMpvProperties(Player player) {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    Future<void> set(String name, String value) async {
      try {
        await platform.setProperty(name, value);
      } catch (e) {
        KazumiLogger().w('Emby: mpv property $name=$value failed', error: e);
      }
    }

    // 开缓存但不许「等缓存填满才出首帧」——秒播的关键就是这一条。
    unawaited(set('cache', 'yes'));
    unawaited(set('cache-pause-initial', 'no'));
    // demuxer 预读窗口从默认 1 秒放大，起播后少断流；上限仍受
    // PlaybackCachePolicy 的 demuxer-max-bytes 约束。
    unawaited(set('demuxer-readahead-secs', '10'));
    // 精确 seek：拖动松手落点准（关键帧 seek 会差好几秒）。
    unawaited(set('hr-seek', 'yes'));
  }

  /// 首帧看门狗：mpv 一直 buffering 不报错时，30 秒后当失败处理，
  /// 走回退链，而不是永远转圈。
  void _armFirstFrameWatchdog(int serial) {
    _firstFrameWatchdog?.cancel();
    _firstFrameWatchdog = Timer(const Duration(seconds: 30), () {
      if (_disposed || serial != _openSerial || hasVideoFrame) return;
      KazumiLogger().w('[Emby秒播] first frame watchdog fired');
      _maybeFallback('首帧超时');
    });
  }

  static bool _isSubtitleError(String message) {
    final m = message.toLowerCase();
    return m.contains('subtitle') || m.contains('sub-') || m.contains('字幕');
  }

  /// 首帧前失败回退链：候选地址逐条试（直连带id→不带→服务端转码→
  /// 手拼HLS），试完逐条换线重新协商，全灭才落错误态（不吞错黑屏）。
  void _maybeFallback(String message) {
    if (_disposed || hasVideoFrame || _fallbackInProgress) return;
    if (_isSubtitleError(message)) {
      KazumiLogger().w('Emby: subtitle error ignored: $message');
      return;
    }
    final item = current;
    if (item == null) return;
    final direct = item.directUrl;
    if (direct != null && direct.isNotEmpty) {
      loading = false;
      error = '加载失败：$message';
      _notify();
      return;
    }
    // 窗口从引擎 open 起算（旧逻辑从 _open 起算，含协商+拆引擎，
    // 海外慢报错常被忽略）；首帧前 90 秒内的错误都算起播失败。
    final openedAt = _engineOpenedAt;
    if (openedAt != null &&
        DateTime.now().difference(openedAt) > const Duration(seconds: 90)) {
      return;
    }
    _fallbackInProgress = true;
    KazumiLogger().w(
      '[Emby秒播] open failed before first frame: $message '
      'fallbacks=${_fallbacks.length}',
    );
    if (_fallbacks.isNotEmpty) {
      final next = _fallbacks.removeAt(0);
      unawaited(
        _open(_index, attempt: next).whenComplete(() {
          _fallbackInProgress = false;
        }),
      );
      return;
    }
    if (_client.rotateLine()) {
      _client.invalidatePlaybackInfo(item.id, userId: launch.server.userId);
      unawaited(
        _open(_index, keepLineRotate: true).whenComplete(() {
          _fallbackInProgress = false;
        }),
      );
      return;
    }
    _fallbackInProgress = false;
    _firstFrameWatchdog?.cancel();
    loading = false;
    buffering = false;
    error = '加载失败：$message。请检查线路/节点后重试，或到「转码与串流」改转码';
    _notify();
  }

  void _attachStreams(Player player) {
    _cancelSubscriptions();
    void bind<T>(Stream<T> stream, void Function(T value) onData) {
      _subscriptions.add(stream.listen(onData));
    }

    bind(player.stream.position, (value) {
      position = value;
      _maybeSkipIntroOutro(value);
      // 片尾 90 秒内预热下一集：起播时预热的那份缓存（60 秒 TTL）
      // 到这时早过期了，临门一脚再问一次，自动连播才能命中。
      if (hasNext &&
          duration > Duration.zero &&
          duration - value < const Duration(seconds: 90)) {
        _prewarmNextEpisode();
      }
      _notify();
    });
    bind(player.stream.error, (message) {
      if (message.isNotEmpty) _maybeFallback(message);
    });
    bind(player.stream.duration, (value) {
      duration = value;
      _notify();
    });
    bind(player.stream.buffer, (value) {
      buffer = value;
      _notify();
    });
    bind(player.stream.playing, (value) {
      playing = value;
      if (value) _scheduleHideControls();
      _notify();
    });
    bind(player.stream.buffering, (value) {
      buffering = value;
      _notify();
    });
    bind(player.stream.completed, (value) {
      completed = value;
      if (value) _handleCompleted();
      _notify();
    });
    bind(player.stream.tracks, (tracks) {
      audioTracks = tracks.audio;
      subtitleTracks = tracks.subtitle;
      _notify();
    });
    bind(player.stream.track, (_) {
      currentAudio = player.state.track.audio;
      currentSubtitle = player.state.track.subtitle;
      _notify();
    });
    bind(player.stream.rate, (value) {
      speed = value;
      _notify();
    });
    bind(player.stream.volume, (value) {
      volume = value;
      _notify();
    });
    bind(player.stream.width, (value) {
      videoWidth = value ?? 0;
      if (videoWidth > 0 && !hasVideoFrame) {
        hasVideoFrame = true;
        _firstFrameWatchdog?.cancel();
        KazumiLogger().i(
          '[Emby秒播] first frame '
          '+${_startupWatch?.elapsedMilliseconds}ms '
          'position=${position.inSeconds}s ${videoWidth}x$videoHeight',
        );
      }
      _notify();
    });
    bind(player.stream.height, (value) {
      videoHeight = value ?? 0;
      _notify();
    });

    audioTracks = player.state.tracks.audio;
    subtitleTracks = player.state.tracks.subtitle;
    currentAudio = player.state.track.audio;
    currentSubtitle = player.state.track.subtitle;
    baseVolume = player.state.volume.clamp(0, 100);
    volume = (baseVolume * audioGain).clamp(0, 1000);
    videoWidth = player.state.width ?? 0;
    videoHeight = player.state.height ?? 0;
  }

  void _handleCompleted() {
    // 定时「播完当前后停止」。
    if (sleepMode == -1) {
      sleepMode = 0;
      sleepRemaining = 0;
      _cancelSleepTimer();
      unawaited(togglePlay().then((_) => playback.mediaPlayer?.pause()));
      _notify();
      return;
    }
    if (_autoAdvanced) return;
    _autoAdvanced = true;
    final target = _nextIndexForMode();
    if (target == null) return;
    // 片尾自动连播。留两秒，让用户来得及按返回。
    _autoNextTimer?.cancel();
    _autoNextTimer = Timer(const Duration(seconds: 2), () {
      if (_disposed) return;
      unawaited(openIndex(target));
    });
  }

  /// 按当前播放模式算出「播完后该去哪一条」，返回 null 表示停下。
  int? _nextIndexForMode() {
    switch (playbackMode) {
      case EmbyPlaybackMode.single:
        return null;
      case EmbyPlaybackMode.singleLoop:
        return _index;
      case EmbyPlaybackMode.order:
      case EmbyPlaybackMode.playlistLoop:
        if (hasNext) return _index + 1;
        // 顺序播到末尾：列表循环回头，其余停下。
        return playbackMode == EmbyPlaybackMode.playlistLoop &&
                launch.episodes.length > 1
            ? 0
            : null;
      case EmbyPlaybackMode.shuffle:
        if (launch.episodes.length <= 1) return null;
        int pick = _index;
        while (pick == _index) {
          pick = (_rng.nextInt(launch.episodes.length));
        }
        return pick;
    }
  }

  final _rng = Random();

  // ------------------------------------------------------------ 控制

  Future<void> togglePlay() async {
    final player = playback.mediaPlayer;
    if (player == null) return;
    if (player.state.playing) {
      await player.pause();
    } else {
      // 播完了再点播放，从这一条的开头重来。
      if (player.state.completed) {
        await player.seek(Duration.zero);
      }
      await player.play();
    }
  }

  /// PiP 接管/交还时暂停与恢复 mpv，避免双路声音。
  Future<void> pausePlayback() async {
    await playback.mediaPlayer?.pause();
  }

  Future<void> resumePlayback() async {
    await playback.mediaPlayer?.play();
  }

  Future<void> seek(Duration target) async {
    final player = playback.mediaPlayer;
    if (player == null) return;
    var clamped = target;
    if (clamped < Duration.zero) clamped = Duration.zero;
    if (duration > Duration.zero && clamped > duration) clamped = duration;
    position = clamped;
    _notify();
    await player.seek(clamped);
  }

  Future<void> seekBy(Duration delta) => seek(position + delta);

  Future<void> setSpeed(double value) async {
    final player = playback.mediaPlayer;
    if (player == null) return;
    await player.setRate(value);
  }

  /// 设置用户音量（滑杆值，不含增益），0~100。
  Future<void> setVolume(double value) async {
    baseVolume = value.clamp(0, 100);
    await _applyVolume();
  }

  /// 音频增强倍率：1=关闭，1.5/3/5/10 对应 150%/300%/500%/1000%。
  Future<void> setAudioGain(double gain) async {
    audioGain = gain;
    await _applyVolume();
  }

  /// 实际送给播放器的音量 = 用户音量 × 增益。桌面端 MPV 允许 >100 实现放大，
  /// 移动端会被 ExoPlayer 截到 100（增益上限受平台限制）。
  Future<void> _applyVolume() async {
    final player = playback.mediaPlayer;
    volume = (baseVolume * audioGain).clamp(0, 1000);
    if (player != null) await player.setVolume(volume);
    _notify();
  }

  /// 音量增减（键盘 / 手势用）。
  Future<void> nudgeVolume(double delta) => setVolume(baseVolume + delta);

  /// 锁定 / 解锁控制层。锁定后点击画面不会唤出控件，避免误触。
  void toggleLock() {
    locked = !locked;
    if (locked) {
      controlsVisible = false;
      _hideTimer?.cancel();
    }
    _notify();
  }

  Future<void> selectAudio(AudioTrack track) async {
    final player = playback.mediaPlayer;
    if (player == null) return;
    await player.setAudioTrack(track);
    final item = current;
    if (item != null) {
      unawaited(
        EmbyStreamPrefs.rememberTrack(
          item.id,
          audio: track.language ?? track.title ?? track.id,
        ),
      );
    }
  }

  Future<void> selectSubtitle(SubtitleTrack track) async {
    final player = playback.mediaPlayer;
    if (player == null) return;
    // 用户手动挑了一条，就把他之前的「永久禁用」解开——不然下一集又自动关掉，
    // 用户会觉得这个开关管不住。
    if (track.id != 'no') {
      final item = current;
      if (item != null && EmbyStreamPrefs.isSubtitleDisabled(item.id)) {
        unawaited(EmbyStreamPrefs.setSubtitleDisabled(item.id, false));
      }
    }
    await player.setSubtitleTrack(track);
    final cur = current;
    if (cur != null && track.id != 'no') {
      unawaited(
        EmbyStreamPrefs.rememberTrack(
          cur.id,
          subtitle: track.language ?? track.title ?? track.id,
        ),
      );
    }
    // 换轨后把延迟/位置/缩放再写一遍：mpv 对「新挂上的外部字幕」不保证
    // 继承上一轨的这几项，用户会看到调好的位置突然跳回底部。
    _applySubtitleSettings();
  }

  /// 起播时按偏好自动挂一条字幕。
  ///
  /// 挑哪一条的逻辑在 [pickDefaultSubtitleIndex]，这里只负责落地。
  Future<void> _applyDefaultSubtitle() async {
    if (_disposed || embySubtitleTracks.isEmpty) return;
    final item = current;
    if (item == null) return;
    if (EmbyStreamPrefs.isSubtitleDisabled(item.id)) {
      await selectSubtitle(SubtitleTrack.no());
      return;
    }
    final memory = EmbyStreamPrefs.trackMemory(item.id);
    if (memory.audio != null) {
      for (final t in audioTracks) {
        if (t.language == memory.audio || t.title == memory.audio) {
          await selectAudio(t);
          break;
        }
      }
    }
    if (memory.subtitle != null) {
      for (var i = 0; i < embySubtitleStreams.length; i++) {
        final st = embySubtitleStreams[i];
        if (st.language == memory.subtitle ||
            st.displayTitle == memory.subtitle) {
          await selectSubtitle(embySubtitleTracks[i]);
          return;
        }
      }
    }
    final pick = pickDefaultSubtitleIndex(
      streams: embySubtitleStreams,
      preferredLanguage: EmbyStreamPrefs.subtitleLanguage,
    );
    if (pick == null || pick >= embySubtitleTracks.length) return;
    await selectSubtitle(embySubtitleTracks[pick]);
  }

  /// 「永久禁用」：这一集以后打开不再自动挂字幕。
  Future<void> disableSubtitleForever() async {
    final item = current;
    if (item != null) await EmbyStreamPrefs.setSubtitleDisabled(item.id, true);
    await selectSubtitle(SubtitleTrack.no());
    _notify();
  }

  /// 本地导入字幕文件（srt / ass / vtt…），立刻挂上。
  Future<bool> importSubtitle(String path, {String? title}) async {
    final player = playback.mediaPlayer;
    if (player == null || path.isEmpty) return false;
    final label = (title == null || title.trim().isEmpty)
        ? path.split(RegExp(r'[\\/]')).last
        : title;
    final track = SubtitleTrack.uri(path, title: label);
    importedSubtitleTracks = [...importedSubtitleTracks, track];
    await player.setSubtitleTrack(track);
    _notify();
    return true;
  }

  /// 字幕搜索：问服务端有哪些字幕可下（服务器上要配好 OpenSubtitles 之类的插件）。
  Future<List<EmbyRemoteSubtitle>> searchRemoteSubtitles(
    String language,
  ) async {
    final item = current;
    if (item == null) return const [];
    return _client.searchRemoteSubtitles(
      itemId: item.id,
      language: language.isEmpty ? 'chi' : language,
    );
  }

  /// 下载选中的字幕，并把新轨道列进面板、直接挂上。
  Future<bool> applyRemoteSubtitle(EmbyRemoteSubtitle subtitle) async {
    final item = current;
    if (item == null) return false;
    await _client.downloadRemoteSubtitle(
      itemId: item.id,
      subtitleId: subtitle.id,
    );
    // 服务端把文件挂到媒体源之后，重新问一次才有新轨道。
    final source = await _client.fetchItemMediaSource(
      itemId: item.id,
      userId: launch.server.userId,
    );
    if (source == null || source.subtitleStreams.isEmpty) return false;
    embySubtitleStreams = source.subtitleStreams;
    embySubtitleTracks = _buildSubtitleTracks(item.id, embySubtitleStreams);
    _notify();
    // 新下的那条排在最后，直接选中它——用户点「下载」就是想看它。
    await selectSubtitle(embySubtitleTracks.last);
    return true;
  }

  List<SubtitleTrack> _buildSubtitleTracks(
    String itemId,
    List<EmbyMediaStream> streams,
  ) => [
    for (final s in streams)
      SubtitleTrack.uri(
        embySubtitleUrl(
          serverUrl: _client.serverUrl,
          itemId: itemId,
          index: s.index,
          mediaSourceId: _mediaSourceId,
          codec: s.codec,
          accessToken: launch.server.accessToken,
        ),
        title: s.label,
        language: s.language.isEmpty ? null : s.language,
      ),
  ];

  /// 副字幕：media_kit 一次只能渲染一路内封字幕，所以副轨只记下来，
  /// 供「双字幕」开关将来做叠加渲染时用，不直接塞给引擎。
  Future<void> selectSecondarySubtitle(SubtitleTrack track) async {
    secondarySubtitle = track.id == 'no' ? null : track;
    _notify();
  }

  Future<void> playNext() async {
    if (!hasNext) return;
    await openIndex(_index + 1);
  }

  Future<void> playPrevious() async {
    if (!hasPrevious) return;
    await openIndex(_index - 1);
  }

  /// 重试当前这一条（出错时界面上的按钮）。
  Future<void> retry() => _open(_index);

  // ------------------------------------------------------------ 播放设置

  void setPlaybackMode(EmbyPlaybackMode mode) {
    playbackMode = mode;
    _notify();
  }

  void setDecodeMode(EmbyDecodeMode mode) {
    decodeMode = mode;
    _notify();
  }

  void setProgressAlwaysVisible(bool value) {
    progressAlwaysVisible = value;
    if (value) {
      _hideTimer?.cancel();
      controlsVisible = true;
    } else {
      _scheduleHideControls();
    }
    _notify();
  }

  void setBackgroundAudio(bool value) {
    backgroundAudio = value;
    _notify();
  }

  void setSubtitleSettings(EmbySubtitleSettings next) {
    subtitleSettings = next;
    _applySubtitleSettings();
    _notify();
  }

  /// 把「字幕设置」真正落到引擎上。
  ///
  /// 之前这个面板只是改了个数字，画面一点没变——因为没人把值写进 mpv。
  /// 这里直接改 mpv 的四个属性：延迟 / 垂直位置 / 缩放 / 不透明度。
  void _applySubtitleSettings() {
    // mpv 的属性只挂在 NativePlayer 上（Web 端没有），所以先判类型。
    final platform = playback.mediaPlayer?.platform;
    if (platform is! NativePlayer) return;
    final s = subtitleSettings;
    unawaited(platform.setProperty('sub-delay', s.delay.toStringAsFixed(2)));
    unawaited(
      platform.setProperty(
        'sub-pos',
        (100 - s.verticalOffset).clamp(0, 150).toStringAsFixed(1),
      ),
    );
    unawaited(platform.setProperty('sub-scale', s.scale.toStringAsFixed(2)));
    unawaited(
      platform.setProperty('sub-opacity', s.opacity.toStringAsFixed(2)),
    );
    // ASS 样式（字号/颜色/描边）+ 音画同步偏移，存设置跨片生效。
    final ass = EmbyStreamPrefs.assStyle;
    unawaited(platform.setProperty('sub-font-size', '${ass.fontSize}'));
    unawaited(platform.setProperty('sub-color', ass.color));
    unawaited(
      platform.setProperty('sub-border-size', ass.border.toStringAsFixed(1)),
    );
    unawaited(
      platform.setProperty(
        'audio-delay',
        (EmbyStreamPrefs.audioDelayMs / 1000).toStringAsFixed(3),
      ),
    );
  }

  // ------------------------------------------------------------ 片头片尾

  void setIntroSkip(bool value) {
    introSkip = value;
    _notify();
  }

  void setOutroSkip(bool value) {
    outroSkip = value;
    _notify();
  }

  /// 把「当前进度」标记为片尾开始，之后开启「自动跳过片尾」会从此处起跳。
  void markOutroAt(Duration position) {
    _outroUserStart = position;
    outroSkip = true;
    _notify();
  }

  void _maybeSkipIntroOutro(Duration value) {
    if (!playing || duration <= Duration.zero) return;
    if (introSkip && _introStart != null && _introEnd != null) {
      if (value >= _introStart! && value < _introEnd!) {
        unawaited(seek(_introEnd!));
        return;
      }
    }
    if (outroSkip && !_outroSkipped) {
      final outro = _outroUserStart ?? _outroStart;
      if (outro != null && value >= outro) {
        _outroSkipped = true;
        unawaited(seek(duration - const Duration(milliseconds: 300)));
      }
    }
  }

  // ------------------------------------------------------------ 定时关闭

  Timer? _sleepTimer;

  /// 0=不启用，1=播完当前后停止，>=5=分钟数。
  void setSleepTimer(int mode) {
    sleepMode = mode;
    _cancelSleepTimer();
    if (mode >= 5) {
      sleepRemaining = mode * 60;
      _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_disposed) return;
        sleepRemaining -= 1;
        if (sleepRemaining <= 0) {
          _cancelSleepTimer();
          sleepMode = 0;
          sleepRemaining = 0;
          unawaited(togglePlay().then((_) => playback.mediaPlayer?.pause()));
          _notify();
        } else {
          _notify();
        }
      });
    }
    _notify();
  }

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }

  void setControlsVisible(bool visible) {
    // 锁定状态下只允许「收起」，不允许唤出。
    if (locked && visible) return;
    // 进度条常显时永远保持控件可见。
    if (progressAlwaysVisible && !visible) {
      controlsVisible = true;
      _notify();
      return;
    }
    if (controlsVisible == visible) return;
    controlsVisible = visible;
    if (visible) _scheduleHideControls();
    _notify();
  }

  void toggleControls() => setControlsVisible(!controlsVisible);

  void _scheduleHideControls() {
    _hideTimer?.cancel();
    if (!playing || progressAlwaysVisible) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (_disposed || !playing || progressAlwaysVisible) return;
      setControlsVisible(false);
    });
  }

  // ------------------------------------------------------------ 进度上报

  void _startProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_disposed || !playing) return;
      unawaited(_reportProgress());
      // 播放列表 / 继续观看要的就是这份本地记录，跟着进度一起刷。
      unawaited(_logWatch());
    });
  }

  /// 把"看过什么、看到哪"记到本地。Emby 条目和本地直链都记。
  Future<void> _logWatch() async {
    final item = current;
    if (item == null) return;
    final server = launch.server;
    final direct = item.directUrl;
    final key = (direct != null && direct.isNotEmpty)
        ? 'src:$direct'
        : 'emby:${server.id}:${item.id}';
    await EmbyWatchLog.instance.put(
      EmbyWatchRecord(
        key: key,
        title: launch.title,
        subtitle: item.isEpisode ? item.name : '',
        itemId: (direct != null && direct.isNotEmpty) ? '' : item.id,
        serverId: server.id,
        serverName: server.name,
        source: direct ?? '',
        positionMs: position.inMilliseconds,
        durationMs: duration.inMilliseconds,
        playedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  int get _positionTicks => position.inMicroseconds * 10;

  Future<void> _reportStart() async {
    final item = current;
    final source = _mediaSourceId;
    if (item == null || source == null) return;
    await _client.reportPlaybackStart(
      itemId: item.id,
      mediaSourceId: source,
      positionTicks: _positionTicks,
      playSessionId: _playSessionId,
      playMethod: _isHls ? 'Transcode' : 'DirectStream',
    );
  }

  Future<void> _reportProgress() async {
    final item = current;
    final source = _mediaSourceId;
    if (item == null || source == null) return;
    await _client.reportPlaybackProgress(
      itemId: item.id,
      mediaSourceId: source,
      positionTicks: _positionTicks,
      isPaused: !playing,
      playSessionId: _playSessionId,
      playMethod: _isHls ? 'Transcode' : 'DirectStream',
    );
  }

  Future<void> _reportStopped() async {
    final item = current;
    final source = _mediaSourceId;
    if (item == null || source == null) return;
    await _client.reportPlaybackStopped(
      itemId: item.id,
      mediaSourceId: source,
      positionTicks: _positionTicks,
      playSessionId: _playSessionId,
      playMethod: _isHls ? 'Transcode' : 'DirectStream',
    );
  }

  // ------------------------------------------------------------ 释放

  Future<void> _teardownPlayer({
    EmbyItem? reportItem,
    String? reportSourceId,
    int? reportTicks,
  }) async {
    _progressTimer?.cancel();
    _autoNextTimer?.cancel();
    _cancelSubscriptions();
    if (playback.mediaPlayer != null) {
      // 进度上报是网络请求，不许挡下一集起播；发出去即可。
      if (reportItem != null && reportSourceId != null) {
        unawaited(
          _client.reportPlaybackStopped(
            itemId: reportItem.id,
            mediaSourceId: reportSourceId,
            positionTicks: reportTicks ?? 0,
          ),
        );
      } else {
        unawaited(_reportStopped());
      }
      await playback.stop();
    }
  }

  void _cancelSubscriptions() {
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _hideTimer?.cancel();
    _firstFrameWatchdog?.cancel();
    _progressTimer?.cancel();
    _autoNextTimer?.cancel();
    _cancelSleepTimer();
    _cancelSubscriptions();
    unawaited(_reportStopped());
    final liveStreamId = _liveStreamId;
    _liveStreamId = null;
    if (liveStreamId != null) {
      unawaited(_client.closeLiveStream(liveStreamId));
    }
    unawaited(playback.stop());
    super.dispose();
  }
}
