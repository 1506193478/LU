import 'package:flutter/material.dart';

import 'package:XL/bean/dialog/dialog_helper.dart';
import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:XL/services/notifications/anime_reminder_service.dart';
import 'package:XL/services/storage/storage.dart';

/// 番剧设置 · 追番更新提醒。
///
/// 这是番剧侧的设置，不要和 Emby 设置混放（设置分离时整组搬走）。
/// 提醒是纯本地通知：按 Bangumi 本周放送日历 + 追番（在看/想看）
/// 在放送日的设定时刻每周提醒一次，没有推送服务器。
class AnimeReminderSettingsPage extends StatefulWidget {
  const AnimeReminderSettingsPage({super.key});

  @override
  State<AnimeReminderSettingsPage> createState() =>
      _AnimeReminderSettingsPageState();
}

class _AnimeReminderSettingsPageState extends State<AnimeReminderSettingsPage> {
  bool _enabled = GStorage.getSetting(SettingsKeys.animeUpdateReminderEnabled);
  int _hour = GStorage.getSetting(SettingsKeys.animeUpdateReminderHour);
  int _minute = GStorage.getSetting(SettingsKeys.animeUpdateReminderMinute);
  bool _busy = false;

  String get _timeLabel =>
      '${_hour.toString().padLeft(2, '0')}:${_minute.toString().padLeft(2, '0')}';

  Future<void> _toggle(bool? value) async {
    final target = value ?? !_enabled;
    if (_busy || target == _enabled) return;
    setState(() => _busy = true);
    try {
      final ok = await AnimeReminderService.instance.setEnabled(target);
      if (!mounted) return;
      if (ok) {
        setState(() => _enabled = target);
        KazumiDialog.showToast(
          context: context,
          message: target ? '追番更新提醒已开启' : '追番更新提醒已关闭',
        );
      } else {
        KazumiDialog.showToast(
          context: context,
          message: AnimeReminderService.isSupportedPlatform
              ? '通知权限未授予，请在系统设置里允许 LU 发送通知'
              : '当前平台不支持本地通知提醒',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour, minute: _minute),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _hour = picked.hour;
      _minute = picked.minute;
    });
    await AnimeReminderService.instance
        .setReminderTime(picked.hour, picked.minute);
    if (mounted) {
      KazumiDialog.showToast(context: context, message: '提醒时间已更新');
    }
  }

  Future<void> _refreshNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final count = await AnimeReminderService.instance.refreshSchedule();
      if (!mounted) return;
      KazumiDialog.showToast(
        context: context,
        message: count < 0
            ? '放送日历拉取失败，已保留原排期'
            : count == 0
                ? '本周没有在追的番放送'
                : '已排期 $count 部番的更新提醒',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: const Text('追番更新提醒'),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: const Text('番剧 · 本地通知'),
            bottomInfo: const Text(
              '按 Bangumi 本周放送日历，只提醒「在看 / 想看」的番，'
              '在放送日的设定时刻每周提醒一次。纯本地通知，不经过任何服务器；'
              '日历没有具体放送时刻，所以统一用下面设定的时间。'
              '最多排 60 部（iOS 系统上限 64 条）。',
            ),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.notifications_active_rounded,
                title: const Text('更新提醒'),
                description: const Text('开启时申请系统通知权限'),
                initialValue: _enabled,
                enabled: !_busy,
                onToggle: _toggle,
              ),
              SettingsTile(
                leading: Icons.schedule_rounded,
                title: const Text('提醒时间'),
                description: Text('放送日 $_timeLabel 提醒'),
                trailing: const Icon(Icons.chevron_right_rounded),
                enabled: _enabled && !_busy,
                onPressed: (_) => _pickTime(),
              ),
              SettingsTile(
                leading: Icons.refresh_rounded,
                title: const Text('立即刷新排期'),
                description: const Text('重新拉放送日历并重排提醒'),
                trailing: const Icon(Icons.chevron_right_rounded),
                enabled: _enabled && !_busy,
                onPressed: (_) => _refreshNow(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
