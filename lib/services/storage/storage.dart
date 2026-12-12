import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:hive_ce/hive.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/hive_registrar.g.dart';
import 'package:XL/modules/history/history_module.dart';
import 'package:XL/modules/collect/collect_module.dart';
import 'package:XL/modules/collect/collect_change_module.dart';
import 'package:XL/modules/collect/collect_sync_merger.dart';
import 'package:XL/modules/search/search_history_module.dart';
import 'package:XL/modules/download/download_module.dart';
import 'package:XL/services/storage/history_storage_coordinator.dart';
import 'package:XL/services/download/download_path_migration.dart';

import 'package:XL/services/storage/secret_store.dart';
import 'package:XL/services/storage/settings_keys.dart';
export 'package:XL/services/storage/settings_keys.dart';

class GStorage {
  /// Don't use favorites box, it's replaced by collectibles.
  static late Box<BangumiItem> favorites;
  static late Box<CollectedBangumi> collectibles;
  static late Box<History> histories;
  static late Box<CollectedBangumiChange> collectChanges;
  static late Box<String> shieldList;
  static late final Box<dynamic> _setting;
  static late Box<SearchHistory> searchHistory;
  static late Box<DownloadRecord> downloads;

  /// Hive directory path, initialized during init()
  static String? _hivePath;

  /// Queue to serialize write operations
  static Future<void> _collectChangesWriteQueue = Future.value();

  /// Next ID
  static int _nextCollectChangeId = 0;

  /// Flag to indicate if the next ID has initialized
  static bool _collectChangeIdInitialized = false;

  /// Ensure collect-related write sequentially
  static Future<T> _runCollectChangesWriteExclusive<T>(
    Future<T> Function() action,
  ) {
    final completer = Completer<T>();
    final previousWrite = _collectChangesWriteQueue;

    _collectChangesWriteQueue = (() async {
      try {
        await previousWrite;
      } catch (_) {}

      try {
        completer.complete(await action());
      } catch (e, stackTrace) {
        completer.completeError(e, stackTrace);
      }
    })();

    return completer.future;
  }

  /// init id generator
  static void _initializeNextCollectChangeIdLocked() {
    if (_collectChangeIdInitialized) {
      return;
    }

    var maxExistingId = 0;
    for (final key in collectChanges.keys) {
      if (key is int && key > maxExistingId) {
        maxExistingId = key;
      }
    }

    _nextCollectChangeId = maxExistingId;
    _collectChangeIdInitialized = true;
  }

  /// Generate id for collect change
  static int _generateCollectChangeIdLocked() {
    _initializeNextCollectChangeIdLocked();

    final currentSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // Ensure ID is greater than any existing ID, or equal to current timestamp.
    var nextId = _nextCollectChangeId < currentSeconds
        ? currentSeconds
        : _nextCollectChangeId + 1;
    while (collectChanges.containsKey(nextId)) {
      nextId++;
    }
    _nextCollectChangeId = nextId;
    return nextId;
  }

