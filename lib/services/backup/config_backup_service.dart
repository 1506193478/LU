import 'dart:convert';
import 'dart:typed_data';

import 'package:XL/modules/collect/collect_module.dart';
import 'package:XL/modules/history/history_module.dart';
import 'package:XL/modules/search/search_history_module.dart';
import 'package:XL/plugins/plugins.dart';
import 'package:XL/plugins/plugins_controller.dart';
import 'package:XL/request/config/api_endpoints.dart';
import 'package:XL/services/backup/backup_crypto.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/lu_cloud_drive.dart';
import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/secret_store.dart';
import 'package:XL/services/storage/snapshot_cache.dart';
import 'package:XL/services/storage/storage.dart';

enum BackupImportMode {
  /// 与现有数据合并：同 id 取较新/导入方，其余保留。
  merge,

  /// 以备份为准：设置/收藏/历史/服务器/规则整表替换（缓存与下载不动）。
  replace,
}

class BackupException implements Exception {
  const BackupException(this.message, {this.needsPassword = false});
  final String message;
  final bool needsPassword;
  @override
  String toString() => message;
}

/// 解析后的备份包（导入前预览 + 导入共用）。
class BackupPackage {
  BackupPackage(this.data);

  final Map<String, dynamic> data;

  int get version => (data['version'] as num?)?.toInt() ?? 0;
  bool get includeSecrets => data['includeSecrets'] == true;
  String get exportedAt => data['exportedAt']?.toString() ?? '';
  String get appVersion => data['appVersion']?.toString() ?? '';

  Map<String, dynamic> get settings =>
      data['settings'] is Map
          ? Map<String, dynamic>.from(data['settings'] as Map)
          : const {};
  List<dynamic> get collect =>
      data['collect'] is List ? data['collect'] as List : const [];
  List<dynamic> get history =>
      data['history'] is List ? data['history'] as List : const [];
  List<dynamic> get searchHistory =>
      data['searchHistory'] is List ? data['searchHistory'] as List : const [];
  List<dynamic> get plugins =>
      data['plugins'] is List ? data['plugins'] as List : const [];
  List<dynamic> get danmakuShield =>
      data['danmakuShield'] is List ? data['danmakuShield'] as List : const [];

  String get summary =>
      '设置 ${settings.length} 项 · 追番 ${collect.length} 部 · '
      '历史 ${history.length} 条 · 规则源 ${plugins.length} 个'
      '${includeSecrets ? ' · 含凭据' : ' · 不含凭据'}';
}

/// 全量配置备份/迁移。
///
/// 包内容：全部设置（含 Emby/资源库服务器、云盘账号元数据）、追番收藏、
/// 播放历史、搜索历史、弹幕屏蔽词、规则源。默认**不含任何凭据**
/// （Emby token、资源库密码、云盘 token、WebDAV 密码、Bangumi token、
/// 代理地址里的账号密码都会剔除）；勾选含凭据时可再用口令加密整包。
/// 设备绑定项（下载目录、头像路径、同步设备 id、通知排期）不进包，
/// 换机后由新设备重新生成。
class ConfigBackupService {
  ConfigBackupService._();

  static const int currentVersion = 1;

  /// 不进备份的设置键：缓存、设备路径、同步身份、内部排期状态。
  static bool _excludedKey(String name) =>
      name.startsWith('snapshot.') ||
      const {
        'downloadDirectory',
        'downloadDirectoryBookmark',
        'userAvatarPath',
        'embyDeviceId',
        'historySyncDeviceId',
        'historySyncSequence',
        'historySyncSnapshotInitialized',
        'danmakuShieldSyncDeviceId',
        'danmakuShieldSyncState',
        'danmakuShieldSyncCorruptState',
        'animeUpdateReminderScheduledIds',
      }.contains(name);

  /// JSON 数组型设置里内嵌的凭据字段（键名 → 字段名）。
  static const Map<String, List<String>> _embeddedSecrets = {
    'embyServers': ['accessToken'],
    'luVaultServers': ['password'],
    'luCloudAccounts': ['token', 'refreshToken'],
  };

