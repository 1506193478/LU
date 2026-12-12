import 'package:flutter/material.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/services/storage/settings_keys.dart';
import 'package:XL/services/storage/storage.dart';

/// Emby 媒体徽章：4K / HDR10 / Dolby Vision / Atmos / HEVC / 码率 /
/// 大小 / 字幕语言 / 容器 / 类型（直播·有声书·音乐）……
///
/// Clara 定稿的视觉：**透明水印字标**——没有液态玻璃、没有实色底块、
/// 没有书法字体，只剩等级色粗体字 + 细微描边阴影浮在画面上，不遮挡
/// 海报。等级配色：金 = 最高规格（4K / Dolby Vision / Atmos /
/// REMUX），蓝 = 高清，灰 = 普通，红 = 直播 / 新增。液态玻璃总开关
/// 不影响徽章（两种材质下都是透明字标）。
///
/// 分两层：
/// - **数据层** [embyBadgesFor]：纯函数，从 [EmbyMediaSource] 的流信息
///   算出徽章列表，不依赖 UI，可单独测；
/// - **展示层** [EmbyBadgeRow] / [EmbyBadgeCorner]：透明字标，
///   类别开关 / 大小 / 底衬浓度走 [EmbyBadgePrefs]（Emby 设置里调）。
enum EmbyBadgeKind {
  resolution,
  hdr,
  fps,
  codec,
  audio,
  bitrate,
  size,
  subtitle,
  container,
  type,
}

/// 徽章等级（决定字色）。
enum EmbyBadgeTier { gold, blue, grey, red }

/// 设置里的徽章类别分组。
enum EmbyBadgeCategory {
  quality('quality', '画质', '分辨率 / HDR / 帧率 / 编码'),
  audio('audio', '音频', '全景声 / DTS / 声道'),
  subtitle('subtitle', '字幕', '字幕语言'),
  meta('meta', '规格', '码率 / 大小 / 容器'),
  type('type', '类型', '直播 / 有声书 / 音乐');

  const EmbyBadgeCategory(this.key, this.label, this.description);

  final String key;
  final String label;
  final String description;

  bool contains(EmbyBadgeKind kind) => switch (this) {
        EmbyBadgeCategory.quality => kind == EmbyBadgeKind.resolution ||
            kind == EmbyBadgeKind.hdr ||
            kind == EmbyBadgeKind.fps ||
            kind == EmbyBadgeKind.codec,
        EmbyBadgeCategory.audio => kind == EmbyBadgeKind.audio,
        EmbyBadgeCategory.subtitle => kind == EmbyBadgeKind.subtitle,
        EmbyBadgeCategory.meta => kind == EmbyBadgeKind.bitrate ||
            kind == EmbyBadgeKind.size ||
            kind == EmbyBadgeKind.container,
        EmbyBadgeCategory.type => kind == EmbyBadgeKind.type,
      };
}

class EmbyBadge {
  const EmbyBadge(this.label, this.kind);

  final String label;
  final EmbyBadgeKind kind;

  EmbyBadgeTier get tier {
    final label = this.label;
    if (label == '直播' || label == 'LIVE' || label == '新增') {
      return EmbyBadgeTier.red;
    }
    const gold = {
      '4K',
      'Dolby Vision',
      'HDR10+',
      'Dolby Atmos',
      'DTS:X',
      'REMUX',
      '原盘',
    };
    if (gold.contains(label) || label.startsWith('Dolby Atmos')) {
      return EmbyBadgeTier.gold;
    }
    const blue = {
      '2K',
      '1080P',
      'HDR10',
      'HLG',
      'HEVC',
      'AV1',
      'TrueHD',
      'DTS',
      'Dolby Digital+',
      'FLAC',
    };
    if (blue.contains(label) ||
        label.startsWith('TrueHD') ||
        label.startsWith('DTS ') ||
        label.startsWith('Dolby Digital+')) {
      return EmbyBadgeTier.blue;
    }
    return EmbyBadgeTier.grey;
  }

