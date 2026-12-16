import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/storage.dart';

/// Emby 自动刮削：进首页时发现缺海报 / Logo / 简介的条目，
/// 在后台让服务端重新识别补齐。
///
/// 安全边界（这个功能会写服务端，必须克制）：
/// - **只有管理员账号才触发**。先查 `Policy.IsAdministrator`，
///   非管理员 / 查不到都静默跳过（设置页会注明），绝不拿 403 去试；
/// - **默认开但节流**：单次会话每台服务器最多刷 [maxPerSession] 条，
///   逐条串行、间隔 [interval]，不并发轰服务端；
/// - **每日去重**：同一条目一天最多刷一次（记录落 Hive），
///   刷失败也记账，避免每次进首页都重试同一条坏数据；
/// - 刷新请求带 `ReplaceAllMetadata/Images=false`（见
///   [EmbyClient.refreshItemMetadata]），只补缺，不覆盖手动修改；
/// - 开关在 Emby 设置里（[EmbyAutoScrapePrefs]），关掉立刻停。
///
/// 缺失判定只看首页数据（继续观看 / 最新入库 / 各库滑轨），这些
/// 请求带了 `EnableImageTypes=Primary,Backdrop,Logo`，所以
/// `logoImageTag == null` 是真的没有 Logo，不会误判。
class EmbyAutoScrapePrefs {
  EmbyAutoScrapePrefs._();

  static bool get enabled => GStorage.getSetting(SettingsKeys.embyAutoScrape);

  static Future<void> setEnabled(bool value) =>
      GStorage.putSetting(SettingsKeys.embyAutoScrape, value);
}

/// 一轮自动刮削的进度，首页拿它画一条不打扰的小提示。
class EmbyScrapeProgress {
  const EmbyScrapeProgress({required this.done, required this.total});

  final int done;
  final int total;
}

class EmbyAutoScrape {
  EmbyAutoScrape._();

  static final EmbyAutoScrape instance = EmbyAutoScrape._();

  /// 单次会话每台服务器的刷新上限。库里缺图很多时分几次进首页
  /// 慢慢补，不一次把服务端刮削队列塞满。
  static const int maxPerSession = 20;

  /// 两条刷新之间的间隔。服务端刮削本身是异步队列，这里再放慢
  /// 一点，纯粹是不给服务端添堵。
  static const Duration interval = Duration(milliseconds: 1500);

  /// 正在跑的进度；null = 没在跑。首页订阅它显示小提示条。
  final ValueNotifier<EmbyScrapeProgress?> progress =
      ValueNotifier<EmbyScrapeProgress?>(null);

  /// 每台服务器的管理员判定缓存：true / false / null（还没查或查不到）。
  /// 设置页用它注明「当前账号非管理员，自动刮削不会触发」。
  final Map<String, bool?> _adminByServer = {};

  /// 本次会话每台服务器已经刷了多少条（上限 [maxPerSession]）。
  final Map<String, int> _sessionCount = {};

  bool _running = false;

  /// 管理员缓存键带 userId：同服务器换账号不能沿用旧判定。
  static String _adminKey(EmbyServer server) => '${server.id}:${server.userId}';

  bool? adminStatusOf(String serverId) {
    for (final entry in _adminByServer.entries) {
      if (entry.key.startsWith('$serverId:')) return entry.value;
    }
    return null;
  }

  /// 这条目缺不缺东西、值不值得刷。
  ///
  /// 只刷电影 / 剧集 / 散装视频：单集缺图通常是剧没刮好，刷剧本身
  /// （Recursive=false 也只刷这一条）比逐集刷划算；季 / 合集不刷。
  static bool needsScrape(EmbyItem item) {
    if (item.id.isEmpty) return false;
    if (!item.isMovie && !item.isSeries && item.type != 'Video') {
      return false;
    }
    final missingPoster = (item.primaryImageTag ?? '').isEmpty;
    final missingLogo = !item.hasLogo;
    final missingOverview = (item.overview ?? '').trim().isEmpty;
    return missingPoster || missingLogo || missingOverview;
  }

