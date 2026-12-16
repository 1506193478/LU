import 'package:flutter/material.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/emby/emby_models.dart';

/// Clara 截图规格的片源卡：角标（最后/推荐）、Dolby Vision/SDR、
/// 4K/1080P 徽章、大小/码率/帧率、服务器名、选中勾。
class LuSourceCards extends StatelessWidget {
  const LuSourceCards({
    super.key,
    required this.sources,
    required this.serverName,
    required this.selectedId,
    required this.onSelect,
  });

  final List<EmbyMediaSource> sources;
  final String serverName;
  final String? selectedId;
  final ValueChanged<EmbyMediaSource> onSelect;

  @override
  Widget build(BuildContext context) {
    if (sources.isEmpty) return const SizedBox.shrink();
    // 默认选中与播放一致：selectedId 不在列表里（旧缓存/单源 id）时
    // 视觉默认第一张，不出现「没一张选中但播放用了某张」。
    final effectiveSelectedId = sources.any((s) => s.id == selectedId)
        ? selectedId
        : sources.first.id;
    // 「推荐」只给画质最高的那张（像素数优先，其次码率），
    // 不是除第一张外全是推荐。
    var recommended = 0;
    int score(EmbyMediaSource s) {
      final v = s.videoStream;
      return (v?.width ?? 0) * (v?.height ?? 0) * 1000 +
          ((s.bitrate ?? 0) ~/ 1000000);
    }

    for (var i = 1; i < sources.length; i++) {
      if (score(sources[i]) > score(sources[recommended])) recommended = i;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '片源 · $serverName',
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 108,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: sources.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final src = sources[i];
              final selected = src.id == effectiveSelectedId;
              final v = src.videoStream;
              final range = (v?.videoRangeType ?? v?.videoRange ?? '')
                  .toLowerCase();
              final isDv = range.contains('dovi') || range.contains('dolby');
              final isHdr = isDv || range.contains('hdr');
              final title = isDv
                  ? 'Dolby Vision'
                  : isHdr
                  ? 'HDR'
                  : 'SDR';
              // 分辨率按宽高一起判：3840×1600 是 4K、1920×800 是 1080P，
              // 只看高度会把宽银幕片源标低一档。
              final height = v?.height ?? 0;
              final width = v?.width ?? 0;
              final res = (width >= 3200 || height >= 1800)
                  ? '4K'
                  : (width >= 1600 || height >= 900)
                  ? '1080P'
                  : (width >= 1100 || height >= 650)
                  ? '720P'
                  : height > 0
                  ? '${height}P'
                  : '';
              final size = src.sizeBytes == null
                  ? ''
                  : '${(src.sizeBytes! / 1073741824).toStringAsFixed(2)} GB';
              final br = src.bitrate == null
                  ? ''
                  : '${(src.bitrate! / 1000000).toStringAsFixed(1)} Mbps';
              final fps = v?.frameRate == null
                  ? ''
                  : '${v!.frameRate!.round()}FPS';
              return SizedBox(
                width: 230,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: LuAdaptiveSurface(
                        radius: 18,
                        padding: const EdgeInsets.fromLTRB(14, 16, 14, 10),
                        child: InkWell(
                          onTap: () => onSelect(src),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    title,
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: isDv
                                          ? const Color(0xFFB79CFF)
                                          : null,
                                    ),
                                  ),
                                  if (res.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: Colors.grey.withValues(
                                            alpha: 0.6,
                                          ),
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        res,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                [
                                  size,
                                  br,
                                  fps,
                                ].where((e) => e.isNotEmpty).join('   '),
                                style: const TextStyle(fontSize: 13),
                              ),
                              const Spacer(),
                              Row(
                                children: [
                                  const Icon(Icons.dns_rounded, size: 15),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      serverName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (selected)
                                    const Icon(
                                      Icons.check_circle_rounded,
                                      size: 20,
                                      color: Color(0xFF7C5CFF),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      top: -8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          sources.length == 1
                              ? '默认'
                              : i == recommended
                              ? '推荐'
                              : i == 0
                              ? '默认'
                              : '片源 ${i + 1}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