  @override
  String toString() => label;
}

/// 徽章视觉参数（唯一调整点）。
abstract final class EmbyBadgeStyle {
  static const double fontSize = 11;
  static const FontWeight fontWeight = FontWeight.w800;

  /// 英文 / 数字拉开一点字距，有展示体的感觉，但保持清晰粗体。
  static const double letterSpacing = 0.6;
  static const double spacing = 10;
  static const double runSpacing = 4;

  /// 底衬（浓度 > 0 时才画）：圆角小衬底，默认浓度 0 = 全透明。
  static const EdgeInsets backdropPadding =
      EdgeInsets.symmetric(horizontal: 5, vertical: 2);
  static const double backdropRadius = 5;

  /// 等级字色（压在海报 / 深色画面上）。
  static const Map<EmbyBadgeTier, Color> tierColorsDark = {
    EmbyBadgeTier.gold: Color(0xFFFFC94D),
    EmbyBadgeTier.blue: Color(0xFF6FB7FF),
    EmbyBadgeTier.grey: Color(0xFFDDE4EE),
    EmbyBadgeTier.red: Color(0xFFFF5A5A),
  };

  /// 等级字色（浅色页面底上，加深保证可读）。
  static const Map<EmbyBadgeTier, Color> tierColorsLight = {
    EmbyBadgeTier.gold: Color(0xFFB97E10),
    EmbyBadgeTier.blue: Color(0xFF1D6FD1),
    EmbyBadgeTier.grey: Color(0xFF5B6675),
    EmbyBadgeTier.red: Color(0xFFD92D20),
  };

  /// 细微描边阴影：亮海报上也读得清，又不形成底块遮挡。
  static const List<Shadow> textShadows = [
    Shadow(color: Color(0xCC000000), blurRadius: 3, offset: Offset(0, 1)),
    Shadow(color: Color(0x66000000), blurRadius: 8),
  ];
}

/// 徽章偏好（Emby 设置 → 媒体徽章）：类别开关 / 大小 / 底衬浓度。
///
/// [revision] 让已打开的页面在改设置后立刻刷新徽章，不用重进。
abstract final class EmbyBadgePrefs {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Set<EmbyBadgeCategory> get enabledCategories {
    final raw = GStorage.getSetting(SettingsKeys.embyBadgeCategories).trim();
    if (raw.isEmpty) return EmbyBadgeCategory.values.toSet();
    final keys = raw.split(',').map((e) => e.trim()).toSet();
    return EmbyBadgeCategory.values
        .where((c) => keys.contains(c.key))
        .toSet();
  }

  static bool isEnabled(EmbyBadgeCategory category) =>
      enabledCategories.contains(category);

  static Future<void> setCategoryEnabled(
    EmbyBadgeCategory category,
    bool enabled,
  ) async {
    final next = enabledCategories;
    if (enabled) {
      next.add(category);
    } else {
      next.remove(category);
    }
    // 全开存空串（与默认值一致）；全关存哨兵，避免被当成全开。
    final value = next.length == EmbyBadgeCategory.values.length
        ? ''
        : next.isEmpty
            ? 'none'
            : next.map((c) => c.key).join(',');
    await GStorage.putSetting(SettingsKeys.embyBadgeCategories, value);
    revision.value++;
  }

  /// 字号倍率 0.8–1.3。
  static double get sizeScale =>
      GStorage.getSetting(SettingsKeys.embyBadgeSize).clamp(0.8, 1.3);

  static Future<void> setSizeScale(double value) async {
    await GStorage.putSetting(
      SettingsKeys.embyBadgeSize,
      value.clamp(0.8, 1.3),
    );
    revision.value++;
  }

  /// 底衬浓度 0–0.45，默认 0（全透明）。
  static double get backdropAlpha =>
      GStorage.getSetting(SettingsKeys.embyBadgeBackdrop).clamp(0.0, 0.45);