  /// 首页数据到手后调用。内部自己判断开关 / 管理员 / 去重 / 上限，
  /// 调用方不用管结果；全程后台跑，不抛异常。
  Future<void> maybeRun({
    required EmbyServer server,
    required EmbyClient client,
    required Iterable<EmbyItem> items,
  }) async {
    if (_running || !EmbyAutoScrapePrefs.enabled) return;
    // 先占位再 await 管理员判定，并发调用不许两轮一起跑。
    _running = true;
    try {
      await _maybeRunInner(server: server, client: client, items: items);
    } finally {
      _running = false;
      progress.value = null;
    }
  }

  Future<void> _maybeRunInner({
    required EmbyServer server,
    required EmbyClient client,
    required Iterable<EmbyItem> items,
  }) async {
    final today = _todayKey();
    final log = _readLog();
    final seen = <String>{};
    final candidates = <EmbyItem>[];
    for (final item in items) {
      if (!seen.add(item.id)) continue;
      if (!needsScrape(item)) continue;
      if (log['${server.id}:${item.id}'] == today) continue;
      candidates.add(item);
    }
    if (candidates.isEmpty) return;

    final already = _sessionCount[server.id] ?? 0;
    final budget = maxPerSession - already;
    if (budget <= 0) return;
    final queue = candidates.take(budget).toList();

    // 管理员判定：查不到（null）也按非管理员处理，宁可不刷。
    var admin = _adminByServer[_adminKey(server)];
    if (admin == null) {
      admin = await client.fetchIsAdministrator(userId: server.userId);
      _adminByServer[_adminKey(server)] = admin;
    }
    if (admin != true) {
      KazumiLogger().d(
        'Emby auto-scrape: skipped, account is not administrator '
        '(status=$admin, candidates=${queue.length})',
      );
      return;
    }

    var done = 0;
    progress.value = EmbyScrapeProgress(done: 0, total: queue.length);
    try {
      for (final item in queue) {
        if (!EmbyAutoScrapePrefs.enabled) break;
        // 先记账再发请求：失败也算今天刷过，不反复重试同一条。
        log['${server.id}:${item.id}'] = today;
        _sessionCount[server.id] = (_sessionCount[server.id] ?? 0) + 1;
        try {
          await client.refreshItemMetadata(itemId: item.id);
        } catch (e) {
          KazumiLogger().w(
            'Emby auto-scrape: refresh failed for ${item.name}',
            error: e,
          );
        }
        done++;
        progress.value = EmbyScrapeProgress(done: done, total: queue.length);
        if (done < queue.length) await Future<void>.delayed(interval);
      }
    } finally {
      await _writeLog(log);
    }
  }

  /// 设置页打开时主动查一次管理员状态，好把说明文字写对。
  /// 查过就用缓存，不重复打服务端。
  Future<bool?> checkAdmin({
    required EmbyServer server,
    required EmbyClient client,
  }) async {
    final cached = _adminByServer[_adminKey(server)];
    if (cached != null) return cached;
    final admin = await client.fetchIsAdministrator(userId: server.userId);
    _adminByServer[_adminKey(server)] = admin;
    return admin;
  }

  static String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  Map<String, String> _readLog() {
    final raw = GStorage.getSetting(SettingsKeys.embyAutoScrapeLog);
    if (raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          entry.key.toString(): entry.value.toString(),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeLog(Map<String, String> log) async {
    // 只留最近 7 天的记录，免得这个 JSON 无限长。
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    final cutoffKey =
        '${cutoff.year}-'
        '${cutoff.month.toString().padLeft(2, '0')}-'
        '${cutoff.day.toString().padLeft(2, '0')}';
    final kept = <String, String>{
      for (final entry in log.entries)
        if (entry.value.compareTo(cutoffKey) >= 0) entry.key: entry.value,
    };
    await GStorage.putSetting(SettingsKeys.embyAutoScrapeLog, jsonEncode(kept));
  }
}
