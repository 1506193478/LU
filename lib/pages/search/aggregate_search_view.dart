import 'package:flutter/material.dart';

import 'package:XL/bean/card/network_img_layer.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/services/search/aggregate_search_service.dart';

/// 聚合搜索结果：按来源分组，组头是来源标签，
/// 单组失败只在该组显示一行错误，其它组不受影响。
class AggregateSearchView extends StatelessWidget {
  const AggregateSearchView({
    super.key,
    required this.groups,
    required this.onTapHit,
  });

  /// 已按展示顺序排好的组（Bangumi → Emby 各服 → 规则源各站）。
  final List<AggregateGroup> groups;
  final ValueChanged<AggregateHit> onTapHit;

  @override
  Widget build(BuildContext context) {
    final visible = [
      for (final group in groups)
        if (group.loading || group.hasHits || group.error != null) group,
    ];
    if (visible.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: Text('没有找到相关结果')),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in visible) ...[
          LuSectionHead(
            group.label,
            count: group.hasHits ? '${group.hits.length}' : null,
            topPadding: 14,
          ),
          if (group.loading)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text('搜索中…'),
                ],
              ),
            )
          else if (group.error != null && !group.hasHits)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
              child: Text(
                group.error!,
                style: TextStyle(
                  fontSize: 13,
                  color: LuColors.ink3(context),
                ),
              ),
            )
          else
            LuGroup(
              children: [
                for (var i = 0; i < group.hits.length; i++)
                  _AggregateHitRow(
                    hit: group.hits[i],
                    showDivider: i > 0,
                    onTap: () => onTapHit(group.hits[i]),
                  ),
              ],
            ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }
}

class _AggregateHitRow extends StatelessWidget {
  const _AggregateHitRow({
    required this.hit,
    required this.onTap,
    this.showDivider = true,
  });

  final AggregateHit hit;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: SizedBox(
                width: 34,
                height: 46,
                child: hit.imageUrl.isEmpty
                    ? Container(
                        color: LuColors.searchFill(context),
                        child: Icon(
                          hit.pluginName != null
                              ? Icons.extension_rounded
                              : Icons.movie_outlined,
                          size: 16,
                          color: LuColors.ink3(context),
                        ),
                      )
                    : hit.embyItem != null
                        ? EmbyImage(
                            url: hit.imageUrl,
                            headers: hit.imageHeaders,
                          )
                        : NetworkImgLayer(
                            src: hit.imageUrl,
                            width: 34,
                            height: 46,
                          ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hit.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LuText.rowTitle(context),
                  ),
                  if (hit.subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        hit.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            LuText.rowSub(context).copyWith(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: 17, color: LuColors.chev(context)),
          ],
        ),
      ),
    );
    if (!showDivider) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 0.8,
          margin: const EdgeInsets.only(left: 60),
          color: LuColors.hair(context),
        ),
        row,
      ],
    );
  }
}
