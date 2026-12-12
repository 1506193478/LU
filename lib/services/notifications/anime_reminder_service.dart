import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/collect/collect_type.dart';
import 'package:XL/navigation.dart';
import 'package:XL/request/apis/bangumi_api.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/notifications/anime_reminder_planner.dart';
import 'package:XL/services/storage/storage.dart';

/// 追番更新提醒：纯本地通知，没有推送服务器。
///
/// 数据来源是 Bangumi 本周放送日历 + 本地追番（在看/想看）集合；
/// 每部番每周在放送日的用户设定时刻提醒一次（系统侧 weekly 重复）。
/// 排期在以下时机刷新：开启开关、改提醒时刻、应用启动（已开启时）、
/// 追番集合变化（防抖合并）。刷新时先取消上次排的全部 id 再重排，
/// 加上通知 id 由 bangumiId 稳定派生，重复排期不会叠出多条。
///
/// 权限只在用户主动打开开关时申请；启动刷新不弹窗。
class AnimeReminderService {
  AnimeReminderService._();

  static final AnimeReminderService instance = AnimeReminderService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  Timer? _refreshDebounce;

  static bool get isSupportedPlatform =>
      !kIsWeb &&
      (Platform.isIOS ||
          Platform.isAndroid ||
          Platform.isMacOS ||
          Platform.isLinux);

  bool get enabled =>
      GStorage.getSetting(SettingsKeys.animeUpdateReminderEnabled);

  /// 启动时调用：已开启才初始化插件并刷新排期（不申请权限）。
  Future<void> initIfEnabled() async {
    if (!isSupportedPlatform || !enabled) return;
    try {
      await _ensureInitialized();
      await _handleLaunchPayload();
      unawaited(refreshSchedule());
    } catch (e) {
      KazumiLogger().w('AnimeReminder: init failed', error: e);
    }
  }

  /// 开关切换。打开时申请系统权限，被拒返回 false 且不落设置。
  Future<bool> setEnabled(bool value) async {
    if (!isSupportedPlatform) return false;
    if (!value) {
      await GStorage.putSetting(
          SettingsKeys.animeUpdateReminderEnabled, false);
      await _cancelScheduled();
      return true;
    }
    await _ensureInitialized();
    final granted = await _requestPermission();
    if (!granted) return false;
    await GStorage.putSetting(SettingsKeys.animeUpdateReminderEnabled, true);
    await refreshSchedule();
    return true;
  }

  Future<void> setReminderTime(int hour, int minute) async {
    await GStorage.putSetting(SettingsKeys.animeUpdateReminderHour, hour);
    await GStorage.putSetting(SettingsKeys.animeUpdateReminderMinute, minute);
    if (enabled) await refreshSchedule();
  }