  static Future<void> setBackdropAlpha(double value) async {
    await GStorage.putSetting(
      SettingsKeys.embyBadgeBackdrop,
      value.clamp(0.0, 0.45),
    );
    revision.value++;
  }

  /// 按类别开关过滤；展示层统一走这里，各页面不用自己滤。
  static List<EmbyBadge> filter(List<EmbyBadge> badges) {
    final enabled = enabledCategories;
    if (enabled.length == EmbyBadgeCategory.values.length) return badges;
    return badges
        .where((b) => enabled.any((c) => c.contains(b.kind)))
        .toList();
  }
}

/// 从条目 + 媒体源算徽标。
///
/// [source] 不传时用条目自带的第一份媒体源（详情 / 单集列表请求带
/// `MediaSources` 时才有）；两者都没有就只剩类型徽标（如「直播」）。
/// 顺序固定：分辨率 → HDR → 帧率 → 编码 → 音频 → 码率 → 大小 →
/// 字幕 → 容器 → 类型，详情 meta 行和集卡共用同一顺序。
List<EmbyBadge> embyBadgesFor(EmbyItem item, {EmbyMediaSource? source}) {
  final effective =
      source ?? (item.mediaSources.isEmpty ? null : item.mediaSources.first);
  final badges = <EmbyBadge>[];

  final video = effective?.videoStream;
  if (video != null) {
    final resolution = _resolutionLabel(video);
    if (resolution != null) {
      badges.add(EmbyBadge(resolution, EmbyBadgeKind.resolution));
    }
    badges.add(EmbyBadge(_hdrLabel(video), EmbyBadgeKind.hdr));
    final fps = _fpsLabel(video.frameRate);
    if (fps != null) badges.add(EmbyBadge(fps, EmbyBadgeKind.fps));
    final codec = _videoCodecLabel(video.codec);
    if (codec != null) badges.add(EmbyBadge(codec, EmbyBadgeKind.codec));
  }

  final audio = effective?.defaultAudioStream;
  if (audio != null) {
    final label = _audioLabel(audio);
    if (label != null) badges.add(EmbyBadge(label, EmbyBadgeKind.audio));
  }

  final bitrate = effective?.bitrate ?? video?.bitRate;
  if (bitrate != null && bitrate > 0) {
    badges.add(EmbyBadge(
      '${(bitrate / 1000000).toStringAsFixed(1)} Mbps',
      EmbyBadgeKind.bitrate,
    ));
  }

  final size = effective?.sizeBytes;
  if (size != null && size > 0) {
    badges.add(EmbyBadge(_sizeLabel(size), EmbyBadgeKind.size));
  }

  if (effective != null) {
    final subtitle = _subtitleLabel(effective);
    if (subtitle != null) {
      badges.add(EmbyBadge(subtitle, EmbyBadgeKind.subtitle));
    }
    final container = effective.container.trim();
    if (container.isNotEmpty) {
      badges.add(
          EmbyBadge(container.toUpperCase(), EmbyBadgeKind.container));
    }
  }

  final type = _typeLabel(item.type);
  if (type != null) badges.add(EmbyBadge(type, EmbyBadgeKind.type));

  return badges;
}

String? _resolutionLabel(EmbyMediaStream video) {
  final width = video.width ?? 0;
  final height = video.height ?? 0;
  if (width <= 0 && height <= 0) return null;
  if (width >= 3800 || height >= 2000) return '4K';
  if (width >= 2500 || height >= 1400) return '2K';
  if (width >= 1900 || height >= 1000) return '1080P';
  if (width >= 1200 || height >= 700) return '720P';
  if (height > 0) return '${height}P';
  return null;
}

