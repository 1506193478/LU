import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/theme/rex_design.dart';

/// Emby 媒体徽标：4K / HDR10 / Dolby Vision / Atmos / HEVC / 码率 /
/// 大小 / 字幕语言 / 容器 / 类型（直播·有声书·音乐）……
///
/// 分两层：
/// - **数据层** [embyBadgesFor]：纯函数，从 [EmbyMediaSource] 的流信息
///   算出徽标列表，不依赖 UI，可单独测；
/// - **展示层** [EmbyBadgeRow]：把徽标画成一排小胶囊，玻璃 / 实色
///   双材质跟全局液态玻璃总开关走（关玻璃 = 同位置同尺寸的实色，
///   不回旧 UI）。
///
/// 视觉参数全部集中在 [EmbyBadgeStyle] 一处——Clara 的预览还没定稿，
/// 改字号 / 内边距 / 圆角 / 配色只动那里，别在各页面里散写。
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

class EmbyBadge {
  const EmbyBadge(this.label, this.kind);

  final String label;
  final EmbyBadgeKind kind;

  @override
  String toString() => label;
}

/// 徽标视觉参数（唯一调整点）。
abstract final class EmbyBadgeStyle {
  static const double fontSize = 10.5;
  static const FontWeight fontWeight = FontWeight.w700;
  static const double letterSpacing = 0.2;
  static const EdgeInsets padding =
      EdgeInsets.symmetric(horizontal: 7, vertical: 3);
  static const double radius = 6;
  static const double spacing = 6;
  static const double runSpacing = 6;
  static const double borderWidth = 0.8;

  /// 玻璃材质（总开关开）：半透明底 + 背景模糊 + 高光描边。
  static const double glassBlur = 10;
  static const double glassAlphaDark = 0.34;
  static const double glassAlphaLight = 0.55;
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

/// 一排徽标胶囊。玻璃 / 实色双材质跟总开关走，布局尺寸不变。
///
/// [onDark] = 压在海报 / 渐变上（白字）；否则按页面底色取色。
/// [maxCount] 截断（集卡上只放前几个），null = 全放并自动换行。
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
    final shown =
        maxCount == null ? badges : badges.take(maxCount!).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return LuGlassBuilder(
      builder: (context, glass) => Wrap(
        alignment: alignment,
        spacing: EmbyBadgeStyle.spacing,
        runSpacing: EmbyBadgeStyle.runSpacing,
        children: [
          for (final badge in shown)
            _EmbyBadgeChip(
              badge: badge,
              glass: glass.enabled,
              onDark: onDark,
            ),
        ],
      ),
    );
  }
}

class _EmbyBadgeChip extends StatelessWidget {
  const _EmbyBadgeChip({
    required this.badge,
    required this.glass,
    required this.onDark,
  });

  final EmbyBadge badge;
  final bool glass;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    final Color ink = onDark ? Colors.white : p.inkSecondary;
    final Color fill;
    final Color border;
    if (glass) {
      fill = onDark
          ? Colors.black.withValues(alpha: EmbyBadgeStyle.glassAlphaDark)
          : (p.isDark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: EmbyBadgeStyle.glassAlphaLight));
      border = onDark
          ? Colors.white.withValues(alpha: 0.38)
          : p.hairlineStrong.withValues(alpha: 0.55);
    } else {
      fill = onDark ? Colors.black.withValues(alpha: 0.45) : p.surfaceSunken;
      border = onDark
          ? Colors.white.withValues(alpha: 0.28)
          : p.hairlineStrong.withValues(alpha: 0.6);
    }

    final chip = Container(
      padding: EmbyBadgeStyle.padding,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(EmbyBadgeStyle.radius),
        border: Border.all(color: border, width: EmbyBadgeStyle.borderWidth),
      ),
      child: Text(
        badge.label,
        style: TextStyle(
          color: ink,
          fontSize: EmbyBadgeStyle.fontSize,
          fontWeight: EmbyBadgeStyle.fontWeight,
          letterSpacing: EmbyBadgeStyle.letterSpacing,
          height: 1.15,
        ),
      ),
    );
    if (!glass) return chip;
    return ClipRRect(
      borderRadius: BorderRadius.circular(EmbyBadgeStyle.radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: EmbyBadgeStyle.glassBlur,
          sigmaY: EmbyBadgeStyle.glassBlur,
        ),
        child: chip,
      ),
    );
  }
}
