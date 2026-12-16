import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:window_manager/window_manager.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/pages/emby/emby_badges.dart';
import 'package:XL/pages/emby/player/emby_player_args.dart';
import 'package:XL/pages/emby/player/emby_player_controller.dart';
import 'package:XL/pages/emby/player/emby_player_panels.dart';
import 'package:XL/pages/emby/player/emby_scrub_math.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/services/emby/emby_orientation_prefs.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/services/player/emby_pip.dart';
import 'package:XL/services/player/pip_utils.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/utils/motion.dart';
import 'package:XL/services/shaders/shader_asset_service.dart';

/// Emby 独立播放器。
///
/// 界面照 Rex 的 `RexPlayerUIKit` 那套还原，不是 Material 默认控件：
///
///   * 顶部栏（返回 / 标题 / 更多）—— `PlayerControlsView`
///   * 上下两道渐变遮罩 —— `PlayerChromeGradientView`
///   * 中央三大键（快退 10 / 播放暂停 / 快进 10）—— `PlayerControlsView`
///   * 底部时间 + 进度条 + 工具行 —— `PlayerControlsView` + `PlayerBottomPickerView`
///   * 手势反馈浮层 —— `PlayerInteractionHUDView`
///   * 缓冲指示 —— `PlayerBufferingIndicatorView`
///   * 播放状态角标 —— `PlayerPlaybackStatusView`
///   * 锁定 —— `player.action.lock_controls`
///
/// 桌面和移动同一套控件，行为分开：
///   * 桌面：鼠标移动唤出、隐藏时收起指针、键盘快捷键、双击全屏、窗口全屏
///   * 移动：点击唤出、双击两侧快进、横向拖动 seek、右侧上下调音量、左侧上下调亮度
class EmbyPlayerPage extends StatefulWidget {
  const EmbyPlayerPage({super.key, required this.launch});

  final EmbyPlaybackLaunch launch;

  @override
  State<EmbyPlayerPage> createState() => _EmbyPlayerPageState();
}

class _EmbyPlayerPageState extends State<EmbyPlayerPage> {
  late final EmbyPlayerController controller;
  final FocusNode _focusNode = FocusNode();

  bool _isDesktop = false;
  bool _windowFullscreen = false;

  /// 画面比例，索引对应 [buildEmbyAspectPanel] 里的四项。
  int _aspect = 0;

  // 进度条 / 画面手势拖拽（共用一份预览状态，松手才 seek）
  bool _dragging = false;
  Duration _dragPosition = Duration.zero;
  Duration _dragStartPosition = Duration.zero;

  // 手势 HUD
  String _hudLabel = '';
  IconData? _hudIcon;
  Timer? _hudTimer;
  int _rippleSide = 0; // -1 左快退 1 右快进
  int _rippleTick = 0;

  // 竖向手势：落点（drag down）存会话，update 用总位移算。
  EmbyVerticalGestureSession? _verticalSession;
  bool _verticalActive = false;
  int _verticalToken = 0;
  int _brightnessApplyToken = 0;
  int _volumeApplyToken = 0;

  /// 上次读到的系统音量 0~1（右侧竖滑调系统音量，不再调 mpv 应用内音量；
  /// 应用内音量/增益仍在面板里）。null=还没读到。
  double? _lastSystemVolume;

  /// 本次竖滑会话是否走系统音量；读/写系统音量失败时切 false，
  /// 回退应用内音量并在 HUD 如实提示。
  bool _verticalUseSystemVolume = true;

  double _lastBrightness = 0.5;
  bool _brightnessTouched = false;

  /// 设置里的「亮度/音量手势」开关，关了竖滑不调音量亮度。
  bool _brightnessVolumeGesture = true;

  /// 双击落点（down 只记录，onDoubleTap 才 seek）。
  double? _doubleTapDx;

  // 画中画：iOS 由 AVPlayer 桥接管，mpv 在 PiP 期间暂停，退出时同步回来。
  bool _pipActive = false;
  bool _pipStarting = false;
  bool _pipWasPlaying = false;

  // 长按倍速：按下切 2×，松手恢复原速。
  double? _longPressRestoreRate;

  // 屏幕方向三设置项（进入/切换/横屏朝向，见 EmbyOrientationPrefs）。
  // _orientationIndex 记录上次按哪一集应用过方向：index 变了就是切集，
  // 按「切换视频后」设置走；同集重开（黑屏回退/解码切换）不重复转。
  int _orientationIndex = -1;

  /// 适应宽高但尺寸还没拿到时挂起的模式，尺寸出来立刻补转。
  EmbyOrientationMode? _pendingFitMode;