/// HDR 档位。服务端给的信息参差不齐：Jellyfin 的 `VideoRangeType`
/// 最全（`DOVI` / `HDR10` / `HLG`），Emby 常只有 `VideoRange=HDR`，
/// 再不行就从 DisplayTitle / Profile 里找关键词。都判断不出 HDR
/// 才标 SDR——有视频流就一定给一个，meta 行才不会缺一块。
String _hdrLabel(EmbyMediaStream video) {
  final haystack =
      '${video.videoRangeType} ${video.videoRange} ${video.profile} '
              '${video.displayTitle}'
          .toLowerCase();
  if (haystack.contains('dovi') ||
      haystack.contains('dolby vision') ||
      haystack.contains('dolbyvision')) {
    return 'Dolby Vision';
  }
  if (haystack.contains('hdr10+') || haystack.contains('hdr10plus')) {
    return 'HDR10+';
  }
  if (haystack.contains('hlg')) return 'HLG';
  if (haystack.contains('hdr')) return 'HDR10';
  return 'SDR';
}

String? _fpsLabel(double? frameRate) {
  if (frameRate == null || frameRate <= 0) return null;
  // 23.976 / 29.97 这类广播帧率按整数显示就够了，meta 行不放小数。
  return '${frameRate.round()} FPS';
}

String? _videoCodecLabel(String codec) => switch (codec.toLowerCase()) {
      'hevc' || 'h265' || 'x265' => 'HEVC',
      'av1' => 'AV1',
      'h264' || 'avc' || 'x264' => 'H.264',
      'vp9' => 'VP9',
      'vp8' => 'VP8',
      'mpeg4' => 'MPEG-4',
      'mpeg2video' => 'MPEG-2',
      'vc1' => 'VC-1',
      '' => null,
      final other => other.toUpperCase(),
    };

/// 音频徽标：Atmos / DTS:X 优先（它们是 Profile 不是 Codec），
/// 再按编码给名字，5.1 / 7.1 声道数跟在后面。
String? _audioLabel(EmbyMediaStream audio) {
  final haystack =
      '${audio.profile} ${audio.displayTitle} ${audio.channelLayout}'
          .toLowerCase();
  final String? base;
  if (haystack.contains('atmos')) {
    base = 'Dolby Atmos';
  } else if (haystack.contains('dts:x') || haystack.contains('dts-x')) {
    base = 'DTS:X';
  } else {
    base = switch (audio.codec.toLowerCase()) {
      'truehd' => 'TrueHD',
      'dca' || 'dts' => 'DTS',
      'eac3' => 'Dolby Digital+',
      'ac3' => 'Dolby Digital',
      'aac' => 'AAC',
      'flac' => 'FLAC',
      'opus' => 'Opus',
      'mp3' => 'MP3',
      'alac' => 'ALAC',
      'pcm_s16le' || 'pcm_s24le' || 'pcm' => 'PCM',
      '' => null,
      final other => other.toUpperCase(),
    };
  }
  if (base == null) return null;
  final channels = audio.channels ?? 0;
  final layout = switch (channels) {
    8 => '7.1',
    7 => '6.1',
    6 => '5.1',
    _ => '',
  };
  return layout.isEmpty ? base : '$base $layout';
}

String _sizeLabel(int bytes) {
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
  return '${(bytes / mb).toStringAsFixed(0)} MB';
}

/// 字幕语言徽标：「字幕 中/英/日」。语言码三字 / 两字都认，
/// 认不出的跳过（宁可少标也不标错）；强制字幕不单独算一种语言。
String? _subtitleLabel(EmbyMediaSource source) {
  const names = <String, String>{
    'chi': '中', 'zho': '中', 'zh': '中', 'chs': '中', 'cht': '繁',
    'eng': '英', 'en': '英',
    'jpn': '日', 'ja': '日',
    'kor': '韩', 'ko': '韩',
    'fre': '法', 'fra': '法', 'fr': '法',
    'ger': '德', 'deu': '德', 'de': '德',
    'spa': '西', 'es': '西',
    'rus': '俄', 'ru': '俄',
    'ita': '意', 'it': '意',
    'por': '葡', 'pt': '葡',
    'ara': '阿', 'ar': '阿',
    'hin': '印', 'hi': '印',
    'tha': '泰', 'th': '泰',
    'vie': '越', 'vi': '越',
    'ind': '印尼', 'id': '印尼',
  };
  final langs = <String>[];
  for (final stream in source.mediaStreams) {
    if (!stream.isSubtitle) continue;
    final name = names[stream.language.toLowerCase().trim()];
    if (name != null && !langs.contains(name)) langs.add(name);
    if (langs.length >= 4) break;
  }
  if (langs.isEmpty) return null;
  return '字幕 ${langs.join('/')}';
}

