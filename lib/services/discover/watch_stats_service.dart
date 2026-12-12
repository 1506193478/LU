import 'package:XL/modules/history/history_module.dart';
import 'package:XL/services/emby/emby_watch_log.dart';
import 'package:XL/services/storage/storage.dart';

enum WatchStatsRange {
  today('今日', 1),
  week('最近 7 天', 7),
  thisWeek('本週', 0);

  const WatchStatsRange(this.label, this.days);

  final String label;

  /// 0 = 本週（周一起算），其余为含今天的滚动天数。
  final int days;

  DateTime get start {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (days == 0) {
      return today.subtract(Duration(days: now.weekday - 1));
    }
    return today.subtract(Duration(days: days - 1));
  }

  int get dayCount {
    if (days != 0) return days;
    return DateTime.now().weekday;
  }
}

class WatchDayBucket {
  const WatchDayBucket({
    required this.day,
    required this.estimatedMinutes,
    required this.episodes,
    required this.movies,
  });

  final DateTime day;

  /// 估算观看分钟（见 [WatchStatsService] 口径说明）。
  final int estimatedMinutes;
  final int episodes;
  final int movies;
}

class WatchStatsSummary {
  const WatchStatsSummary({
    required this.range,
    required this.buckets,
    required this.estimatedMinutes,
    required this.episodes,
    required this.movies,
    required this.titles,
  });

  final WatchStatsRange range;
  final List<WatchDayBucket> buckets;
  final int estimatedMinutes;
  final int episodes;
  final int movies;

  /// 涉及的作品数（番剧 + Emby 条目去重）。
  final int titles;

  double get estimatedHours => estimatedMinutes / 60;
}

/// 观看统计聚合。
///
/// 口径（页面上明示，不编数据）：本地历史**没有**真实观看时长，
/// 只有每集的播放位置（番剧 `Progress.progress`、Emby
/// `EmbyWatchRecord.positionMs`）。所以「时长」是估算值：
/// 把区间内有更新的集/条目的播放位置相加，近似当作看过的时长。
/// 拖动进度条、重复观看都会让它偏离真实值，页面标注「估算」。
///
/// 日期归属：番剧按 `Progress.updatedAtMs`（老数据为 0 时退回
/// `History.lastWatchTime`），Emby 按 `playedAt`。
/// 电影/集的区分：Emby 记录副标题含 `S01E03` 形态算集，
/// 其余算电影/视频；番剧一律算集。
class WatchStatsService {
  WatchStatsService._();

  static final RegExp _episodeCode = RegExp(r'S\d{1,2}E\d{1,3}',
      caseSensitive: false);

  static WatchStatsSummary summarize(WatchStatsRange range) {
    final start = range.start;
    final dayCount = range.dayCount;
    final minutes = List<int>.filled(dayCount, 0);
    final episodes = List<int>.filled(dayCount, 0);
    final movies = List<int>.filled(dayCount, 0);
    final titles = <String>{};

    int? bucketOf(DateTime time) {
      final day = DateTime(time.year, time.month, time.day);
      final index = day.difference(start).inDays;
      if (index < 0 || index >= dayCount) return null;
      return index;
    }

    // 番剧历史：每集一条 Progress。
    for (final History history in GStorage.histories.values) {
      for (final progress in history.progresses.values) {
        final at = DateTime.fromMillisecondsSinceEpoch(
          progress.effectiveUpdatedAtMs(history.lastWatchTime),
        );
        final index = bucketOf(at);
        if (index == null) continue;
        episodes[index]++;
        minutes[index] += progress.progress.inMinutes;
        titles.add('anime:${history.bangumiItem.id}');
      }
    }

    // Emby / 本地播放记录：每条目一条（去重后最新位置）。
    for (final record in EmbyWatchLog.instance.records) {
      if (record.playedAt <= 0) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(record.playedAt);
      final index = bucketOf(at);
      if (index == null) continue;
      final isEpisode = _episodeCode.hasMatch(record.subtitle) ||
          _episodeCode.hasMatch(record.title);
      if (isEpisode) {
        episodes[index]++;
      } else {
        movies[index]++;
      }
      minutes[index] += Duration(milliseconds: record.positionMs).inMinutes;
      titles.add('emby:${record.key}');
    }

    return WatchStatsSummary(
      range: range,
      buckets: [
        for (var i = 0; i < dayCount; i++)
          WatchDayBucket(
            day: start.add(Duration(days: i)),
            estimatedMinutes: minutes[i],
            episodes: episodes[i],
            movies: movies[i],
          ),
      ],
      estimatedMinutes: minutes.fold(0, (a, b) => a + b),
      episodes: episodes.fold(0, (a, b) => a + b),
      movies: movies.fold(0, (a, b) => a + b),
      titles: titles.length,
    );
  }
}
