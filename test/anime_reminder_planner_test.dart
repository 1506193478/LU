import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/services/notifications/anime_reminder_planner.dart';

BangumiItem _item(int id, String name) => BangumiItem(
      id: id,
      type: 2,
      name: name,
      nameCn: name,
      summary: '',
      airDate: '',
      airWeekday: 1,
      rank: 0,
      images: const {},
      tags: const [],
      alias: const [],
      ratingScore: 0,
      votes: 0,
      votesCount: const [],
      info: '',
    );

void main() {
  group('nextWeeklyFire', () {
    // 2026-12-12 是周六。
    final saturday = DateTime(2026, 12, 12, 10, 0);

    test('later weekday this week', () {
      final fire =
          nextWeeklyFire(now: saturday, weekday: 7, hour: 20, minute: 0);
      expect(fire, DateTime(2026, 12, 13, 20, 0));
    });

    test('same weekday but time already passed goes next week', () {
      final fire =
          nextWeeklyFire(now: saturday, weekday: 6, hour: 9, minute: 0);
      expect(fire, DateTime(2026, 12, 19, 9, 0));
    });

    test('same weekday later today stays today', () {
      final fire =
          nextWeeklyFire(now: saturday, weekday: 6, hour: 20, minute: 30);
      expect(fire, DateTime(2026, 12, 12, 20, 30));
    });
  });

  group('planAnimeReminders', () {
    final now = DateTime(2026, 12, 12, 10, 0); // 周六

    test('only followed, deduped, sorted by next fire', () {
      final calendar = [
        [_item(1, '周一的番')], // 周一
        <BangumiItem>[],
        <BangumiItem>[],
        <BangumiItem>[],
        <BangumiItem>[],
        [_item(2, '周六的番'), _item(3, '没追的番')],
        [_item(2, '周六的番')], // 同一番在两天出现，只排一次
      ];
      final plans = planAnimeReminders(
        calendar: calendar,
        followedIds: {1, 2},
        now: now,
        hour: 20,
        minute: 0,
      );
      expect(plans.map((p) => p.bangumiId), [2, 1]);
      expect(plans.first.nextFire, DateTime(2026, 12, 12, 20, 0));
      expect(plans.last.nextFire, DateTime(2026, 12, 14, 20, 0));
      expect(plans.first.payload, 'bangumi:2');
    });

    test('cap limits scheduled count (iOS 64 limit)', () {
      final calendar = [
        [for (var i = 0; i < 100; i++) _item(i + 1, '番$i')],
        <BangumiItem>[],
        <BangumiItem>[],
        <BangumiItem>[],
        <BangumiItem>[],
        <BangumiItem>[],
        <BangumiItem>[],
      ];
      final plans = planAnimeReminders(
        calendar: calendar,
        followedIds: {for (var i = 0; i < 100; i++) i + 1},
        now: now,
        hour: 20,
        minute: 0,
      );
      expect(plans.length, animeReminderMaxScheduled);
      expect(
        plans.map((p) => p.notificationId).toSet().length,
        plans.length,
      );
    });
  });
}