  // -------------------------------------------------------------- 导出

  static Future<Uint8List> export({
    required PluginsController pluginsController,
    bool includeSecrets = false,
    String password = '',
  }) async {
    await EmbyService.instance.load();
    final settings = <String, dynamic>{};
    for (final entry in GStorage.rawSettingsSnapshot().entries) {
      final name = entry.key;
      if (_excludedKey(name)) continue;
      if (SecretStore.isSecretSetting(name)) {
        if (includeSecrets) {
          final value = SecretStore.cached(name) ?? entry.value;
          if (value is String && value.isNotEmpty) settings[name] = value;
        }
        continue;
      }
      final sanitized = _sanitizeSettingValue(name, entry.value,
          includeSecrets: includeSecrets);
      if (sanitized != null) settings[name] = sanitized;
    }
    if (includeSecrets) {
      // 服务器/账号的完整凭据在安全存储里，盒中 JSON 已脱敏，
      // 这里用内存里补全后的对象覆盖，确保证据真的进包。
      settings['embyServers'] = jsonEncode(
          [for (final s in EmbyService.instance.servers) s.toJson()]);
      settings['luVaultServers'] = jsonEncode(
          [for (final s in LuMediaVault.instance.servers) s.toJson()]);
      settings['luCloudAccounts'] = jsonEncode(
          [for (final a in LuCloudStore.instance.accounts) a.toJson()]);
      for (final name in SecretStore.secretSettingNames) {
        final value = SecretStore.cached(name);
        if (value != null && value.isNotEmpty) settings[name] = value;
      }
    }

    final data = <String, dynamic>{
      'format': 'lu-backup',
      'version': currentVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'appVersion': ApiEndpoints.version,
      'includeSecrets': includeSecrets,
      'settings': settings,
      'collect': [
        for (final collect in GStorage.collectibles.values)
          {
            'bangumi': bangumiItemToSnapshot(collect.bangumiItem),
            'time': collect.time.millisecondsSinceEpoch,
            'type': collect.type,
          },
      ],
      'history': [
        for (final history in GStorage.histories.values)
          {
            'bangumi': bangumiItemToSnapshot(history.bangumiItem),
            'lastWatchEpisode': history.lastWatchEpisode,
            'adapterName': history.adapterName,
            'lastWatchTime': history.lastWatchTime.millisecondsSinceEpoch,
            'lastSrc': history.lastSrc,
            'lastWatchEpisodeName': history.lastWatchEpisodeName,
            'entryKind': history.entryKind,
            'episodePageUrl': history.episodePageUrl,
            'progresses': {
              for (final e in history.progresses.entries)
                '${e.key}': {
                  'episode': e.value.episode,
                  'road': e.value.road,
                  'progressMs': e.value.progress.inMilliseconds,
                  'updatedAtMs': e.value.updatedAtMs,
                },
            },
          },
      ],
      'searchHistory': [
        for (final item in GStorage.searchHistory.values)
          {'keyword': item.keyword, 'timestamp': item.timestamp},
      ],
      'danmakuShield': GStorage.shieldList.values.toList(),
      'plugins': [
        for (final plugin in pluginsController.pluginList) plugin.toJson(),
      ],
    };

    final plain = jsonEncode(data);
    if (includeSecrets && password.isNotEmpty) {
      return Uint8List.fromList(
          utf8.encode(jsonEncode(BackupCrypto.encrypt(plain, password))));
    }
    return Uint8List.fromList(utf8.encode(plain));
  }

