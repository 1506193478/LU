/// Emby 播放器拖动进度的纯数学部分（不依赖 Flutter，可单测）。
///
/// 为什么单独抽出来：之前「小拖一下跳好几分钟」就是出在这里的映射方式上——
/// 进度条用的是**绝对定位**（手指落在哪，进度就跳到哪），而且
/// `onTapDown` 在手指刚落下、拖动还没被识别时就先 seek 了一次。
/// 拇指只有 16px、手指落点偏个 20~30px 很正常，2 小时电影在 360px 宽的
/// 竖屏进度条上 1px ≈ 20 秒，落点偏差直接变成几分钟的跳变；再加上横向
/// 拖动要先越过 ~18px 的 touch slop 才被识别，第一次 update 的绝对坐标
/// 又把这段 slop 距离也算进了 seek 量。
///
/// 现在的规则：
///   * 拖动是**相对**的：以拖动被识别那一刻的播放位置为锚点，之后手指
///     横向移动多少 px，进度就按「轨道宽度 = 全片时长」1:1 移动多少。
///     抓在轨道任何位置都不会先跳一下。
///   * 手指纵向离开轨道越远，灵敏度越低（精细拖动），最低降到 8%，
///     长片也能拖出秒级精度；回到轨道附近自动恢复 1:1。
///   * 点按轨道仍然是绝对定位（点哪去哪），但只在抬手且没有形成拖动时
///     才 seek，不再 `onTapDown` 抢跑。
///   * 画面横向手势 seek 与进度条是两套灵敏度：整屏划满最多跳
///     [gestureSeekSpan]（封顶 2 分钟），不再是「划满 = 整部片」。
library;

/// 精细拖动的灵敏度：[dyFromTrack] 是手指与轨道中心的纵向距离（px）。
///
/// 24px 以内（手指基本还压在轨道上）保持 1:1；之后按双曲线衰减，
/// 离开约 115px 时约 25%，最低不低于 8%。
double fineScrubSensitivity(double dyFromTrack) {
  final distance = dyFromTrack.abs();
  const double deadZone = 24;
  if (distance <= deadZone) return 1;
  final sensitivity = 1 / (1 + (distance - deadZone) / 38);
  return sensitivity < 0.08 ? 0.08 : sensitivity;
}

/// 一次进度条拖动会话。
///
/// 构造时锚定起始位置，[add] 按增量累积（灵敏度随纵向距离实时变化，
/// 所以必须增量积分，不能用总位移乘当前灵敏度，否则手指上下移动时
/// 进度会自己漂移）。
class EmbyScrubSession {
  EmbyScrubSession({
    required this.startPosition,
    required this.duration,
    required this.trackWidth,
  }) : _positionMicros = startPosition.inMicroseconds.toDouble();

  /// 拖动开始（被识别）那一刻的播放位置，锚点。
  final Duration startPosition;

  final Duration duration;

  /// 进度条轨道宽度（px）。横向位移与时长的换算基准：划满轨道 = 全片。
  final double trackWidth;

  double _positionMicros;

  /// 当前灵敏度（最近一次 [add] 的纵向距离决定），UI 用来提示「精细」。
  double sensitivity = 1;

  bool get _valid => trackWidth > 0 && duration > Duration.zero;

  /// 累积一段横向位移。[dxDelta] 为本次事件的横向增量（px），
  /// [dyFromTrack] 为手指当前与轨道中心的纵向距离（px）。
  void add(double dxDelta, double dyFromTrack) {
    sensitivity = fineScrubSensitivity(dyFromTrack);
    if (!_valid) return;
    _positionMicros +=
        dxDelta / trackWidth * duration.inMicroseconds * sensitivity;
    final max = duration.inMicroseconds.toDouble();
    if (_positionMicros < 0) _positionMicros = 0;
    if (_positionMicros > max) _positionMicros = max;
  }

  /// 当前拖到的位置（已夹在 0 ~ duration 内）。
  Duration get position => Duration(microseconds: _positionMicros.round());

  /// 相对锚点的偏移，正负都可能，UI 气泡里显示。
  Duration get delta => position - startPosition;
}

/// 点按轨道时的绝对定位：[dx] 是落点在轨道内的横坐标（px）。
Duration positionForTrackX(double dx, double trackWidth, Duration duration) {
  if (trackWidth <= 0 || duration <= Duration.zero) return Duration.zero;
  final ratio = (dx / trackWidth).clamp(0.0, 1.0);
  return Duration(microseconds: (duration.inMicroseconds * ratio).round());
}

/// 画面横向手势划满整屏对应的时长。
///
/// 与进度条分开：手势是「快进/快退一段」，不是「定位到全片某处」。
/// 取全片的 1/4，但夹在 30 秒 ~ 2 分钟之间——短视频划满也至少有 30 秒
/// 的行程感，长片划满最多 2 分钟，小划一下就是几秒，不会跳几分钟。
Duration gestureSeekSpan(Duration duration) {
  if (duration <= Duration.zero) return Duration.zero;
  final quarter = duration.inMicroseconds ~/ 4;
  const minMicros = 30 * Duration.microsecondsPerSecond;
  const maxMicros = 120 * Duration.microsecondsPerSecond;
  final clamped = quarter < minMicros
      ? minMicros
      : (quarter > maxMicros ? maxMicros : quarter);
  // 时长本身比下限还短时，划满也不能超过全片。
  final capped = clamped > duration.inMicroseconds
      ? duration.inMicroseconds
      : clamped;
  return Duration(microseconds: capped);
}