  @override
  void initState() {
    super.initState();
    _isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    controller = EmbyPlayerController(
      launch: widget.launch,
      shaderAssetService: inject<ShaderAssetService>(),
    );
    controller.start();
    _brightnessVolumeGesture = GStorage.getSetting(
      SettingsKeys.brightnessVolumeGesture,
    );
    if (!_isDesktop) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      // 进入播放器屏幕方向（默认强制横屏）；切集走切换设置，
      // 靠 controller 通知里的 index 变化触发。
      _orientationIndex = controller.index;
      _applyOrientation(EmbyOrientationPrefs.enterMode);
      controller.addListener(_onControllerOrientation);
      _readInitialBrightness();
      // 竖滑调系统音量时不弹系统音量 HUD（我们有自己的 HUD）；
      // dispose 时恢复，避免退出后物理键也不显示。
      unawaited(
        FlutterVolumeController.updateShowSystemUI(false).catchError((_) {}),
      );
      unawaited(_readSystemVolume());
    }
    if (EmbyPip.isIOS) {
      EmbyPip.setHandlers(
        onStarted: () {
          _pipActive = true;
          _pipStarting = false;
          // AVPlayer 已接管，mpv 必须停，避免双路声音。
          controller.pausePlayback();
        },
        onStopped: (position, playing) {
          final wasActive = _pipActive || _pipStarting;
          _pipActive = false;
          _pipStarting = false;
          if (!wasActive || !mounted) return;
          // 把 PiP 里的进度/播放状态同步回 mpv。
          controller.seek(position).then((_) {
            if (playing) {
              controller.resumePlayback();
            } else {
              controller.pausePlayback();
            }
          });
          controller.setControlsVisible(true);
        },
        onFailed: (message) {
          _pipActive = false;
          _pipStarting = false;
          if (!mounted) return;
          // 启动前是暂停的就别擅自播起来。
          if (_pipWasPlaying) controller.resumePlayback();
          _toast(message);
        },
        onRestoreUserInterface: () {
          // 播放器页一直都在，恢复时把控制层亮出来即可。
          if (mounted) controller.setControlsVisible(true);
        },
      );
    }
  }

  @override
  void dispose() {
    _hudTimer?.cancel();
    // 恢复系统亮度：竖滑改的是 application 亮度，不恢复的话
    // 退出播放器后整个 App 还停在播放时的亮度。
    if (_brightnessTouched) {
      unawaited(
        ScreenBrightnessPlatform.instance
            .resetApplicationScreenBrightness()
            .catchError((_) {}),
      );
    }
    if (EmbyPip.isIOS) {
      EmbyPip.stop();
      EmbyPip.clearHandlers();
    }
    if (!_isDesktop) {
      controller.removeListener(_onControllerOrientation);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      // 退出播放器恢复竖屏，不把横屏锁定带回列表/详情页。
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]).catchError((_) {}),
      );
      unawaited(
        FlutterVolumeController.updateShowSystemUI(true).catchError((_) {}),
      );
    }
    if (_windowFullscreen) {
      windowManager.setFullScreen(false);
    }
    _focusNode.dispose();
    controller.dispose();
    super.dispose();
  }

  /// controller 通知里盯两件事：切集（index 变）按「切换视频后」
  /// 设置转方向；适应宽高挂起时等视频尺寸出来补转。
  /// 通知很频繁，这里只做廉价比较，不 setState。
  void _onControllerOrientation() {
    if (_isDesktop || !mounted) return;
    if (controller.index != _orientationIndex) {
      _orientationIndex = controller.index;
      _applyOrientation(EmbyOrientationPrefs.switchMode);
      return;
    }
    final pending = _pendingFitMode;
    if (pending != null &&
        controller.videoWidth > 0 &&
        controller.videoHeight > 0) {
      _applyOrientation(pending);
    }
  }

  /// 按模式下发方向。适应宽高优先用引擎已报的尺寸，其次条目
  /// 元数据里的视频流尺寸；都没有就挂起，等尺寸通知再补。
  void _applyOrientation(EmbyOrientationMode mode) {
    if (_isDesktop) return;
    var width = controller.videoWidth;
    var height = controller.videoHeight;
    if (width <= 0 || height <= 0) {
      final stream = (controller.current?.mediaSources ?? const [])
          .map((source) => source.videoStream)
          .whereType<EmbyMediaStream>()
          .firstOrNull;
      width = stream?.width ?? 0;
      height = stream?.height ?? 0;
    }
    final orientations = resolveEmbyOrientations(
      mode: mode,
      side: EmbyOrientationPrefs.landscapeSide,
      videoWidth: width,
      videoHeight: height,
    );
    if (orientations == null) {
      // 无变化：不锁定也不解锁，用户自己转；
      // 适应宽高尺寸未知：挂起等尺寸。
      _pendingFitMode = mode == EmbyOrientationMode.fitAspect ? mode : null;
      return;
    }
    _pendingFitMode = null;
    unawaited(
      SystemChrome.setPreferredOrientations(orientations).catchError((_) {}),
    );
  }

  /// 读当前系统音量 0~1 存起来；失败返回 null（调用方回退应用内音量）。
  Future<double?> _readSystemVolume() async {
    try {
      final value = await FlutterVolumeController.getVolume();
      if (value == null) return null;
      final clamped = value.clamp(0.0, 1.0);
      _lastSystemVolume = clamped;
      return clamped;
    } catch (_) {
      return null;
    }
  }

  Future<void> _readInitialBrightness() async {
    try {
      final value = await ScreenBrightnessPlatform.instance.application;
      if (mounted) _lastBrightness = value;
    } catch (_) {
      // 平台不支持就维持默认值，不影响播放。
    }
  }

  // ------------------------------------------------------------ 交互

  void _toggleControls() {
    if (controller.locked) return;
    controller.toggleControls();
    _focusNode.requestFocus();
  }

  /// 画中画入口。iOS 走 AVPlayer 桥（见 EmbyPip），Android 走系统 PiP，
  /// 失败一律 toast 说明原因，不静默。
  Future<void> _togglePip() async {
    KazumiHaptics.tap();
    if (Platform.isAndroid) {
      final ok = await PipUtils.enterAndroidPIPWindow(
        width: controller.videoWidth > 0 ? controller.videoWidth : 16,
        height: controller.videoHeight > 0 ? controller.videoHeight : 9,
      );
      if (!ok && mounted) _toast('当前设备不支持画中画');
      return;
    }
    if (!EmbyPip.isIOS || _pipStarting) return;
    if (_pipActive) {
      await EmbyPip.stop();
      return;
    }
    final url = controller.pipUrl;
    if (url.isEmpty) {
      _toast('当前没有可用的播放地址，无法开启画中画');
      return;
    }
    _pipStarting = true;
    final wasPlaying = controller.playing;
    _pipWasPlaying = wasPlaying;
    try {
      // 先停 mpv 再让 AVPlayer 起播，避免两路声音叠在一起；
      // 启动失败在下面恢复（只恢复启动前在播的）。
      await controller.pausePlayback();
      final error = await EmbyPip.start(
        url: url,
        headers: controller.pipHeaders,
        position: controller.position,
        playing: wasPlaying,
        rate: controller.speed,
      );
      if (error != null) {
        if (wasPlaying) await controller.resumePlayback();
        if (mounted) _toast(error);
      }
    } catch (e) {
      if (wasPlaying) await controller.resumePlayback();
      if (mounted) _toast('画中画启动失败：$e');
    } finally {
      // 无论成败都复位，旧版异常时 _pipStarting 永远 true，再点没反应。
      _pipStarting = false;
    }
  }

  void _onLongPressStart(LongPressStartDetails details) {
    if (_isDesktop || controller.locked || _pipActive) return;
    _longPressRestoreRate = controller.speed;
    controller.setSpeed(2);
    KazumiHaptics.tap();
    _showHud('2.0× 倍速播放', icon: Icons.fast_forward_rounded);
  }

  void _onLongPressEnd(LongPressEndDetails details) => _restoreLongPressRate();

  /// 长按被取消（来电/多指/系统手势抢走）也要恢复倍速，
  /// 旧版只有 End，取消后一直 2×。
  void _onLongPressCancel() => _restoreLongPressRate();

  void _restoreLongPressRate() {
    final restore = _longPressRestoreRate;
    if (restore == null) return;
    _longPressRestoreRate = null;
    controller.setSpeed(restore);
    _showHud('${_speedText(restore)}×', icon: Icons.speed_rounded);
  }

  Future<void> _toggleFullscreen() async {
    if (_isDesktop) {
      setState(() => _windowFullscreen = !_windowFullscreen);
      await windowManager.setFullScreen(_windowFullscreen);
      return;
    }
    final isImmersive =
        MediaQuery.of(context).orientation == Orientation.landscape;
    await SystemChrome.setEnabledSystemUIMode(
      isImmersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  Future<void> _handleKey(KeyEvent event) async {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return;
    final key = event.logicalKey;
    final lockedOrPip = controller.locked || _pipActive || _pipStarting;
    if (lockedOrPip &&
        key != LogicalKeyboardKey.keyL &&
        key != LogicalKeyboardKey.escape) {
      return;
    }
    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      await controller.togglePlay();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      await _seekBy(const Duration(seconds: -10), label: '快退 10 秒');
    } else if (key == LogicalKeyboardKey.arrowRight) {
      await _seekBy(const Duration(seconds: 10), label: '快进 10 秒');
    } else if (key == LogicalKeyboardKey.arrowUp) {
      await controller.nudgeVolume(5);
      _showHud(
        '音量 ${controller.baseVolume.round()}%',
        icon: Icons.volume_up_rounded,
      );
    } else if (key == LogicalKeyboardKey.arrowDown) {
      await controller.nudgeVolume(-5);
      _showHud(
        '音量 ${controller.baseVolume.round()}%',
        icon: Icons.volume_down_rounded,
      );
    } else if (key == LogicalKeyboardKey.keyF) {
      await _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyL) {
      controller.toggleLock();
    } else if (key == LogicalKeyboardKey.escape) {
      if (_windowFullscreen) {
        setState(() => _windowFullscreen = false);
        await windowManager.setFullScreen(false);
      } else if (controller.locked) {
        controller.toggleLock();
      } else if (mounted) {
        Navigator.of(context).maybePop();
      }
    }
  }

  Future<void> _seekBy(Duration delta, {String? label}) async {
    if (widget.launch.isLive) return; // 直播不可 seek
    // 锁定 / PiP 时不许 seek（PiP 里 mpv 已暂停，seek 会和 AVPlayer 打架）。
    if (controller.locked || _pipActive || _pipStarting) return;
    final target = controller.position + delta;
    await controller.seek(target);
    controller.setControlsVisible(true);
    if (label != null) {
      _showHud(
        label,
        icon: delta.isNegative
            ? Icons.replay_10_rounded
            : Icons.forward_10_rounded,
      );
    }
  }

  void _showHud(String label, {IconData? icon}) {
    _hudTimer?.cancel();
    setState(() {
      _hudLabel = label;
      _hudIcon = icon;
    });
    _hudTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      setState(() {
        _hudLabel = '';
        _hudIcon = null;
      });
    });
  }

  // ------------------------------------------------------------ 面板

  void _pauseAutoHide() {
    controller.setControlsVisible(true);
  }

  /// 所有面板都走这里：打开期间暂停控件自动隐藏（begin/end 引用计数），
  /// 关闭后恢复计时。旧版只 setControlsVisible(true)，4 秒后照样隐藏。
  Future<T?> _showSheet<T>({
    required String title,
    required WidgetBuilder builder,
    bool hideHeaderWhenWide = false,
  }) async {
    controller.beginPanel();
    try {
      return await showEmbyPlayerSheet<T>(
        context,
        title: title,
        isDesktop: _isDesktop,
        hideHeaderWhenWide: hideHeaderWhenWide,
        builder: builder,
      );
    } finally {
      controller.endPanel();
    }
  }

  Future<void> _openMore() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '更多',
      builder: (ctx) => buildEmbyMorePanel(
        ctx,
        EmbyMorePanelActions(
          decodeLabel: controller.decodeLabel,
          playbackModeLabel: controller.playbackMode.label,
          sleepLabel: embySleepLabel(controller.sleepMode),
          background: controller.backgroundAudio,
          progressAlways: controller.progressAlwaysVisible,
          onDecode: () {
            Navigator.of(ctx).pop();
            _openDecode();
          },
          onPlaybackMode: () {
            Navigator.of(ctx).pop();
            _openPlaybackMode();
          },
          onIntroOutro: () {
            Navigator.of(ctx).pop();
            _openIntroOutro();
          },
          onSleep: () {
            Navigator.of(ctx).pop();
            _openSleep();
          },
          onInfo: () {
            Navigator.of(ctx).pop();
            _openInfo();
          },
          onBackground: () {
            controller.setBackgroundAudio(!controller.backgroundAudio);
            Navigator.of(ctx).pop();
          },
          onProgress: () {
            controller.setProgressAlwaysVisible(
              !controller.progressAlwaysVisible,
            );
            Navigator.of(ctx).pop();
          },
        ),
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openDecode() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '解码',
      builder: (ctx) => buildEmbyDecodePanel(
        current: controller.decodeMode,
        onSelect: (mode) {
          Navigator.of(ctx).pop();
          // 真切换：以当前进度重开引擎（硬/软解）。
          unawaited(controller.setDecodeMode(mode));
        },
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openPlaybackMode() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '顺序播放',
      builder: (ctx) => buildEmbyPlaybackModePanel(
        current: controller.playbackMode,
        onSelect: (mode) {
          controller.setPlaybackMode(mode);
          Navigator.of(ctx).pop();
        },
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openIntroOutro() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '片头片尾',
      builder: (ctx) => buildEmbyIntroOutroPanel(
        introSkip: controller.introSkip,
        outroSkip: controller.outroSkip,
        onMarkOutro: () {
          controller.markOutroAt(controller.position);
          Navigator.of(ctx).pop();
        },
        onIntroChanged: controller.setIntroSkip,
        onOutroChanged: controller.setOutroSkip,
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openSleep() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '定时关闭',
      builder: (ctx) => buildEmbySleepPanel(
        current: controller.sleepMode,
        onSelect: (mode) {
          controller.setSleepTimer(mode);
          Navigator.of(ctx).pop();
        },
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openChapters() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '章节',
      builder: (ctx) => buildEmbyChapterPanel(
        chapters: controller.chapters,
        current: controller.position,
        onSelect: (start) {
          Navigator.of(ctx).pop();
          controller.seek(start);
        },
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openEpisodes() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: widget.launch.isLive ? '频道单' : '选集',
      // 跟着 controller 重建：面板开着时自动连播换了集，
      // 高亮和「点当前集不重启」判断都读最新 index，不读打开时的旧值。
      builder: (ctx) => AnimatedBuilder(
        animation: controller,
        builder: (ctx, _) => buildEmbyEpisodePanel(
          ctx,
          episodes: widget.launch.episodes,
          currentIndex: controller.index,
          onSelect: (i) {
            Navigator.of(ctx).pop();
            if (i != controller.index) controller.openIndex(i);
          },
        ),
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openSpeed() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '自定义',
      builder: (ctx) => buildEmbySpeedPanel(
        current: controller.speed,
        onSelect: (value) {
          controller.setSpeed(value);
          Navigator.of(ctx).pop();
        },
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openAudio() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '音轨',
      builder: (ctx) => buildEmbyAudioPanel(
        tracks: controller.audioTracks,
        current: controller.currentAudio,
        gain: controller.audioGain,
        onDisableAudio: () {
          controller.selectAudio(AudioTrack.no());
          Navigator.of(ctx).pop();
        },
        onSelect: (track) {
          controller.selectAudio(track);
          Navigator.of(ctx).pop();
        },
        onEnhance: () {
          Navigator.of(ctx).pop();
          _openGain();
        },
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openGain() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '音频增强',
      builder: (ctx) => buildEmbyGainPanel(
        current: controller.audioGain,
        onSelect: (gain) {
          controller.setAudioGain(gain);
          Navigator.of(ctx).pop();
        },
      ),
    );
    _pauseAutoHide();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _openSubtitle() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '字幕',
      hideHeaderWhenWide: true,
      builder: (ctx) => buildEmbySubtitlePanel(
        tracks: controller.allSubtitleTracks,
        current: controller.currentSubtitle,
        secondary: controller.secondarySubtitle,
        onSelect: (track) {
          controller.selectSubtitle(track);
          Navigator.of(ctx).pop();
        },
        onSelectSecondary: (track) {
          controller.selectSecondarySubtitle(track);
        },
        onSettings: () {
          Navigator.of(ctx).pop();
          _openSubtitleSettings();
        },
        onDisableForever: () {
          controller.disableSubtitleForever();
          Navigator.of(ctx).pop();
          _toast('这一集不再自动显示字幕');
        },
        onSearch: () {
          Navigator.of(ctx).pop();
          _openSubtitleSearch();
        },
        onImport: () {
          Navigator.of(ctx).pop();
          _importSubtitle();
        },
      ),
    );
    _pauseAutoHide();
  }

  /// 本地导入：挑一个字幕文件，立刻挂到当前这一条上。
  Future<void> _importSubtitle() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'srt',
          'ass',
          'ssa',
          'vtt',
          'sub',
          'sup',
          'ttml',
        ],
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;
      final ok = await controller.importSubtitle(path);
      _toast(ok ? '字幕已挂上' : '这个文件没能加载');
    } catch (e) {
      _toast('导入失败：$e');
    }
  }

  /// 字幕搜索：走服务端配好的字幕插件（OpenSubtitles 之类）。
  Future<void> _openSubtitleSearch() async {
    final language = EmbyStreamPrefs.subtitleLanguage;
    List<EmbyRemoteSubtitle> results = const [];
    String error = '';
    var loading = true;
    var started = false;

    await _showSheet<void>(
      title: '字幕搜索',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          if (loading) {
            // 只发一次：旧版每次 builder 重建都再发一个请求。
            if (!started) {
              started = true;
              unawaited(() async {
                try {
                  final found = await controller.searchRemoteSubtitles(
                    language.isEmpty ? 'chi' : language,
                  );
                  if (!ctx.mounted) return;
                  setSheetState(() {
                    results = found;
                    loading = false;
                  });
                } catch (e) {
                  if (!ctx.mounted) return;
                  setSheetState(() {
                    error = '$e';
                    loading = false;
                  });
                }
              }());
            }
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (error.isNotEmpty) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Text(
                '搜索失败：$error\n\n'
                '字幕搜索用的是服务器上的字幕插件。到 Emby 服务端后台装好 '
                'OpenSubtitles 插件、配好账号之后再试。',
                style: const TextStyle(fontSize: 13, height: 1.6),
              ),
            );
          }
          if (results.isEmpty) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Text(
                '服务器没找到可用的字幕。\n'
                '可以换个语言再试，或者用「本地导入」挂自己的字幕文件。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: _hintInk(ctx),
                ),
              ),
            );
          }
          return Column(
            children: [
              for (final sub in results)
                ListTile(
                  dense: true,
                  title: Text(
                    sub.name.isEmpty ? '未命名字幕' : sub.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14),
                  ),
                  subtitle: Text(
                    [
                      if (sub.language.isNotEmpty) sub.language,
                      if (sub.format.isNotEmpty) sub.format.toUpperCase(),
                      if (sub.downloadCount > 0) '下载 ${sub.downloadCount}',
                      if (sub.isHashMatch) '匹配片源',
                    ].join(' · '),
                    style: TextStyle(fontSize: 11.5, color: _hintInk(ctx)),
                  ),
                  trailing: const Icon(Icons.download_rounded, size: 18),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    try {
                      final ok = await controller.applyRemoteSubtitle(sub);
                      _toast(ok ? '字幕已下载并启用' : '下载了但没能挂上，重开这一集试试');
                    } catch (e) {
                      _toast('下载失败：$e');
                    }
                  },
                ),
            ],
          );
        },
      ),
    );
    _pauseAutoHide();
  }

  Color _hintInk(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF9A9AA2)
      : const Color(0xFF8A8A90);

  Future<void> _openSubtitleSettings() async {
    _pauseAutoHide();
    // 面板要跟着 +/- 实时刷新，所以用 StatefulBuilder 拿一份本地值：
    // 原来直接把 controller.subtitleSettings 传进去，点一次不会重建，
    // 显示不动、而且每次都基于同一个旧值算——点十下也还是 +0.5s，
    // 表现出来就是「字幕设置没接入」。
    var current = controller.subtitleSettings;
    await _showSheet<void>(
      title: '字幕设置',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => buildEmbySubtitleSettingsPanel(
          settings: current,
          subtitleActive: (controller.currentSubtitle?.id ?? 'no') != 'no',
          onChanged: (next) {
            current = next;
            controller.setSubtitleSettings(next);
            setSheetState(() {});
          },
          onReset: () {
            current = const EmbySubtitleSettings();
            controller.setSubtitleSettings(current);
            setSheetState(() {});
          },
        ),
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openAspect() async {
    _pauseAutoHide();
    await _showSheet<void>(
      title: '画面比例',
      builder: (ctx) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        child: buildEmbyAspectPanel(
          current: _aspect,
          onSelect: (value) {
            setState(() => _aspect = value);
            Navigator.of(ctx).pop();
          },
        ),
      ),
    );
    _pauseAutoHide();
  }

  Future<void> _openInfo() async {
    _pauseAutoHide();
    final item = controller.current;
    await _showSheet<void>(
      title: '媒体信息',
      builder: (ctx) => buildEmbyInfoPanel(
        title: item?.seriesName?.trim().isNotEmpty == true
            ? item!.seriesName!.trim()
            : (item?.name ?? ''),
        subtitle: item == null
            ? ''
            : [
                if (controller.episodeLabel.isNotEmpty) controller.episodeLabel,
                if (item.isEpisode) item.name,
              ].join(' · '),
        resolution: controller.resolutionLabel,
        decode: controller.decodeLabel,
        modeLabel: controller.playbackMode.label,
        sleepLabel: embySleepLabel(controller.sleepMode),
        chapterCount: controller.chapters.length,
        position: controller.position,
        duration: controller.duration,
        buffer: controller.buffer,
        speed: controller.speed,
        streamUrl: controller.streamUrl,
        streamMode: controller.streamModeLabel,
      ),
    );
    _pauseAutoHide();
  }

  String _currentSubtitleLabel() {
    final track = controller.currentSubtitle;
    if (track == null || track.id == 'no') return '';
    final title = track.title?.trim();
    if (title != null && title.isNotEmpty) return title;
    return track.language ?? '已开启';
  }

  static String _speedText(double value) {
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '');
  }

  BoxFit get _videoBoxFit =>
      embyAspectOptions[_aspect.clamp(0, embyAspectOptions.length - 1)].fit;
  double? get _videoAspect =>
      embyAspectOptions[_aspect.clamp(0, embyAspectOptions.length - 1)].ratio;

  // ------------------------------------------------------------ 构建

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (node, event) {
          _handleKey(event);
          return KeyEventResult.ignored;
        },
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            // 锁定后控件全收（暂停时也不许露出来），只剩解锁徽章。
            final bool show =
                !controller.locked &&
                (controller.controlsVisible || !controller.playing);
            return MouseRegion(
              cursor: show ? SystemMouseCursors.basic : SystemMouseCursors.none,
              onHover: (_) {
                if (!_isDesktop) return;
                if (!controller.controlsVisible) {
                  controller.setControlsVisible(true);
                }
              },
              // 手势层只盖画面本身，控制层是它的兄弟节点叠在上面。
              // 以前整个 Stack 都包在外层 GestureDetector 里，进度条的
              // 横向拖动和画面横向手势在同一个手势竞技场里抢，点按也
              // 互相干扰——这是拖动跳变的一部分。分开后各管各的：
              // 拖进度条只进进度条，划画面只进画面手势。
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleControls,
                    // down 只记落点，确认是双击（onDoubleTap）才 seek：
                    // 旧版 down 就 seek，单击的第二次落下/误触都会跳。
                    onDoubleTapDown: (details) {
                      _doubleTapDx = details.localPosition.dx;
                    },
                    onDoubleTap: _isDesktop
                        ? _toggleFullscreen
                        : _onDoubleTapSeek,
                    onLongPressStart: _isDesktop ? null : _onLongPressStart,
                    onLongPressEnd: _isDesktop ? null : _onLongPressEnd,
                    onLongPressCancel: _isDesktop ? null : _onLongPressCancel,
                    onHorizontalDragStart: _isDesktop ? null : _onSeekDragStart,
                    onHorizontalDragUpdate: _isDesktop
                        ? null
                        : _onSeekDragUpdate,
                    onHorizontalDragEnd: _isDesktop ? null : _onSeekDragEnd,
                    onHorizontalDragCancel: _isDesktop
                        ? null
                        : _onSeekDragCancel,
                    onVerticalDragDown: _isDesktop ? null : _onVerticalDown,
                    onVerticalDragStart: _isDesktop ? null : _onVerticalStart,
                    onVerticalDragUpdate: _isDesktop ? null : _onVerticalUpdate,
                    onVerticalDragEnd: _isDesktop ? null : _onVerticalEnd,
                    onVerticalDragCancel: _isDesktop ? null : _onVerticalCancel,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildBackdrop(),
                        _buildVideoSurface(),
                        if (!controller.loading && controller.error.isEmpty)
                          _ChromeGradient(visible: show),
                      ],
                    ),
                  ),
                  if (controller.loading) IgnorePointer(child: _buildLoading()),
                  if (controller.error.isNotEmpty) _buildError(),
                  if (!controller.loading &&
                      controller.buffering &&
                      controller.error.isEmpty &&
                      !controller.completed)
                    IgnorePointer(child: _buildBuffering()),
                  if (!controller.loading && controller.error.isEmpty) ...[
                    _buildTopBar(show),
                    _buildCenterControls(show),
                    _buildBottomBar(show),
                    if (show && !controller.playing) _buildPauseBadgeStrip(),
                  ],
                  if (controller.locked) _buildLockedBadge(),
                  if (_rippleSide != 0)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Align(
                          alignment: _rippleSide < 0
                              ? Alignment.centerLeft
                              : Alignment.centerRight,
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey(_rippleTick),
                            tween: Tween(begin: 0, end: 1),
                            duration: const Duration(milliseconds: 450),
                            onEnd: () {
                              if (mounted) setState(() => _rippleSide = 0);
                            },
                            builder: (context, t, _) => Container(
                              width: 90 + 70 * t,
                              height: 90 + 70 * t,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 36,
                              ),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white.withValues(
                                  alpha: 0.16 * (1 - t),
                                ),
                                border: Border.all(
                                  color: Colors.white.withValues(
                                    alpha: 0.35 * (1 - t),
                                  ),
                                ),
                              ),
                              child: Icon(
                                _rippleSide < 0
                                    ? Icons.replay_10_rounded
                                    : Icons.forward_10_rounded,
                                color: Colors.white.withValues(
                                  alpha: 1 - t * 0.6,
                                ),
                                size: 40,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_hudLabel.isNotEmpty) _buildHud(),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// 首帧出来之前的背景图：点播放立刻有画面（详情页刚展示过，多半已在
  /// 图片缓存里），而不是黑屏转圈。首帧一到就撤掉，不挡视频。
  Widget _buildBackdrop() {
    final url = controller.backdropUrl;
    if (url == null || controller.hasVideoFrame) {
      return const ColoredBox(color: Colors.black);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.network(
          url,
          fit: BoxFit.cover,
          // 图片还没到/加载失败时就是黑底，不报错不闪。
          errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black),
        ),
        const ColoredBox(color: Color(0x59000000)),
      ],
    );
  }

  Widget _buildVideoSurface() {
    final videoController = controller.videoController;
    if (videoController == null) {
      return const SizedBox.expand();
    }
    final Widget child = Video(
      controller: videoController,
      controls: NoVideoControls,
      fit: _videoBoxFit,
      // 首帧前让下面的 backdrop 透出来，首帧后恢复黑底（letterbox）。
      fill: controller.hasVideoFrame ? Colors.black : Colors.transparent,
    );
    final ratio = _videoAspect;
    if (ratio == null) return child;
    // 4:3 / 16:9 这类具体比例：把画面裁成该比例居中显示。
    return Center(
      child: AspectRatio(aspectRatio: ratio, child: child),
    );
  }

  Widget _buildLoading() {
    return const Center(
      child: SizedBox(
        width: 34,
        height: 34,
        child: CircularProgressIndicator(
          strokeWidth: 2.4,
          color: Colors.white70,
        ),
      ),
    );
  }

  Widget _buildBuffering() {
    return Center(
      child: Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.18),
            width: 0.5,
          ),
        ),
        child: const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildError() {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 34,
                  color: Colors.white54,
                ),
                const SizedBox(height: 14),
                const Text(
                  '暂时无法播放',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  controller.error,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PillAction(
                      label: '返回',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 10),
                    _PillAction(
                      label: '重试',
                      filled: true,
                      onTap: controller.retry,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 顶栏

  Widget _buildTopBar(bool visible) {
    final item = controller.current;
    final series = item?.seriesName?.trim();
    final title = (series != null && series.isNotEmpty)
        ? series
        : (item?.name ?? widget.launch.title);
    final sub = item == null
        ? ''
        : [
            if (controller.episodeLabel.isNotEmpty) controller.episodeLabel,
            if (item.isEpisode) item.name,
          ].join(' · ');

    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: SafeArea(
        bottom: false,
        child: _ChromeFade(
          visible: visible,
          slide: const Offset(0, -0.35),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              _isDesktop ? 20 : 12,
              _isDesktop ? 14 : 8,
              _isDesktop ? 20 : 12,
              8,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CircleAction(
                  icon: Icons.arrow_back_ios_new_rounded,
                  iconSize: 17,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (sub.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.62),
                              fontSize: 12,
                            ),
                          ),
                        ],
                        // 透明水印徽章（4K / DV / Atmos…），不挡画面。
                        if (item != null && embyBadgesFor(item).isNotEmpty) ...[
                          const SizedBox(height: 5),
                          EmbyBadgeRow(
                            badges: embyBadgesFor(item),
                            alignment: WrapAlignment.start,
                            onDark: true,
                            maxCount: 6,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (widget.launch.episodes.length > 1)
                  _CircleAction(
                    icon: Icons.menu_book_rounded,
                    iconSize: 17,
                    onTap: _openEpisodes,
                  ),
                if (widget.launch.episodes.length > 1) const SizedBox(width: 8),
                _CircleAction(
                  icon: Icons.info_outline_rounded,
                  iconSize: 17,
                  onTap: _openInfo,
                ),
                const SizedBox(width: 8),
                _CircleAction(
                  icon: Icons.lock_open_rounded,
                  iconSize: 17,
                  onTap: controller.toggleLock,
                ),
                const SizedBox(width: 8),
                if (Platform.isIOS || Platform.isAndroid) ...[
                  _CircleAction(
                    icon: Icons.picture_in_picture_alt_rounded,
                    iconSize: 17,
                    onTap: _togglePip,
                  ),
                  const SizedBox(width: 8),
                ],
                _CircleAction(
                  icon: Icons.more_horiz_rounded,
                  iconSize: 19,
                  onTap: _openMore,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 暂停时底部上方的一条透明徽章（规格一览，不挡画面）。
  Widget _buildPauseBadgeStrip() {
    final item = controller.current;
    if (item == null) return const SizedBox.shrink();
    final badges = embyBadgesFor(item);
    if (badges.isEmpty) return const SizedBox.shrink();
    return Positioned(
      left: 0,
      right: 0,
      bottom: _isDesktop ? 118 : 96,
      child: IgnorePointer(
        child: EmbyBadgeRow(
          badges: badges,
          alignment: WrapAlignment.center,
          onDark: true,
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 中央

  Widget _buildCenterControls(bool visible) {
    final bool canPrev = controller.hasPrevious;
    final bool canNext = controller.hasNext;
    return Center(
      child: _ChromeFade(
        visible: visible,
        slide: const Offset(0, 0.12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CenterAction(
              icon: Icons.replay_10_rounded,
              size: 46,
              onTap: () =>
                  _seekBy(const Duration(seconds: -10), label: '快退 10 秒'),
            ),
            const SizedBox(width: 28),
            _PlayPauseButton(
              playing: controller.playing,
              onTap: controller.togglePlay,
            ),
            const SizedBox(width: 28),
            _CenterAction(
              icon: Icons.forward_10_rounded,
              size: 46,
              onTap: () =>
                  _seekBy(const Duration(seconds: 10), label: '快进 10 秒'),
            ),
            if (canPrev || canNext) ...[
              const SizedBox(width: 22),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CircleAction(
                    icon: Icons.skip_next_rounded,
                    iconSize: 18,
                    size: 38,
                    enabled: canNext,
                    onTap: canNext ? controller.playNext : null,
                  ),
                  const SizedBox(height: 8),
                  _CircleAction(
                    icon: Icons.skip_previous_rounded,
                    iconSize: 18,
                    size: 38,
                    enabled: canPrev,
                    onTap: canPrev ? controller.playPrevious : null,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 底栏

  Widget _buildBottomBar(bool visible) {
    final Duration total = controller.duration;
    final Duration shown = _dragging ? _dragPosition : controller.position;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: _ChromeFade(
          visible: visible,
          slide: const Offset(0, 0.35),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              _isDesktop ? 22 : 14,
              0,
              _isDesktop ? 22 : 14,
              _isDesktop ? 18 : 10,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.launch.isLive &&
                    controller.current?.currentProgram != null) ...[
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.redAccent,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'LIVE',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${controller.current!.name} · '
                          '${controller.current!.currentProgram!.name} '
                          '${controller.current!.currentProgram!.timeLabel}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _timeStyle(Colors.white),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: controller.current!.currentProgram!.progress,
                      minHeight: 3,
                      backgroundColor: Colors.white.withValues(alpha: 0.25),
                      color: Colors.redAccent,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Text(_fmt(shown), style: _timeStyle(Colors.white)),
                    const SizedBox(width: 6),
                    Text(
                      '/',
                      style: _timeStyle(Colors.white.withValues(alpha: 0.35)),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      total == Duration.zero ? '--:--' : _fmt(total),
                      style: _timeStyle(Colors.white.withValues(alpha: 0.62)),
                    ),
                    const Spacer(),
                    _StatusChip(
                      label: controller.decodeLabel,
                      value: controller.resolutionLabel,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _RexSeekBar(
                  position: shown,
                  duration: total,
                  buffer: controller.buffer,
                  enabled: total > Duration.zero && !widget.launch.isLive,
                  onDragStart: () {
                    setState(() {
                      _dragging = true;
                      _dragPosition = controller.position;
                      _dragStartPosition = controller.position;
                    });
                    _pauseAutoHide();
                  },
                  onDragUpdate: (value, delta, sensitivity) {
                    setState(() => _dragPosition = value);
                    _showHud(
                      '${_fmt(value)}  ${formatScrubDelta(delta)}'
                      '${sensitivity < 0.99 ? '  精细' : ''}',
                      icon: delta.isNegative
                          ? Icons.fast_rewind_rounded
                          : Icons.fast_forward_rounded,
                    );
                  },
                  onDragEnd: (value) {
                    // 松手才 seek，拖动全程只动预览，不惊动引擎。
                    controller.seek(value);
                    setState(() => _dragging = false);
                    _pauseAutoHide();
                  },
                  onDragCancel: () {
                    // 手势被取消（来电、多指…）：不 seek，预览收回。
                    setState(() => _dragging = false);
                    _pauseAutoHide();
                  },
                  onTapSeek: (value) {
                    controller.seek(value);
                    _pauseAutoHide();
                  },
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _ToolChip(
                        icon: Icons.speed_rounded,
                        label: '${_speedText(controller.speed)}×',
                        onTap: _openSpeed,
                      ),
                      _ToolChip(
                        icon: Icons.graphic_eq_rounded,
                        label: '音轨',
                        onTap: _openAudio,
                      ),
                      _ToolChip(
                        icon: Icons.subtitles_outlined,
                        label: _currentSubtitleLabel().isEmpty
                            ? '字幕'
                            : _currentSubtitleLabel(),
                        selected: _currentSubtitleLabel().isNotEmpty,
                        onTap: _openSubtitle,
                      ),
                      if (widget.launch.isLive &&
                          widget.launch.episodes.length > 1) ...[
                        _ToolChip(
                          icon: Icons.skip_previous_rounded,
                          label: '上一台',
                          onTap: () => controller.openIndex(
                            (controller.index -
                                    1 +
                                    widget.launch.episodes.length) %
                                widget.launch.episodes.length,
                          ),
                        ),
                        _ToolChip(
                          icon: Icons.skip_next_rounded,
                          label: '下一台',
                          onTap: () => controller.openIndex(
                            (controller.index + 1) %
                                widget.launch.episodes.length,
                          ),
                        ),
                        _ToolChip(
                          icon: Icons.list_alt_rounded,
                          label: '频道单',
                          onTap: _openEpisodes,
                        ),
                      ] else if (widget.launch.episodes.length > 1)
                        _ToolChip(
                          icon: Icons.video_library_outlined,
                          label: '选集',
                          onTap: _openEpisodes,
                        ),
                      _ToolChip(
                        icon: Icons.aspect_ratio_rounded,
                        label:
                            embyAspectOptions[_aspect.clamp(
                                  0,
                                  embyAspectOptions.length - 1,
                                )]
                                .label,
                        onTap: _openAspect,
                      ),
                      if (controller.chapters.isNotEmpty)
                        _ToolChip(
                          icon: Icons.bookmark_outline_rounded,
                          label: '章节',
                          onTap: _openChapters,
                        ),
                      _ToolChip(
                        icon: Icons.more_horiz_rounded,
                        label: '更多',
                        onTap: _openMore,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static TextStyle _timeStyle(Color color) => TextStyle(
    color: color,
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  Widget _buildLockedBadge() {
    // 不包 IgnorePointer：旧版徽章点了没反应，只能杀进程/等控件。
    // Center 只命中子控件，空白处手势照常穿透到画面层（被锁定拦截）。
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      bottom: 0,
      child: Center(
        child: GestureDetector(
          onTap: controller.toggleLock,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_rounded, size: 14, color: Colors.white70),
                SizedBox(width: 6),
                Text(
                  '已锁定，点此解锁',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHud() {
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: AnimatedOpacity(
            opacity: _hudLabel.isEmpty ? 0 : 1,
            duration: const Duration(milliseconds: 140),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.52),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                  width: 0.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_hudIcon != null)
                    Icon(_hudIcon, size: 22, color: Colors.white),
                  if (_hudIcon != null) const SizedBox(height: 6),
                  Text(
                    _hudLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 手势

  /// 画面横向手势 seek。与进度条是两套灵敏度（见 gestureSeekSpan）：
  /// 旧映射是「划满整屏 = 整部片」，2 小时电影小划 20px 就跳 3 分钟，
  /// 这正是「小拖跳几分钟」的手势版。现在划满封顶 2 分钟，
  /// 小划几像素就是几秒；松手才 seek，拖动中只看 HUD 预览。
  bool get _gesturesBlocked => controller.locked || _pipActive || _pipStarting;

  void _onDoubleTapSeek() {
    if (_gesturesBlocked) return;
    final dx = _doubleTapDx;
    if (dx == null) return;
    final width = MediaQuery.sizeOf(context).width;
    if (dx < width * 0.38) {
      setState(() {
        _rippleSide = -1;
        _rippleTick++;
      });
      _seekBy(const Duration(seconds: -10), label: '快退 10 秒');
    } else if (dx > width * 0.62) {
      setState(() {
        _rippleSide = 1;
        _rippleTick++;
      });
      _seekBy(const Duration(seconds: 10), label: '快进 10 秒');
    } else {
      _toggleControls();
    }
  }

  void _onSeekDragStart(DragStartDetails details) {
    if (_gesturesBlocked) return;
    if (controller.duration == Duration.zero) return;
    setState(() {
      _dragging = true;
      _dragPosition = controller.position;
      _dragStartPosition = controller.position;
    });
    _pauseAutoHide();
  }

  void _onSeekDragUpdate(DragUpdateDetails details) {
    if (!_dragging || _gesturesBlocked) return;
    final width = MediaQuery.sizeOf(context).width;
    final total = controller.duration;
    final delta = gestureSeekDelta(details.delta.dx, width, total);
    var next = _dragPosition + delta;
    if (next < Duration.zero) next = Duration.zero;
    if (next > total) next = total;
    setState(() => _dragPosition = next);
    final offset = next - _dragStartPosition;
    _showHud(
      '${_fmt(next)}  ${formatScrubDelta(offset)}',
      icon: offset.isNegative
          ? Icons.fast_rewind_rounded
          : Icons.fast_forward_rounded,
    );
  }

  void _onSeekDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    if (_gesturesBlocked) {
      setState(() => _dragging = false);
      return;
    }
    controller.seek(_dragPosition);
    setState(() => _dragging = false);
    _pauseAutoHide();
  }

  void _onSeekDragCancel() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    _pauseAutoHide();
  }

  /// 落点就存会话：侧别、起始值、落点纵坐标。亮度在落点重读
  /// （用户可能在控制中心改过），读回来且还没开始拖才更新起始值。
  void _onVerticalDown(DragDownDetails details) {
    _verticalSession = null;
    _verticalActive = false;
    if (_gesturesBlocked || !_brightnessVolumeGesture) return;
    final width = MediaQuery.sizeOf(context).width;
    final isVolume = details.localPosition.dx > width * 0.5;
    final token = ++_verticalToken;
    // 右侧竖滑调系统音量：起始值先用上次读到的系统音量，
    // 没读到先用应用内音量占位，落点异步重读回来再修正（同亮度）。
    _verticalUseSystemVolume = !_isDesktop;
    _verticalSession = EmbyVerticalGestureSession(
      isVolume: isVolume,
      startValue: isVolume
          ? (_lastSystemVolume != null
                ? _lastSystemVolume! * 100
                : controller.baseVolume)
          : _lastBrightness,
      startDy: details.localPosition.dy,
    );
    if (isVolume && !_isDesktop) {
      unawaited(() async {
        final value = await _readSystemVolume();
        if (!mounted || token != _verticalToken || _verticalActive) return;
        final session = _verticalSession;
        if (session == null || !session.isVolume) return;
        if (value == null) {
          // 系统音量读不到：本次会话回退应用内音量，起始值换 baseVolume。
          _verticalUseSystemVolume = false;
          _verticalSession = EmbyVerticalGestureSession(
            isVolume: true,
            startValue: controller.baseVolume,
            startDy: session.startDy,
          );
        } else {
          _verticalSession = EmbyVerticalGestureSession(
            isVolume: true,
            startValue: value * 100,
            startDy: session.startDy,
          );
        }
      }());
    }
    if (!isVolume) {
      unawaited(() async {
        try {
          final value = await ScreenBrightnessPlatform.instance.application;
          if (!mounted || token != _verticalToken || _verticalActive) return;
          _lastBrightness = value;
          final session = _verticalSession;
          if (session != null && !session.isVolume) {
            _verticalSession = EmbyVerticalGestureSession(
              isVolume: false,
              startValue: value,
              startDy: session.startDy,
            );
          }
        } catch (_) {
          // 读不到就用上次的值，不挡手势。
        }
      }());
    }
  }

  void _onVerticalStart(DragStartDetails details) {
    if (_gesturesBlocked || !_brightnessVolumeGesture) return;
    if (_verticalSession == null) {
      // down 没存上（被拦截后状态变了）就按 start 位置补一个会话。
      _onVerticalDown(
        DragDownDetails(
          globalPosition: details.globalPosition,
          localPosition: details.localPosition,
        ),
      );
      if (_verticalSession == null) return;
    }
    _verticalActive = true;
    _pauseAutoHide();
  }

  void _onVerticalUpdate(DragUpdateDetails details) {
    final session = _verticalSession;
    if (!_verticalActive || session == null || _gesturesBlocked) return;
    final height = MediaQuery.sizeOf(context).height;
    // 总位移计算（当前位置 - 落点），不再是起始值 + 单帧增量。
    if (session.isVolume) {
      final next = session.valueAt(details.localPosition.dy, height, 100);
      final icon = next <= 0.5
          ? Icons.volume_off_rounded
          : (next < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded);
      if (_verticalUseSystemVolume) {
        final token = ++_volumeApplyToken;
        unawaited(() async {
          try {
            await FlutterVolumeController.setVolume(next / 100);
            if (!mounted || token != _volumeApplyToken) return;
            _lastSystemVolume = next / 100;
            _showHud('系统音量 ${next.round()}%', icon: icon);
          } catch (_) {
            if (!mounted || token != _volumeApplyToken) return;
            // 系统音量写失败：本次会话回退应用内音量，如实提示。
            _verticalUseSystemVolume = false;
            controller.setVolume(next);
            _showHud('应用内音量 ${next.round()}%（系统音量不可用）', icon: icon);
          }
        }());
      } else {
        controller.setVolume(next);
        _showHud(
          _isDesktop
              ? '音量 ${next.round()}%'
              : '应用内音量 ${next.round()}%（系统音量不可用）',
          icon: icon,
        );
      }
    } else {
      final next = session.valueAt(details.localPosition.dy, height, 1);
      final token = ++_brightnessApplyToken;
      unawaited(() async {
        final ok = await _applyBrightness(next);
        // 失败不更新 HUD/状态；只认最后一次 apply 的结果，防乱序回写。
        if (!ok || !mounted || token != _brightnessApplyToken) return;
        _lastBrightness = next;
        _brightnessTouched = true;
        _showHud(
          '亮度 ${(next * 100).round()}%',
          icon: Icons.brightness_6_rounded,
        );
      }());
    }
  }

  void _onVerticalEnd(DragEndDetails details) => _finishVertical();

  void _onVerticalCancel() => _finishVertical();

  void _finishVertical() {
    _verticalActive = false;
    _verticalSession = null;
    _verticalToken++;
    _pauseAutoHide();
  }

  Future<bool> _applyBrightness(double value) async {
    try {
      await ScreenBrightnessPlatform.instance.setApplicationScreenBrightness(
        value,
      );
      return true;
    } catch (_) {
      // 平台不支持/失败：返回 false，调用方不更新 HUD 状态。
      return false;
    }
  }

  static String _fmt(Duration d) {
    final int h = d.inHours;
    final int m = d.inMinutes.remainder(60);
    final int s = d.inSeconds.remainder(60);
    final String mm = m.toString().padLeft(2, '0');
    final String ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }
}

// ---------------------------------------------------------------- 小部件

/// 控制层显隐动画：淡入淡出 + 轻微滑移，隐藏时不挡手势。
/// 以前控制层是条件渲染瞬间出现/消失，现在顶/中/底三层统一走这里。
class _ChromeFade extends StatelessWidget {
  const _ChromeFade({
    required this.visible,
    required this.slide,
    required this.child,
  });

  final bool visible;
  final Offset slide;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bool reduce = MediaQuery.disableAnimationsOf(context);
    final Duration duration = reduce
        ? Duration.zero
        : const Duration(milliseconds: 240);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: duration,
        curve: Curves.easeOut,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : slide,
          duration: duration,
          curve: const Cubic(0.2, 0.9, 0.2, 1.0),
          child: child,
        ),
      ),
    );
  }
}

/// 上下两道渐变遮罩（Rex 的 `PlayerChromeGradientView`）。
class _ChromeGradient extends StatelessWidget {
  const _ChromeGradient({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Column(
          children: [
            Container(
              height: 132,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xB3000000), Color(0x00000000)],
                ),
              ),
            ),
            const Spacer(),
            Container(
              height: 208,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xC7000000)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleAction extends StatelessWidget {
  const _CircleAction({
    required this.icon,
    required this.onTap,
    this.iconSize = 20,
    this.size = 38,
    this.enabled = true,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double iconSize;
  final double size;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    // 双材质圆形键：液态玻璃开 = GlassIconButton（拉伸+辉光），
    // 关 = 优化实色圆；深色高对比，保证视频上看得清。
    return LuAdaptiveIconButton(
      icon: icon,
      onTap: onTap,
      size: size,
      iconSize: iconSize,
      dark: true,
      enabled: enabled,
    );
  }
}

class _CenterAction extends StatelessWidget {
  const _CenterAction({
    required this.icon,
    required this.onTap,
    this.size = 46,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return _PressScale(
      onTap: onTap,
      scale: 0.9,
      child: SizedBox(
        width: size,
        height: size,
        child: Icon(icon, size: size, color: Colors.white),
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({required this.playing, required this.onTap});

  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _PressScale(
      onTap: onTap,
      scale: 0.92,
      child: Container(
        width: 68,
        height: 68,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
        child: Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            child: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              key: ValueKey<bool>(playing),
              size: 34,
              color: Colors.black,
            ),
          ),
        ),
      ),
    );
  }
}

class _PillAction extends StatelessWidget {
  const _PillAction({
    required this.label,
    required this.onTap,
    this.filled = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return _PressScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: filled ? Colors.white : Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: filled ? Colors.black : Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: LuAdaptiveChip(
        icon: icon,
        label: label,
        selected: selected,
        onTap: onTap,
        dark: true,
      ),
    );
  }
}

/// 右上角的解码 / 分辨率小标（Rex 的 `PlayerPlaybackStatusView`）。
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = value.isEmpty ? label : '$label · $value';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.72),
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 按压缩放（Rex 的 `PressScale`）。
class _PressScale extends StatefulWidget {
  const _PressScale({required this.child, this.onTap, this.scale = 0.95});

  final Widget child;
  final VoidCallback? onTap;
  final double scale;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? widget.scale : 1,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
          child: widget.child,
        ),
      ),
    );
  }
}

/// 自绘进度条。
///
/// 比 Material 的 Slider 准：命中区 26px、拖动时条子变粗、松手才 seek。
///
/// 拖动是**相对**的（数学在 emby_scrub_math.dart）：以拖动被识别那一刻的
/// 播放位置为锚点，手指横向移动与轨道宽度 1:1 换算；抓在轨道任何位置
/// 都不会先跳一下。手指纵向离开轨道越远灵敏度越低（精细拖动），
/// 气泡里实时显示目标时间 + 偏移量。点按轨道是绝对定位，但只在抬手、
/// 且没有形成拖动时才 seek——旧版 `onTapDown` 手指刚落下就先 seek 到
/// 落点，落点偏几十像素就是几分钟，这正是「小拖跳几分钟」的根源。
class _RexSeekBar extends StatefulWidget {
  const _RexSeekBar({
    required this.position,
    required this.duration,
    required this.buffer,
    required this.enabled,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.onTapSeek,
  });

  final Duration position;
  final Duration duration;
  final Duration buffer;
  final bool enabled;
  final VoidCallback onDragStart;

  /// (目标位置, 相对锚点的偏移, 当前灵敏度)
  final void Function(Duration value, Duration delta, double sensitivity)
  onDragUpdate;
  final ValueChanged<Duration> onDragEnd;
  final VoidCallback onDragCancel;
  final ValueChanged<Duration> onTapSeek;

  @override
  State<_RexSeekBar> createState() => _RexSeekBarState();
}

class _RexSeekBarState extends State<_RexSeekBar> {
  /// 命中区高度，轨道画在正中间。
  static const double _hitHeight = 26;

  EmbyScrubSession? _session;

  bool get _active => _session != null;

  static String _fmt(Duration d) {
    final int h = d.inHours;
    final int m = d.inMinutes.remainder(60);
    final int s = d.inSeconds.remainder(60);
    final String mm = m.toString().padLeft(2, '0');
    final String ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final double total = widget.duration.inMicroseconds.toDouble();
    final double progress = total <= 0
        ? 0
        : (widget.position.inMicroseconds / total).clamp(0.0, 1.0);
    final double buffered = total <= 0
        ? 0
        : (widget.buffer.inMicroseconds / total).clamp(0.0, 1.0);
    final session = _session;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth;
        return MouseRegion(
          cursor: widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 点按：抬手才 seek。形成拖动时 tap 识别器会输给 drag，
            // 这里不会误触发；拖动中也不会先跳到落点。
            onTapUp: widget.enabled
                ? (d) => widget.onTapSeek(
                    positionForTrackX(
                      d.localPosition.dx,
                      width,
                      widget.duration,
                    ),
                  )
                : null,
            onHorizontalDragStart: widget.enabled
                ? (_) {
                    setState(() {
                      _session = EmbyScrubSession(
                        startPosition: widget.position,
                        duration: widget.duration,
                        trackWidth: width,
                      );
                    });
                    widget.onDragStart();
                  }
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (d) {
                    final active = _session;
                    if (active == null) return;
                    // 纵向离开轨道中心越远越精细；横向增量 1:1 积分。
                    active.add(d.delta.dx, d.localPosition.dy - _hitHeight / 2);
                    setState(() {});
                    widget.onDragUpdate(
                      active.position,
                      active.delta,
                      active.sensitivity,
                    );
                  }
                : null,
            onHorizontalDragEnd: widget.enabled
                ? (_) {
                    final active = _session;
                    setState(() => _session = null);
                    if (active != null) widget.onDragEnd(active.position);
                  }
                : null,
            onHorizontalDragCancel: () {
              if (_session == null) return;
              setState(() => _session = null);
              widget.onDragCancel();
            },
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                SizedBox(
                  height: _hitHeight,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 130),
                      height: _active ? 6 : 3.5,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: ColoredBox(
                                color: Colors.white.withValues(alpha: 0.22),
                              ),
                            ),
                            Positioned.fill(
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: buffered,
                                child: ColoredBox(
                                  color: Colors.white.withValues(alpha: 0.38),
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: progress,
                                child: const ColoredBox(color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // 拖动时浮现的拇指：位置跟预览进度走、带投影，松手缩回。
                Positioned(
                  left: (width * progress).clamp(0.0, width) - 8,
                  top: 5,
                  child: IgnorePointer(
                    child: AnimatedScale(
                      scale: _active ? 1 : 0.55,
                      duration: const Duration(milliseconds: 160),
                      curve: const Cubic(0.34, 1.42, 0.44, 1.0),
                      child: AnimatedOpacity(
                        opacity: _active ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.35),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 拖动气泡：目标时间 + 偏移，精细模式时多一个标记。
                // 跟着拇指走、夹在轨道范围内，不被手指挡住。
                if (session != null)
                  Positioned(
                    left: ((width * progress) - 52).clamp(
                      0.0,
                      width > 104 ? width - 104 : 0.0,
                    ),
                    bottom: _hitHeight + 6,
                    child: IgnorePointer(
                      child: Container(
                        width: 104,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.18),
                            width: 0.5,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _fmt(session.position),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            Text(
                              '${formatScrubDelta(session.delta)}'
                              '${session.sensitivity < 0.99 ? ' · 精细' : ''}',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