  /// Append a new collect change
  static Future<CollectedBangumiChange> appendCollectChange({
    required int bangumiId,
    required int action,
    required int type,
    int? timestamp,
  }) {
    return _runCollectChangesWriteExclusive(() async {
      final change = CollectedBangumiChange(
        _generateCollectChangeIdLocked(),
        bangumiId,
        action,
        type,
        timestamp ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000),
      );
      await collectChanges.put(change.id, change);
      await collectChanges.flush();
      return change;
    });
  }

  /// Update an existing collect change
  static Future<void> putCollectChange(CollectedBangumiChange change) {
    return _runCollectChangesWriteExclusive(() async {
      _initializeNextCollectChangeIdLocked();
      if (change.id > _nextCollectChangeId) {
        _nextCollectChangeId = change.id;
      }
      await collectChanges.put(change.id, change);
      await collectChanges.flush();
    });
  }

  /// Put a collectible using the same write queue
  static Future<void> putCollectible(CollectedBangumi collectible) {
    return _runCollectChangesWriteExclusive(() async {
      await collectibles.put(collectible.bangumiItem.id, collectible);
      await collectibles.flush();
    });
  }

  /// Delete a collectible using the shared collect write queue.
  static Future<void> deleteCollectible(int bangumiId) {
    return _runCollectChangesWriteExclusive(() async {
      await collectibles.delete(bangumiId);
      await collectibles.flush();
    });
  }

  static Future init() async {
    _hivePath = '${(await getApplicationSupportDirectory()).path}/hive';

    Hive.registerAdapters();

    // Open each box with automatic recovery on corruption
    favorites = await _openBoxSafe<BangumiItem>('favorites');
    collectibles = await _openBoxSafe<CollectedBangumi>('collectibles');
    histories = await _openBoxSafe<History>('histories');
    _setting = await _openBoxSafe<dynamic>('setting');
    collectChanges =
        await _openBoxSafe<CollectedBangumiChange>('collectchanges');
    shieldList = await _openBoxSafe<String>('shieldList');
    searchHistory = await _openBoxSafe<SearchHistory>('searchHistory');
    downloads = await _openBoxSafe<DownloadRecord>('downloads');
    if (Platform.isIOS) {
      await rebaseIosDownloadPaths(downloads);
    }
    await _migrateSecretsToSecureStorage();
  }

  /// 把 Hive 里的明文凭据迁入安全存储（Keychain/KeyStore 等）。
  ///
  /// 覆盖：WebDAV 密码、Bangumi token、可能内嵌账号密码的代理地址，
  /// Emby 服务器 JSON 里的 accessToken、资源库服务器 JSON 里的
  /// password（含 Plex/Jellyfin 等类型），以及云盘账号 JSON 里的
  /// token/refreshToken。迁移成功的字段从 Hive 删除；安全存储不可用时保留明文
  /// 并把值放进内存缓存，功能不受影响，下次启动会重试迁移。
  /// 任何一步失败都只记日志，绝不挡启动。
  static Future<void> _migrateSecretsToSecureStorage() async {
    for (final name in SecretStore.secretSettingNames) {
      try {
        final legacy = _setting.get(name);
        if (legacy is String && legacy.isNotEmpty) {
          SecretStore.cacheValue(name, legacy);
          if (await SecretStore.write(name, legacy)) {
            await _setting.delete(name);
            KazumiLogger()
                .i('GStorage: secret "$name" migrated to secure storage');
          } else {
            KazumiLogger().w(
                'GStorage: secure storage unavailable, "$name" kept in Hive');
          }
        } else {
          await SecretStore.read(name);
        }
      } catch (e) {
        KazumiLogger()
            .w('GStorage: secret migration failed for "$name"', error: e);
      }
    }
    await _migrateEmbeddedSecrets(
      settingName: SettingsKeys.embyServers.name,
      fields: [('accessToken', SecretStore.embyTokenKey)],
    );
    await _migrateEmbeddedSecrets(
      settingName: 'luVaultServers',
      fields: [('password', SecretStore.vaultPasswordKey)],
    );
    await _migrateEmbeddedSecrets(
      settingName: 'luCloudAccounts',
      fields: [
        ('token', SecretStore.cloudTokenKey),
        ('refreshToken', SecretStore.cloudRefreshTokenKey),
      ],
    );
  }

  /// 迁移 JSON 数组设置项里内嵌的凭据字段（如服务器列表里的 token）。
  /// [fields] 是 (JSON 字段名, 安全存储 key 生成器) 列表，一个条目可有
  /// 多个凭据字段（如云盘的 token + refreshToken）。
  static Future<void> _migrateEmbeddedSecrets({
    required String settingName,
    required List<(String, String Function(String id))> fields,
  }) async {
    try {
      final raw = _setting.get(settingName);
      if (raw is! String || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      var changed = false;
      for (final item in decoded) {
        if (item is! Map) continue;
        final id = item['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        for (final (secretField, secureKeyOf) in fields) {
          final secureKey = secureKeyOf(id);
          final embedded = item[secretField]?.toString() ?? '';
          if (embedded.isNotEmpty) {
            SecretStore.cacheValue(secureKey, embedded);
            if (await SecretStore.write(secureKey, embedded)) {
              item.remove(secretField);
              changed = true;
            } else {
              KazumiLogger().w(
                  'GStorage: secure storage unavailable, embedded secret '
                  'for "$id" kept in Hive');
            }
          } else {
            await SecretStore.read(secureKey);
          }
        }
      }
      if (changed) {
        await _setting.put(settingName, jsonEncode(decoded));
        KazumiLogger().i(
            'GStorage: embedded secrets in "$settingName" migrated to '
            'secure storage');
      }
    } catch (e) {
      KazumiLogger().w(
          'GStorage: embedded secret migration failed for "$settingName"',
          error: e);
    }
  }

  /// Open a Hive box with automatic recovery on corruption.
  ///
  /// 损坏时先把原文件改名备份（`*.corrupt-<时间戳>.bak`，每盒保留最近
  /// 3 份）再重建空盒，而不是直接删除——备份还在，数据就有抢救机会，
  /// 排查问题时也能拿到现场。
  static Future<Box<T>> _openBoxSafe<T>(String boxName) async {
    try {
      return await Hive.openBox<T>(boxName);
    } catch (e) {
      KazumiLogger().e(
          'GStorage: Box "$boxName" corrupted, backing up and rebuilding',
          error: e);

      await _backupCorruptedBoxFiles(boxName);

      try {
        final box = await Hive.openBox<T>(boxName);
        KazumiLogger().i(
            'GStorage: Box "$boxName" rebuilt (corrupted copy kept as backup)');
        return box;
      } catch (e2) {
        KazumiLogger()
            .e('GStorage: Failed to recover box "$boxName"', error: e2);
        rethrow;
      }
    }
  }

  /// 把损坏的盒文件改名备份，并清理过旧的备份（每盒最多留 3 份）。
  static Future<void> _backupCorruptedBoxFiles(String boxName) async {
    if (_hivePath == null) return;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (final ext in const ['hive', 'lock']) {
      final file = File('$_hivePath/$boxName.$ext');
      try {
        if (await file.exists()) {
          final backup = '$_hivePath/$boxName.$ext.corrupt-$stamp.bak';
          await file.rename(backup);
          KazumiLogger()
              .i('GStorage: corrupted box backed up to $backup');
        }
      } catch (e) {
        // 改名失败（如跨卷/权限）再退回删除，否则重建还会撞上坏文件。
        KazumiLogger().e(
            'GStorage: failed to back up "$boxName.$ext", deleting instead',
            error: e);
        try {
          await file.delete();
        } catch (_) {}
      }
    }
    // 只保留最近 3 份 .hive 备份，防止反复损坏把磁盘堆满。
    try {
      final dir = Directory(_hivePath!);
      final backups = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File &&
            entity.path.contains('/$boxName.hive.corrupt-') &&
            entity.path.endsWith('.bak')) {
          backups.add(entity);
        }
      }
      backups.sort((a, b) => b.path.compareTo(a.path));
      for (final old in backups.skip(3)) {
        try {
          await old.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<void> backupBox(String boxName, String backupFilePath) async {
    final appDocumentDir = await getApplicationSupportDirectory();
    final hiveBoxFile = File('${appDocumentDir.path}/hive/$boxName.hive');
    if (await hiveBoxFile.exists()) {
      await hiveBoxFile.copy(backupFilePath);
      KazumiLogger().i('GStorage: backup success: $backupFilePath');
    } else {
      KazumiLogger().w('GStorage: Hive box does not exist: $boxName');
    }
  }

  static Future<void> patchHistory(String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox = await Hive.openBox('tempHistoryBox', bytes: backupContent);
    try {
      final tempBoxItems = tempBox.toMap().entries;
      await HistoryStorageCoordinator().run(() async {
        for (final tempBoxItem in tempBoxItems) {
          final tempHistory = tempBoxItem.value as History;
          tempHistory.entryKind =
              HistoryEntryKind.normalize(tempHistory.entryKind);
          final targetKey = tempHistory.key;
          final existing = histories.get(targetKey);
          if (existing == null ||
              existing.lastWatchTime.isBefore(tempHistory.lastWatchTime)) {
            await histories.put(targetKey, tempHistory);
          }
        }
      });
    } finally {
      await tempBox.close();
    }
  }

  static Future<void> restoreCollectibles(String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox =
        await Hive.openBox('tempCollectiblesBox', bytes: backupContent);
    final tempBoxItems = tempBox.toMap().entries;
    KazumiLogger().i(
        'WebDav: restoring collectibles. tempCollectiblesBox length ${tempBoxItems.length}');

    await collectibles.clear();
    for (var tempBoxItem in tempBoxItems) {
      await collectibles.put(tempBoxItem.key, tempBoxItem.value);
    }
    await tempBox.close();
  }

  static Future<List<CollectedBangumi>> getCollectiblesFromFile(
      String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox =
        await Hive.openBox('tempCollectiblesBox', bytes: backupContent);
    final tempBoxItems = tempBox.toMap().entries;
    KazumiLogger().i(
        'WebDav: get collectibles from file. tempCollectiblesBox length ${tempBoxItems.length}');

    final List<CollectedBangumi> collectibles = [];
    for (var tempBoxItem in tempBoxItems) {
      collectibles.add(tempBoxItem.value);
    }
    await tempBox.close();
    return collectibles;
  }

  static Future<List<CollectedBangumiChange>> getCollectChangesFromFile(
      String backupFilePath) async {
    final backupFile = File(backupFilePath);
    final backupContent = await backupFile.readAsBytes();
    final tempBox =
        await Hive.openBox('tempCollectChangesBox', bytes: backupContent);
    final tempBoxItems = tempBox.toMap().entries;
    KazumiLogger().i(
        'WebDav: get collectChanges from file. tempCollectChangesBox length ${tempBoxItems.length}');

    final List<CollectedBangumiChange> collectChanges = [];
    for (var tempBoxItem in tempBoxItems) {
      collectChanges.add(tempBoxItem.value);
    }
    await tempBox.close();
    return collectChanges;
  }

  static Future<void> patchCollectibles(
      List<CollectedBangumi> remoteCollectibles,
      List<CollectedBangumiChange> remoteChanges) async {
    await _runCollectChangesWriteExclusive(() async {
      final mergeResult = CollectSyncMerger.mergeWebDav(
        localCollectibles: collectibles.values.toList(),
        localChanges: collectChanges.values.toList(),
        remoteCollectibles: remoteCollectibles,
        remoteChanges: remoteChanges,
      );

      // Update local storage
      await collectibles.clear();
      for (var collect in mergeResult.collectibles) {
        await collectibles.put(collect.bangumiItem.id, collect);
      }
      await collectibles.flush();

      await collectChanges.clear();
      for (var change in mergeResult.changes) {
        await collectChanges.put(change.id, change);
      }
      await collectChanges.flush();

      _collectChangeIdInitialized = false;
      _initializeNextCollectChangeIdLocked();
    });
  }

  static T getSetting<T>(
    SettingKey<T> key, {
    SettingContext context = const SettingContext(),
  }) {
    final defaultValue = key.resolveDefault(context);
    // 凭据类设置走安全存储的内存缓存（启动迁移时已加载）。
    if (SecretStore.isSecretSetting(key.name)) {
      final cached = SecretStore.cached(key.name);
      if (cached is T) return cached as T;
    }
    final storedValue = _setting.get(key.name);
    if (storedValue is T) {
      return storedValue;
    }
    return defaultValue;
  }

  static Future<void> putSetting<T>(SettingKey<T> key, T value) async {
    if (SecretStore.isSecretSetting(key.name) && value is String) {
      // 先更新缓存（同步生效），再落安全存储；失败才回退 Hive 明文。
      SecretStore.cacheValue(key.name, value);
      if (await SecretStore.write(key.name, value)) {
        await _setting.delete(key.name);
      } else {
        await _setting.put(key.name, value);
      }
      return;
    }
    await _setting.put(key.name, value);
  }

  static Stream<void> watchSettings(Iterable<SettingKey<Object?>> keys) {
    final names = keys.map((key) => key.name).toSet();
    return _setting.watch().where((event) => names.contains(event.key)).map((_) {});
  }

  static List<String> getStringListSettingByName(
    String key, {
    List<String> defaultValue = const [],
  }) {
    final storedValue = _setting.get(key);
    if (storedValue is List) {
      return storedValue.whereType<String>().toList();
    }
    return defaultValue;
  }

  static Future<void> putStringListSettingByName(
    String key,
    List<String> value,
  ) async {
    await _setting.put(key, value);
  }

  static Future<void> resetSettings(Iterable<SettingKey<Object?>> keys) async {
    await _setting.deleteAll(keys.map((key) => key.name));
    // 凭据类设置还要清掉安全存储与缓存，否则重置后读到的还是旧值。
    for (final key in keys) {
      if (SecretStore.isSecretSetting(key.name)) {
        await SecretStore.delete(key.name);
      }
    }
    await _setting.flush();
  }

  // ---------------------------------------------------------- 备份迁移用
  // 配置备份需要整盒快照（含未注册进 SettingsKeys 的键，如资源库
  // 服务器列表）。只暴露原始读写，脱敏/排除规则在备份服务里做。

  /// 设置盒全部键值的快照（凭据类键不在盒里，见 SecretStore）。
  static Map<String, Object?> rawSettingsSnapshot() => {
        for (final key in _setting.keys) key.toString(): _setting.get(key),
      };

  /// 按原始键名写设置。凭据类键走安全存储，与 [putSetting] 一致。
  static Future<void> putRawSetting(String name, Object? value) async {
    if (value == null) {
      await deleteRawSetting(name);
      return;
    }
    if (SecretStore.isSecretSetting(name) && value is String) {
      SecretStore.cacheValue(name, value);
      if (await SecretStore.write(name, value)) {
        await _setting.delete(name);
      } else {
        await _setting.put(name, value);
      }
      return;
    }
    await _setting.put(name, value);
  }

  static Future<void> deleteRawSetting(String name) async {
    await _setting.delete(name);
    if (SecretStore.isSecretSetting(name)) {
      await SecretStore.delete(name);
    }
  }

  /// 备份「替换导入」用：删掉除 [keep] 谓词保留外的全部设置键。
  static Future<void> clearRawSettingsExcept(
      bool Function(String name) keep) async {
    final doomed = [
      for (final key in _setting.keys)
        if (!keep(key.toString())) key,
    ];
    await _setting.deleteAll(doomed);
    await _setting.flush();
  }

  static Future<void> resetPlayerSettings() async {
    await resetSettings(SettingsKeys.byGroup(SettingGroup.player));
  }

  static Future<void> resetDanmakuSettings() async {
    await resetSettings(SettingsKeys.byGroup(SettingGroup.danmaku));
  }

  GStorage._();
}
