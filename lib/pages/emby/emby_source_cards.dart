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
              final selected =
                  src.id == selectedId || (selectedId == null && i == 0);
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
              final height = v?.height ?? 0;
              final res = height >= 2000
                  ? '4K'
                  : height >= 1000
                  ? '1080P'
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
                          i == 0 ? '最后' : '推荐',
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