String? _typeLabel(String type) => switch (type) {
      'TvChannel' || 'LiveTvChannel' => '直播',
      'AudioBook' => '有声书',
      'Audio' || 'MusicAlbum' || 'MusicArtist' => '音乐',
      _ => null,
    };

/// 一排透明水印徽章。
///
/// [onDark] = 压在海报 / 渐变 / 视频上（亮等级色 + 阴影描边）；
/// 否则按浅色页面底取深等级色。[maxCount] 截断（集卡 / 海报角只放
/// 前几个），null = 全放并自动换行。类别开关 / 大小 / 底衬浓度
/// 自动跟 [EmbyBadgePrefs]，改设置即时刷新。
class EmbyBadgeRow extends StatelessWidget {
  const EmbyBadgeRow({
    super.key,
    required this.badges,
    this.alignment = WrapAlignment.center,
    this.onDark = false,
    this.maxCount,
  });

  final List<EmbyBadge> badges;
  final WrapAlignment alignment;
  final bool onDark;
  final int? maxCount;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: EmbyBadgePrefs.revision,
      builder: (context, _, _) {
        final filtered = EmbyBadgePrefs.filter(badges);
        final shown =
            maxCount == null ? filtered : filtered.take(maxCount!).toList();
        if (shown.isEmpty) return const SizedBox.shrink();
        return Wrap(
          alignment: alignment,
          spacing: EmbyBadgeStyle.spacing,
          runSpacing: EmbyBadgeStyle.runSpacing,
          children: [
            for (final badge in shown)
              _EmbyBadgeText(badge: badge, onDark: onDark),
          ],
        );
      },
    );
  }
}

/// 海报角标：左上角竖排最多 3 个最高优先级徽章（数据层顺序即优先级）。
class EmbyBadgeCorner extends StatelessWidget {
  const EmbyBadgeCorner({super.key, required this.badges, this.maxCount = 3});

  final List<EmbyBadge> badges;
  final int maxCount;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: EmbyBadgePrefs.revision,
      builder: (context, _, _) {
        final shown =
            EmbyBadgePrefs.filter(badges).take(maxCount).toList();
        if (shown.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final badge in shown) ...[
              _EmbyBadgeText(badge: badge, onDark: true),
              const SizedBox(height: 2),
            ],
          ],
        );
      },
    );
  }
}

class _EmbyBadgeText extends StatelessWidget {
  const _EmbyBadgeText({required this.badge, required this.onDark});

  final EmbyBadge badge;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final colors = onDark
        ? EmbyBadgeStyle.tierColorsDark
        : EmbyBadgeStyle.tierColorsLight;
    final text = Text(
      badge.label,
      style: TextStyle(
        color: colors[badge.tier],
        fontSize: EmbyBadgeStyle.fontSize * EmbyBadgePrefs.sizeScale,
        fontWeight: EmbyBadgeStyle.fontWeight,
        letterSpacing: EmbyBadgeStyle.letterSpacing,
        height: 1.15,
        shadows: onDark ? EmbyBadgeStyle.textShadows : null,
      ),
    );
    final alpha = EmbyBadgePrefs.backdropAlpha;
    if (alpha <= 0) return text;
    return Container(
      padding: EmbyBadgeStyle.backdropPadding,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(EmbyBadgeStyle.backdropRadius),
      ),
      child: text,
    );
  }
}