  /// 设置值清洗：只留 JSON 安全类型；内嵌凭据按需剔除。
  static Object? _sanitizeSettingValue(
    String name,
    Object? value, {
    required bool includeSecrets,
  }) {
    if (value is String) {
      final secretFields = _embeddedSecrets[name];
      if (secretFields != null && !includeSecrets) {
        try {
          final decoded = jsonDecode(value);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map) {
                for (final field in secretFields) {
                  item[field] = '';
                }
              }
            }
            return jsonEncode(decoded);
          }
        } catch (_) {
          return value;
        }
      }
      return value;
    }
    if (value is num || value is bool) return value;
    if (value is List) {
      return [
        for (final item in value)
          if (item is String || item is num || item is bool) item,
      ];
    }
    return null;
  }

  // -------------------------------------------------------------- 解析

  /// 解析备份文件字节。加密包未给口令时抛 needsPassword。
  static BackupPackage parse(Uint8List bytes, {String password = ''}) {
    Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map) throw const FormatException('not a map');
      decoded = Map<String, dynamic>.from(raw);
    } catch (_) {
      throw const BackupException('这不是 LU 的备份文件（JSON 解析失败）');
    }
    if (decoded['format'] == 'lu-backup-encrypted') {
      if (password.isEmpty) {
        throw const BackupException('该备份已加密，请输入口令',
            needsPassword: true);
      }
      final plain = BackupCrypto.decrypt(decoded, password);
      final inner = jsonDecode(plain);
      if (inner is! Map) {
        throw const BackupException('备份内容损坏');
      }
      decoded = Map<String, dynamic>.from(inner);
    }
    if (decoded['format'] != 'lu-backup') {
      throw const BackupException('这不是 LU 的备份文件');
    }
    final version = (decoded['version'] as num?)?.toInt() ?? 0;
    if (version > currentVersion) {
      throw BackupException(
          '备份版本 v$version 比当前应用支持的 v$currentVersion 新，请先升级 LU');
    }
    return BackupPackage(decoded);
  }

  // -------------------------------------------------------------- 导入

  static Future<String> importPackage(
    BackupPackage package, {
    required BackupImportMode mode,
    required PluginsController pluginsController,
  }) async {
    final replace = mode == BackupImportMode.replace;

    // 设置（含服务器/账号 JSON；凭据字段走安全存储）。
    if (replace) {
      await GStorage.clearRawSettingsExcept(
          (name) => name.startsWith('snapshot.'));
    }
    for (final entry in package.settings.entries) {
      if (_excludedKey(entry.key)) continue;
      await _importSetting(entry.key, entry.value);
    }

    // 追番收藏：合并时同 id 取时间较新的一份。
    if (replace) await GStorage.collectibles.clear();
    var collectCount = 0;
    for (final raw in package.collect) {
      if (raw is! Map) continue;
      final item = bangumiItemFromSnapshot(raw['bangumi']);
      if (item == null || item.id == 0) continue;
      final time = DateTime.fromMillisecondsSinceEpoch(
          (raw['time'] as num?)?.toInt() ?? 0);
      final existing = GStorage.collectibles.get(item.id);
      if (existing != null && existing.time.isAfter(time)) continue;
      await GStorage.putCollectible(CollectedBangumi(
        item,
        time,
        (raw['type'] as num?)?.toInt() ?? 1,
      ));
      collectCount++;
    }

    // 播放历史：合并时同 key 取最近观看的一份。
    if (replace) await GStorage.histories.clear();
    var historyCount = 0;
    for (final raw in package.history) {
      if (raw is! Map) continue;
      final item = bangumiItemFromSnapshot(raw['bangumi']);
      if (item == null || item.id == 0) continue;
      final history = History(
        item,
        (raw['lastWatchEpisode'] as num?)?.toInt() ?? 0,
        raw['adapterName']?.toString() ?? '',
        DateTime.fromMillisecondsSinceEpoch(
            (raw['lastWatchTime'] as num?)?.toInt() ?? 0),
        raw['lastSrc']?.toString() ?? '',
        raw['lastWatchEpisodeName']?.toString() ?? '',
        entryKind:
            HistoryEntryKind.normalize(raw['entryKind']?.toString() ?? ''),
        episodePageUrl: raw['episodePageUrl']?.toString() ?? '',
      );
      final progresses = raw['progresses'];
      if (progresses is Map) {
        for (final e in progresses.entries) {
          final episode = int.tryParse(e.key.toString());
          if (episode == null || e.value is! Map) continue;
          final p = Map<String, dynamic>.from(e.value as Map);
          history.progresses[episode] = Progress(
            (p['episode'] as num?)?.toInt() ?? episode,
            (p['road'] as num?)?.toInt() ?? 0,
            (p['progressMs'] as num?)?.toInt() ?? 0,
            updatedAtMs: (p['updatedAtMs'] as num?)?.toInt() ?? 0,
          );
        }
      }
      final existing = GStorage.histories.get(history.key);
      if (existing != null &&
          existing.lastWatchTime.isAfter(history.lastWatchTime)) {
        continue;
      }
      await GStorage.histories.put(history.key, history);
      historyCount++;
    }

    // 搜索历史：按关键词去重。
    if (replace) await GStorage.searchHistory.clear();
    final knownKeywords = {
      for (final item in GStorage.searchHistory.values) item.keyword,
    };
    for (final raw in package.searchHistory) {
      if (raw is! Map) continue;
      final keyword = raw['keyword']?.toString() ?? '';
      if (keyword.isEmpty || !knownKeywords.add(keyword)) continue;
      final timestamp = (raw['timestamp'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      await GStorage.searchHistory
          .put(timestamp.toString(), SearchHistory(keyword, timestamp));
    }

    // 弹幕屏蔽词。
    if (replace) await GStorage.shieldList.clear();
    final knownShield = GStorage.shieldList.values.toSet();
    for (final word in package.danmakuShield) {
      final text = word.toString();
      if (text.isEmpty || !knownShield.add(text)) continue;
      await GStorage.shieldList.add(text);
    }

    // 规则源。
    final importedPlugins = <Plugin>[
      for (final raw in package.plugins)
        if (raw is Map) Plugin.fromJson(Map<String, dynamic>.from(raw)),
    ].where((plugin) => plugin.name.isNotEmpty).toList();
    if (replace) {
      await pluginsController.replaceAllPlugins(importedPlugins);
    } else if (importedPlugins.isNotEmpty) {
      await pluginsController.updatePlugins(importedPlugins);
    }

    // 服务器/账号内存缓存与设置盒对齐。
    await EmbyService.instance.load(force: true);
    LuMediaVault.instance.reload();

    KazumiLogger().i(
        'Backup: imported (${mode.name}) collect=$collectCount history=$historyCount plugins=${importedPlugins.length}');
    return '导入完成：追番 $collectCount 部、历史 $historyCount 条、'
        '规则源 ${importedPlugins.length} 个、设置 ${package.settings.length} 项'
        '${package.includeSecrets ? '' : '（不含凭据，服务器需重新登录）'}';
  }

  /// 写一条设置；服务器/账号 JSON 里的凭据字段拆进安全存储，
  /// 盒里只留脱敏版，与正常保存路径保持一致。
  static Future<void> _importSetting(String name, Object? value) async {
    final secretFields = _embeddedSecrets[name];
    if (secretFields != null && value is String && value.isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final id = item['id']?.toString() ?? '';
            if (id.isEmpty) continue;
            for (final field in secretFields) {
              final secret = item[field]?.toString() ?? '';
              if (secret.isEmpty) continue;
              final key = switch ((name, field)) {
                ('embyServers', _) => SecretStore.embyTokenKey(id),
                ('luVaultServers', _) => SecretStore.vaultPasswordKey(id),
                ('luCloudAccounts', 'refreshToken') =>
                  SecretStore.cloudRefreshTokenKey(id),
                _ => SecretStore.cloudTokenKey(id),
              };
              await SecretStore.write(key, secret);
              item[field] = '';
            }
          }
          await GStorage.putRawSetting(name, jsonEncode(decoded));
          return;
        }
      } catch (e) {
        KazumiLogger().w('Backup: import "$name" failed', error: e);
        return;
      }
    }
    await GStorage.putRawSetting(name, value);
  }
}
