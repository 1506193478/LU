import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/settings_keys.dart';

/// 凭据的安全存储（iOS/macOS Keychain、Android KeyStore 加密、Windows
/// DPAPI、Linux libsecret）。
///
/// 设计要点：
/// - 业务代码大量同步读设置（GStorage.getSetting），所以这里维护一份
///   内存缓存：启动迁移时把安全存储里的值读进缓存，之后同步读走缓存，
///   写则同时更新缓存并异步落安全存储。
/// - 安全存储不可用（Linux 缺 libsecret、测试环境无插件、Keychain 异常）
///   时所有方法返回失败而不是抛异常，调用方回退到旧的 Hive 明文存储，
///   保证不丢凭据；日志里会留一条警告。
class SecretStore {
  SecretStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  /// 需要迁入安全存储的普通设置项（按 Hive key 名匹配）。
  /// proxyUrl 可能内嵌 `user:pass@`，一并按凭据处理。
  static final Set<String> secretSettingNames = {
    SettingsKeys.webDavPassword.name,
    SettingsKeys.bangumiAccessToken.name,
    SettingsKeys.proxyUrl.name,
    SettingsKeys.tmdbApiKey.name,
  };

  static bool isSecretSetting(String name) =>
      secretSettingNames.contains(name);

  /// Emby 服务器 accessToken 的安全存储 key。
  static String embyTokenKey(String serverId) => 'embyAccessToken:$serverId';

  /// 资源库服务器（LuVaultServer）密码的安全存储 key。
  static String vaultPasswordKey(String serverId) =>
      'luVaultPassword:$serverId';

  /// 云盘账号（LuCloudAccount）access token / cookie 的安全存储 key。
  static String cloudTokenKey(String accountId) =>
      'luCloudToken:$accountId';

  /// 云盘账号 refresh token 的安全存储 key。
  static String cloudRefreshTokenKey(String accountId) =>
      'luCloudRefreshToken:$accountId';

  /// 通用 OAuth 令牌 key，供后续浏览器 OAuth 登录（Plex/Jellyfin/各云盘）
  /// 复用：provider 如 `plex`/`jellyfin`/`aliyun`，kind 如
  /// `accessToken`/`refreshToken`。走同一套 read/write/delete + 缓存。
  static String oauthTokenKey(String provider, String accountId, String kind) =>
      'oauth:$provider:$accountId:$kind';

  static final Map<String, String> _cache = {};

  /// 同步读缓存。未加载过返回 null（与「值为空字符串」区分）。
  static String? cached(String key) => _cache[key];

  static void cacheValue(String key, String value) {
    _cache[key] = value;
  }

  /// 从安全存储读一个值并进缓存。失败/不存在返回 null。
  static Future<String?> read(String key) async {
    try {
      final value = await _storage.read(key: key);
      if (value != null) {
        _cache[key] = value;
      }
      return value;
    } catch (e) {
      KazumiLogger()
          .w('SecretStore: secure read failed for "$key"', error: e);
      return null;
    }
  }

  /// 写安全存储（空字符串视为删除）。先更新缓存保证同步读立刻生效。
  /// 返回是否成功落盘；失败时调用方应回退明文存储，避免凭据丢失。
  static Future<bool> write(String key, String value) async {
    _cache[key] = value;
    try {
      if (value.isEmpty) {
        await _storage.delete(key: key);
      } else {
        await _storage.write(key: key, value: value);
      }
      return true;
    } catch (e) {
      KazumiLogger()
          .w('SecretStore: secure write failed for "$key"', error: e);
      return false;
    }
  }

  static Future<void> delete(String key) async {
    _cache.remove(key);
    try {
      await _storage.delete(key: key);
    } catch (e) {
      KazumiLogger()
          .w('SecretStore: secure delete failed for "$key"', error: e);
    }
  }
}