/// 画面横向手势一段位移对应的时长增量。
Duration gestureSeekDelta(
  double dxDelta,
  double screenWidth,
  Duration duration,
) {
  if (screenWidth <= 0 || duration <= Duration.zero) return Duration.zero;
  final span = gestureSeekSpan(duration);
  return Duration(
    microseconds: (dxDelta / screenWidth * span.inMicroseconds).round(),
  );
}

/// 气泡里的偏移文案：`+0:45` / `-12:03` / `+0:00`。
String formatScrubDelta(Duration delta) {
  final sign = delta.isNegative ? '-' : '+';
  final abs = delta.abs();
  final h = abs.inHours;
  final m = abs.inMinutes.remainder(60);
  final s = abs.inSeconds.remainder(60);
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$sign$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$sign$m:$ss';
}

/// 竖向手势（音量 / 亮度）一次拖动的会话。
///
/// 旧实现是「起始值 + 本次增量」：`_onVerticalUpdate` 拿
/// `details.delta.dy`（单帧增量）去加拖动开始时记下的起始值，
/// 增量不累积，所以手指划多远都只相当于最后一帧那几像素，
/// 音量/亮度几乎不动，松手再划又从新值算——表现就是「上下滑没反应 /
/// 跳一下」。正确做法：落点（drag down）时存下起始值、侧别和落点，
/// 之后一律用**总位移**（当前位置 - 落点）算。
class EmbyVerticalGestureSession {
  const EmbyVerticalGestureSession({
    required this.isVolume,
    required this.startValue,
    required this.startDy,
  });

  /// true=右侧音量，false=左侧亮度。落点时定死，拖动中不许换边。
  final bool isVolume;

  /// 落点那一刻的值：音量 0~100（系统音量百分比，回退时为应用内音量），亮度 0~1。
  final double startValue;

  /// 落点的纵坐标（px）。
  final double startDy;

  /// 划满 [screenHeight] 的 60% 走完整个量程（[fullRange]：
  /// 音量 100、亮度 1）。[currentDy] 是手指当前纵坐标，
  /// 用总位移算，所以来回划严格可逆、不漂移。
  double valueAt(double currentDy, double screenHeight, double fullRange) {
    if (screenHeight <= 0 || fullRange <= 0) return startValue;
    final totalDy = currentDy - startDy;
    final next = startValue - totalDy / (screenHeight * 0.6) * fullRange;
    return next.clamp(0.0, fullRange);
  }
}

/// 一帧采样统计（黑屏判定用）。
class EmbyFrameLumaStats {
  const EmbyFrameLumaStats({
    required this.meanLuma,
    required this.brightRatio,
    required this.sampleCount,
  });

  /// 采样点平均亮度 0~255。
  final double meanLuma;

  /// 亮度 > 16 的采样点占比 0~1。
  final double brightRatio;

  final int sampleCount;

  /// 是否判黑。阈值极低防暗场误报：夜戏/暗场平均亮度也远高于 2，
  /// 只有解码出不来帧的那种纯黑才同时满足平均 <=2 且几乎没有亮点。
  bool get isBlack => sampleCount > 0 && meanLuma <= 2 && brightRatio <= 0.001;
}

/// 对 RGBA 像素缓冲稀疏采样算亮度统计（纯函数，可单测）。
///
/// 只采画面中部（横 20%~80%、纵 20%~80%）的网格点：避开信箱黑边和
/// 台标/水印角落，84 个点足够判黑，解码后的逐像素扫描没必要。
/// [rgba] 是 `ImageByteFormat.rawRgba` 的字节，[width]/[height] 是像素尺寸。
EmbyFrameLumaStats sampleFrameLuma(
  List<int> rgba,
  int width,
  int height, {
  int columns = 12,
  int rows = 7,
}) {
  if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
    return const EmbyFrameLumaStats(
      meanLuma: 0,
      brightRatio: 0,
      sampleCount: 0,
    );
  }
  var sum = 0.0;
  var bright = 0;
  var count = 0;
  for (var row = 0; row < rows; row++) {
    final y = (height * (0.2 + 0.6 * (rows == 1 ? 0.5 : row / (rows - 1))))
        .floor()
        .clamp(0, height - 1);
    for (var col = 0; col < columns; col++) {
      final x =
          (width * (0.2 + 0.6 * (columns == 1 ? 0.5 : col / (columns - 1))))
              .floor()
              .clamp(0, width - 1);
      final i = (y * width + x) * 4;
      // Rec.601 亮度，足够判黑。
      final luma = 0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2];
      sum += luma;
      if (luma > 16) bright++;
      count++;
    }
  }
  return EmbyFrameLumaStats(
    meanLuma: count == 0 ? 0 : sum / count,
    brightRatio: count == 0 ? 0 : bright / count,
    sampleCount: count,
  );
}