  /// 追番集合变化后调用（防抖 3 秒，避免批量同步时连刷日历接口）。
  void scheduleRefreshDebounced() {
    if (!isSupportedPlatform || !enabled) return;
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(seconds: 3), () {
      unawaited(refreshSchedule());
    });
  }

  /// 重新计算并排期，返回实际排上的条数。失败返回 -1（保留旧排期）。
  Future<int> refreshSchedule() async {
    if (!isSupportedPlatform || !enabled) return 0;
    try {
      await _ensureInitialized();
      final calendar = await BangumiApi.getCalendar();
      if (calendar.every((day) => day.isEmpty)) {
        // 日历拉不到（断网/加速失效）时保留旧排期，别把提醒清光。
        KazumiLogger().w('AnimeReminder: calendar empty, keep old schedule');
        return -1;
      }
      final followedIds = <int>{
        for (final collect in GStorage.collectibles.values)
          if (collect.type == CollectType.watching.value ||
              collect.type == CollectType.planToWatch.value)
            collect.bangumiItem.id,
      };
      final plans = planAnimeReminders(
        calendar: calendar,
        followedIds: followedIds,
        now: DateTime.now(),
        hour: GStorage.getSetting(SettingsKeys.animeUpdateReminderHour),
        minute: GStorage.getSetting(SettingsKeys.animeUpdateReminderMinute),
      );
      await _cancelScheduled();
      for (final plan in plans) {
        await _plugin.zonedSchedule(
          id: plan.notificationId,
          title: '追番更新 · ${plan.title}',
          body: '今天有新一集放送，点开看看',
          // TZDateTime.from 保留绝对时刻；tz.local 未设置时为 UTC，
          // 每周重复按 UTC 墙钟走，中国时区无夏令时不受影响；
          // 跨时区旅行后下次启动刷新会按新本地时间重排。
          scheduledDate: tz.TZDateTime.from(plan.nextFire, tz.local),
          notificationDetails: _details,
          // 非精确闹钟：不需要 SCHEDULE_EXACT_ALARM 权限，
          // 系统可能延迟几分钟，对追番提醒足够。
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
          payload: plan.payload,
        );
      }
      await GStorage.putSetting(
        SettingsKeys.animeUpdateReminderScheduledIds,
        jsonEncode([for (final plan in plans) plan.notificationId]),
      );
      KazumiLogger()
          .i('AnimeReminder: scheduled ${plans.length} reminder(s)');
      return plans.length;
    } catch (e) {
      KazumiLogger().w('AnimeReminder: refresh failed', error: e);
      return -1;
    }
  }

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'anime_updates',
      '追番更新',
      channelDescription: '追的番剧有新一集放送时提醒',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(threadIdentifier: 'anime_updates'),
    macOS: DarwinNotificationDetails(threadIdentifier: 'anime_updates'),
    linux: LinuxNotificationDetails(),
  );

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    tz_data.initializeTimeZones();
    const darwin = DarwinInitializationSettings(
      // 权限延后到用户打开开关时再申请，初始化不弹窗。
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: darwin,
        macOS: darwin,
        linux: LinuxInitializationSettings(defaultActionName: '打开 LU'),
      ),
      onDidReceiveNotificationResponse: (response) {
        unawaited(_openPayload(response.payload));
      },
    );
    _initialized = true;
  }

  Future<bool> _requestPermission() async {
    try {
      if (Platform.isIOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                    IOSFlutterLocalNotificationsPlugin>()
                ?.requestPermissions(alert: true, badge: false, sound: true) ??
            false;
      }
      if (Platform.isMacOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                    MacOSFlutterLocalNotificationsPlugin>()
                ?.requestPermissions(alert: true, badge: false, sound: true) ??
            false;
      }
      if (Platform.isAndroid) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                    AndroidFlutterLocalNotificationsPlugin>()
                ?.requestNotificationsPermission() ??
            false;
      }
      return true; // Linux 无运行时权限弹窗
    } catch (e) {
      KazumiLogger().w('AnimeReminder: permission request failed', error: e);
      return false;
    }
  }

  Future<void> _cancelScheduled() async {
    try {
      await _ensureInitialized();
      final raw =
          GStorage.getSetting(SettingsKeys.animeUpdateReminderScheduledIds);
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final id in decoded) {
          if (id is num) await _plugin.cancel(id: id.toInt());
        }
      }
      await GStorage.putSetting(
          SettingsKeys.animeUpdateReminderScheduledIds, '[]');
    } catch (e) {
      KazumiLogger().w('AnimeReminder: cancel failed', error: e);
    }
  }

  Future<void> _handleLaunchPayload() async {
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp ?? false) {
        await _openPayload(details?.notificationResponse?.payload);
      }
    } catch (e) {
      KazumiLogger().w('AnimeReminder: launch details failed', error: e);
    }
  }

  /// 点通知进番剧详情。冷启动时导航可能还没就绪，稍等重试几次。
  Future<void> _openPayload(String? payload) async {
    final id = int.tryParse(payload?.split(':').last ?? '');
    if (id == null) return;
    BangumiItem? item = GStorage.collectibles.get(id)?.bangumiItem;
    item ??= await BangumiApi.getBangumiInfoByID(id);
    if (item == null) return;
    for (var attempt = 0; attempt < 10; attempt++) {
      final context = rootNavigatorKey.currentContext;
      if (context != null && context.mounted) {
        unawaited(context.pushNamed('/info/', arguments: item));
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }
}
