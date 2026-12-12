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
  final clamped =
      quarter < minMicros ? minMicros : (quarter > maxMicros ? maxMicros : quarter);
  // 时长本身比下限还短时，划满也不能超过全片。
  final capped =
      clamped > duration.inMicroseconds ? duration.inMicroseconds : clamped;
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
