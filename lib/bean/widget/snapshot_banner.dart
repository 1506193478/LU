import 'package:flutter/material.dart';

import 'package:XL/services/storage/snapshot_cache.dart';

/// 「正在显示缓存」提示条：离线快照兜底时出现，和空态 / 错误态明确区分——
/// 有内容可看，只是可能不是最新的，点重试再拉一次。
class SnapshotBanner extends StatelessWidget {
  const SnapshotBanner({
    super.key,
    required this.savedAt,
    this.refreshing = false,
    this.onRetry,
    this.margin = const EdgeInsets.fromLTRB(16, 10, 16, 4),
  });

  final DateTime savedAt;

  /// 后台正在刷新时显示转圈而不是重试按钮。
  final bool refreshing;
  final VoidCallback? onRetry;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF0C878) : const Color(0xFF854F0B);
    return Semantics(
      liveRegion: true,
      label: refreshing
          ? '正在刷新，当前显示${SnapshotCache.ageLabel(savedAt)}的缓存'
          : '网络不可用，当前显示${SnapshotCache.ageLabel(savedAt)}的缓存',
      child: Container(
        margin: margin,
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF3A2E14) : const Color(0xFFFAEEDA),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              refreshing
                  ? Icons.sync_rounded
                  : Icons.cloud_off_rounded,
              size: 16,
              color: ink,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                refreshing
                    ? '正在刷新 · 先看${SnapshotCache.ageLabel(savedAt)}的缓存'
                    : '刷新失败 · 显示${SnapshotCache.ageLabel(savedAt)}的缓存',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: ink),
              ),
            ),
            if (refreshing)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (onRetry != null)
              TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  foregroundColor: ink,
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('重试'),
              ),
          ],
        ),
      ),
    );
  }
}
