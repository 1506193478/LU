import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/services/discover/watch_stats_service.dart';

/// 观看统计：今日 / 最近 7 天 / 本週。
///
/// 时长是估算值（本地历史只有播放位置、没有真实观看时长），
/// 页面底部写明口径，不把估算包装成精确数据。
class WatchStatsPage extends StatefulWidget {
  const WatchStatsPage({super.key});

  @override
  State<WatchStatsPage> createState() => _WatchStatsPageState();
}

class _WatchStatsPageState extends State<WatchStatsPage> {
  WatchStatsRange _range = WatchStatsRange.week;

  @override
  Widget build(BuildContext context) {
    final summary = WatchStatsService.summarize(_range);
    return Scaffold(
      backgroundColor: PvColors.page(context),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 36),
          children: [
            const PvPageHead(title: '观看统计', topPadding: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: LuAdaptiveSegmented(
                labels: [for (final r in WatchStatsRange.values) r.label],
                selectedIndex: _range.index,
                onSelect: (index) =>
                    setState(() => _range = WatchStatsRange.values[index]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: Row(
                children: [
                  _statCard(
                    value: summary.estimatedHours >= 1
                        ? '${summary.estimatedHours.toStringAsFixed(1)} 小时'
                        : '${summary.estimatedMinutes} 分钟',
                    label: '估算观看时长',
                    icon: Icons.schedule_rounded,
                  ),
                  const SizedBox(width: 12),
                  _statCard(
                    value: '${summary.episodes} 集',
                    label: '剧集 / 番剧',
                    icon: Icons.tv_rounded,
                  ),
                  const SizedBox(width: 12),
                  _statCard(
                    value: '${summary.movies} 部',
                    label: '电影 / 视频',
                    icon: Icons.movie_rounded,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: LuGlassCard(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('每日估算时长', style: PvText.section(context)),
                        const Spacer(),
                        Text(
                          '共 ${summary.titles} 部作品',
                          style: PvText.count(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 190,
                      child: summary.estimatedMinutes == 0
                          ? Center(
                              child: Text(
                                '这个区间还没有观看记录',
                                style: PvText.rowSub(context),
                              ),
                            )
                          : _chart(summary),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Text(
                '口径：本地历史没有记录真实观看时长，这里把区间内'
                '每集/每部的播放位置相加作为估算。拖动进度、重复观看'
                '都会让它和真实时长有偏差；集数与部数按有进度更新的'
                '条目计数。数据只存在本机。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: PvColors.ink3(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard({
    required String value,
    required String label,
    required IconData icon,
  }) {
    return Expanded(
      child: LuGlassCard(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        radius: 18,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 19, color: const Color(0xFF3A5680)),
            const SizedBox(height: 10),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: PvColors.ink(context),
              ),
            ),
            const SizedBox(height: 3),
            Text(label, style: PvText.count(context)),
          ],
        ),
      ),
    );
  }

  Widget _chart(WatchStatsSummary summary) {
    final maxMinutes = summary.buckets
        .map((b) => b.estimatedMinutes)
        .fold(0, (a, b) => a > b ? a : b);
    const weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];
    return BarChart(
      BarChartData(
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (value) => FlLine(
            color: PvColors.hair(context),
            strokeWidth: 1,
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              final bucket = summary.buckets[group.x];
              return BarTooltipItem(
                '${bucket.day.month}/${bucket.day.day} · '
                '${bucket.estimatedMinutes} 分钟\n'
                '${bucket.episodes} 集 · ${bucket.movies} 部',
                const TextStyle(color: Colors.white, fontSize: 12),
              );
            },
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 36,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                child: Text(
                  value >= 60
                      ? '${(value / 60).toStringAsFixed(value % 60 == 0 ? 0 : 1)}h'
                      : '${value.toInt()}m',
                  style: PvText.count(context),
                ),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (index < 0 || index >= summary.buckets.length) {
                  return const SizedBox.shrink();
                }
                final bucket = summary.buckets[index];
                final isToday = bucket.day.day == DateTime.now().day &&
                    bucket.day.month == DateTime.now().month;
                return SideTitleWidget(
                  meta: meta,
                  space: 8,
                  child: Text(
                    _range == WatchStatsRange.today
                        ? '今天'
                        : '周${weekdayNames[bucket.day.weekday - 1]}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight:
                          isToday ? FontWeight.w800 : FontWeight.w500,
                      color: isToday
                          ? const Color(0xFF0A84FF)
                          : PvColors.ink3(context),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        maxY: maxMinutes <= 0 ? 60 : maxMinutes * 1.2,
        barGroups: [
          for (var i = 0; i < summary.buckets.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: summary.buckets[i].estimatedMinutes.toDouble(),
                  width: summary.buckets.length <= 1 ? 44 : 22,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(7),
                  ),
                  gradient: const LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xFF3A5680), Color(0xFF7A9CC6)],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
