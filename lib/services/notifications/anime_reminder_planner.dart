import 'package:XL/modules/bangumi/bangumi_item.dart';

/// 一条待排期的追番更新提醒（每周同一星期几、同一时刻重复）。
class AnimeReminderPlan {
  const AnimeReminderPlan({
    required this.bangumiId,
    required this.title,
    required this.weekday,
    required this.nextFire,
  });

  final int bangumiId;
  final String title;

  /// 1=周一 … 7=周日，与 [DateTime.weekday] 一致。
  final int weekday;

  /// 下一次触发的本地时刻（已保证在未来）。
  final DateTime nextFire;

  /// 系统通知 id。带命名空间偏移，避免与其它功能将来用的 id 撞车；
  /// 同一番剧永远同一个 id，重复排期天然去重（系统侧覆盖）。
  int get notificationId => animeReminderNotificationId(bangumiId);

  String get payload => 'bangumi:$bangumiId';
}

int animeReminderNotificationId(int bangumiId) =>
    1200000000 + (bangumiId.abs() % 90000000);

/// iOS 只保留最近排期的 64 条待发通知，排多了会被系统悄悄丢掉，
/// 所以上限压在 60，给其它通知留一点余量。
const int animeReminderMaxScheduled = 60;

/// 由「本周放送日历 + 追番集合」算出提醒排期。纯函数，方便单测。
///
/// [calendar] 是 Bangumi 日历的 7 个桶，下标 0=周一 … 6=周日
/// （与 `BangumiApi.getCalendar` 的返回顺序一致）。
/// [followedIds] 是要提醒的番剧 id（在看 + 想看）。
/// 每部番每周在放送日 [hour]:[minute]（本地时间）提醒一次；
/// 日历里没有具体放送时刻，只有星期，所以时刻由用户统一设定。
List<AnimeReminderPlan> planAnimeReminders({
  required List<List<BangumiItem>> calendar,
  required Set<int> followedIds,
  required DateTime now,
  required int hour,
  required int minute,
  int cap = animeReminderMaxScheduled,
}) {
  final safeHour = hour.clamp(0, 23);
  final safeMinute = minute.clamp(0, 59);
  final seenBangumi = <int>{};
  final seenNotificationIds = <int>{};
  final plans = <AnimeReminderPlan>[];
  for (var dayIndex = 0; dayIndex < calendar.length && dayIndex < 7; dayIndex++) {
    final weekday = dayIndex + 1;
    for (final item in calendar[dayIndex]) {
      if (!followedIds.contains(item.id)) continue;
      if (!seenBangumi.add(item.id)) continue;
      final plan = AnimeReminderPlan(
        bangumiId: item.id,
        title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
        weekday: weekday,
        nextFire: nextWeeklyFire(
          now: now,
          weekday: weekday,
          hour: safeHour,
          minute: safeMinute,
        ),
      );
      if (!seenNotificationIds.add(plan.notificationId)) continue;
      plans.add(plan);
    }
  }
  plans.sort((a, b) {
    final byTime = a.nextFire.compareTo(b.nextFire);
    return byTime != 0 ? byTime : a.bangumiId.compareTo(b.bangumiId);
  });
  return plans.take(cap).toList();
}

/// 下一个「星期 [weekday] 的 [hour]:[minute]」，严格晚于 [now] 至少 1 分钟
/// （太近的排期在 iOS 上可能被系统直接吞掉或立刻弹出）。
DateTime nextWeeklyFire({
  required DateTime now,
  required int weekday,
  required int hour,
  required int minute,
}) {
  var candidate = DateTime(now.year, now.month, now.day, hour, minute);
  var addDays = (weekday - now.weekday) % 7;
  candidate = candidate.add(Duration(days: addDays));
  if (!candidate.isAfter(now.add(const Duration(minutes: 1)))) {
    candidate = candidate.add(const Duration(days: 7));
  }
  return candidate;
}
