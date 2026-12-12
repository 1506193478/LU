import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/services/auth/provider_auth.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/services/storage/secret_store.dart';
import 'package:XL/services/storage/settings_keys.dart';
import 'package:XL/services/storage/storage.dart';

/// Plex PIN 授权 + Jellyfin Quick Connect（Batch F）。
///
/// 两家都不需要注册开发者应用、没有 client_secret：
/// - Plex 官方流程：本地 UUID 作 X-Plex-Client-Identifier →
///   POST plex.tv/api/v2/pins（strong=true）→ 应用内浏览器打开
///   app.plex.tv/auth 登录 → 轮询 pins/{id} 的 authToken →
///   GET /api/v2/user + /api/v2/resources 选服务器。
/// - Jellyfin Quick Connect：GET /QuickConnect/Enabled →
///   POST /QuickConnect/Initiate 拿 Code/Secret → 应用内浏览器打开
///   服务器 Web 端输码 → 轮询 /QuickConnect/Connect →
///   POST /Users/AuthenticateWithQuickConnect 换 AccessToken。
/// Emby 不在此列（Clara 明确排除），保持原手动登录。

class PlexServerChoice {
  const PlexServerChoice({
    required this.name,
    required this.machineId,
    required this.accessToken,
    required this.connections,
    required this.owned,
  });

  final String name;
  final String machineId;

  /// 访问这台 PMS 的 token（与 plex.tv 账号 token 不同）。
  final String accessToken;

  /// 候选连接地址，已按 local > 非 relay > relay 排序。
  final List<String> connections;
  final bool owned;

  String get bestConnection => connections.isEmpty ? '' : connections.first;
}

class PlexLoginResult {
  const PlexLoginResult({
    required this.username,
    required this.accountToken,
    required this.servers,
  });

  final String username;
  final String accountToken;
  final List<PlexServerChoice> servers;
}

class PlexAuth {
  PlexAuth._();

  static const _product = 'LU';
  static const _clientIdKey = SettingKey<String>(
    'oauth.plex.clientIdentifier',
    '',
    group: SettingGroup.emby,
  );

  /// 本机实例的 X-Plex-Client-Identifier：首次生成 UUID 后持久化，
  /// Plex 官方允许自生成，无需注册、无 secret。
  static String clientIdentifier() {
    var stored = GStorage.getSetting(_clientIdKey).trim();
    if (stored.isEmpty) {
      final random = Random.secure();
      String hex(int n) => [
            for (var i = 0; i < n; i++)
              random.nextInt(256).toRadixString(16).padLeft(2, '0')
          ].join();
      stored =
          '${hex(4)}-${hex(2)}-4${hex(2).substring(1)}-${hex(2)}-${hex(6)}';
      GStorage.putSetting(_clientIdKey, stored);
    }
    return stored;
  }

  static Map<String, String> _headers([String? token]) => {
        'Accept': 'application/json',
        'X-Plex-Product': _product,
        'X-Plex-Version': '1.0',
        'X-Plex-Client-Identifier': clientIdentifier(),
        'X-Plex-Platform': 'LU',
        'X-Plex-Device': 'LU',
        if (token != null && token.isNotEmpty) 'X-Plex-Token': token,
      };

  static Dio _dio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        validateStatus: (code) => code != null && code < 500,
      ));

  /// 发起 Plex 浏览器授权。onStatus 给 UI 显示进度；
  /// 用户在浏览器取消/超时抛 [ProviderAuthException]。
  /// PIN 官方有效期约 15 分钟，这里轮询 5 分钟后提示重试。
  static Future<PlexLoginResult> browserLogin({
    void Function(String status)? onStatus,
    bool Function()? isCancelled,
  }) async {
    final dio = _dio();
    onStatus?.call('正在向 Plex 申请授权码…');
    final Response<dynamic> pinRes;
    try {
      pinRes = await dio.post('https://plex.tv/api/v2/pins',
          data: {'strong': true},
          options: Options(headers: _headers()));
    } on DioException catch (e) {
      throw ProviderAuthException(
          '连接 Plex 失败：${e.message ?? e.type.name}');
    }
    final pin = pinRes.data;
    if (pin is! Map || pin['id'] == null || pin['code'] == null) {
      throw ProviderAuthException('Plex 申请授权码失败（HTTP ${pinRes.statusCode}）');
    }
    final pinId = pin['id'].toString();
    final code = pin['code'].toString();

    // 官方 Auth App 地址，参数在 fragment 里；forwardUrl 让授权完
    // 跳回 kazumi://auth/plex，App 被切到前台后轮询立刻能拿到 token。
    final authUrl = Uri.parse('https://app.plex.tv/auth#').replace(
      fragment: '?${Uri(queryParameters: {
        'clientID': clientIdentifier(),
        'code': code,
        'context[device][product]': _product,
        'forwardUrl': ProviderAuth.redirectUri('plex'),
      }).query}',
    );
    onStatus?.call('已打开 Plex 登录页，授权后自动返回…');
    await ProviderAuth.openBrowser(authUrl);

    final deadline = DateTime.now().add(const Duration(minutes: 5));
    String? accountToken;
    while (DateTime.now().isBefore(deadline)) {
      if (isCancelled?.call() ?? false) {
        throw ProviderAuthException('已取消授权');
      }
      await Future<void>.delayed(const Duration(seconds: 2));
      try {
        final res = await dio.get('https://plex.tv/api/v2/pins/$pinId',
            options: Options(headers: _headers()));
        final body = res.data;
        if (body is Map) {
          final token = body['authToken']?.toString() ?? '';
          if (token.isNotEmpty) {
            accountToken = token;
            break;
          }
          if (body['expiresAt'] != null &&
              DateTime.tryParse(body['expiresAt'].toString())
                      ?.isBefore(DateTime.now()) ==
                  true) {
            throw ProviderAuthException('Plex 授权码已过期，请重新发起');
          }
        }
      } on DioException {
        // 网络抖动继续轮询；429 时多等一会儿。
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
    if (accountToken == null) {
      throw ProviderAuthException('Plex 授权超时，请重新发起');
    }

    onStatus?.call('授权成功，正在读取账号与服务器…');
    var username = '';
    try {
      final res = await dio.get('https://plex.tv/api/v2/user',
          options: Options(headers: _headers(accountToken)));
      final body = res.data;
      if (body is Map) {
        username =
            (body['username'] ?? body['title'] ?? body['email'] ?? '')
                .toString();
      }
    } catch (_) {}

    final servers = <PlexServerChoice>[];
    try {
      final res = await dio.get(
        'https://plex.tv/api/v2/resources',
        queryParameters: {
          'includeHttps': '1',
          'includeRelay': '1',
          'includeIPv6': '1',
        },
        options: Options(headers: _headers(accountToken)),
      );
      final body = res.data;
      if (body is List) {
        for (final e in body) {
          if (e is! Map) continue;
          final provides = e['provides']?.toString() ?? '';
          if (!provides.split(',').contains('server')) continue;
          final rawConns = e['connections'];
          final conns = <({String uri, bool local, bool relay})>[];
          if (rawConns is List) {
            for (final c in rawConns) {
              if (c is Map && c['uri'] != null) {
                conns.add((
                  uri: c['uri'].toString(),
                  local: c['local'] == true,
                  relay: c['relay'] == true,
                ));
              }
            }
          }
          conns.sort((a, b) {
            int rank(({String uri, bool local, bool relay}) c) =>
                c.local ? 0 : (c.relay ? 2 : 1);
            return rank(a).compareTo(rank(b));
          });
          servers.add(PlexServerChoice(
            name: (e['name'] ?? 'Plex').toString(),
            machineId: (e['clientIdentifier'] ?? '').toString(),
            accessToken: (e['accessToken'] ?? '').toString(),
            connections: [for (final c in conns) c.uri],
            owned: e['owned'] == true,
          ));
        }
      }
    } on DioException catch (e) {
      throw ProviderAuthException(
          '读取 Plex 服务器列表失败：${e.message ?? e.type.name}');
    }

    // 账号 token 进安全存储（退出登录时删）；服务器 token 随 vault
    // 服务器的 password 字段走既有安全存储。
    await SecretStore.write(
        SecretStore.oauthTokenKey('plex', username, 'accessToken'),
        accountToken);
    return PlexLoginResult(
        username: username, accountToken: accountToken, servers: servers);
  }

  /// 把选中的 Plex 服务器写进资源库。同一 machineId 重复授权只更新。
  static Future<LuVaultServer> saveServer(
    PlexLoginResult login,
    PlexServerChoice choice,
  ) async {
    final uri = Uri.tryParse(choice.bestConnection);
    if (uri == null || uri.host.isEmpty) {
      throw ProviderAuthException('这台 Plex 服务器没有可用连接地址');
    }
    final id = 'plex-${choice.machineId.isEmpty ? uri.host : choice.machineId}';
    final server = LuVaultServer(
      id: id,
      type: 'plex',
      name: choice.name,
      note: login.username.isEmpty ? '' : 'Plex · ${login.username}',
      host: uri.host,
      path: uri.path == '/' ? '' : uri.path,
      port: uri.hasPort ? uri.port : 32400,
      https: uri.scheme == 'https',
      user: login.username,
      // 服务器 accessToken 放 password 字段：vault 落盘时自动进安全存储。
      password: choice.accessToken,
      addedAt: DateTime.now().millisecondsSinceEpoch,
      backupLines: [
        for (var i = 1; i < choice.connections.length; i++)
          _backupLine(choice.connections[i], i),
      ].whereType<LuBackupLine>().toList(),
    );
    await LuMediaVault.instance.saveServer(server);
    return server;
  }

  static LuBackupLine? _backupLine(String url, int index) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return null;
    return LuBackupLine(
      id: 'plex-line-$index',
      name: uri.host,
      host: uri.host,
      path: uri.path == '/' ? '' : uri.path,
      port: uri.hasPort ? uri.port : 32400,
      https: uri.scheme == 'https',
    );
  }

  /// 退出 Plex：删账号 token；资源库里的服务器条目由用户在资源库删除
  /// （删条目时其服务器 token 一并从安全存储移除）。
  static Future<void> logout(String username) => SecretStore.delete(
      SecretStore.oauthTokenKey('plex', username, 'accessToken'));
}

// ------------------------------------------------------------ Jellyfin

class JellyfinQuickConnect {
  JellyfinQuickConnect._();

  static Map<String, String> _headers() => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        // Jellyfin 要求 Authorization 头带 Client/Device/DeviceId/Version。
        'Authorization':
            'MediaBrowser Client="LU", Device="LU", '
                'DeviceId="${EmbyService.instance.deviceId}", Version="1.0"',
      };

  static Dio _dio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        validateStatus: (code) => code != null && code < 500,
      ));

  static String _base(String serverUrl) =>
      serverUrl.replaceAll(RegExp(r'/$'), '');

  /// 服务器是否开启 Quick Connect。连不上/未开启都返回 false，
  /// UI 据此提示改用手动登录。
  static Future<bool> isEnabled(String serverUrl) async {
    try {
      final res = await _dio().get('${_base(serverUrl)}/QuickConnect/Enabled',
          options: Options(headers: _headers()));
      return res.data == true;
    } catch (_) {
      return false;
    }
  }

  /// 发起 Quick Connect：Initiate → 应用内浏览器打开服务器 Web 端
  /// （用户在已登录的 Web/客户端里输码）→ 轮询 Connect →
  /// AuthenticateWithQuickConnect。成功返回可直接 upsert 的 EmbyServer
  /// （Jellyfin 与 Emby 同一套 API，沿用既有存储）。
  /// [onCode] 把 6 位码交给 UI 显示；取消/超时抛异常。
  static Future<EmbyServer> browserLogin({
    required String serverUrl,
    required String serverId,
    required String displayName,
    void Function(String code)? onCode,
    bool Function()? isCancelled,
  }) async {
    final base = _base(serverUrl);
    final dio = _dio();
    if (!await isEnabled(base)) {
      throw ProviderAuthException(
          '这台 Jellyfin 服务器未开启 Quick Connect（或连不上），请用下方账号密码登录；'
          '管理员可在控制台「常规」里开启 Quick Connect。');
    }
    final Response<dynamic> initRes;
    try {
      initRes = await dio.post('$base/QuickConnect/Initiate',
          options: Options(headers: _headers()));
    } on DioException catch (e) {
      throw ProviderAuthException(
          '发起 Quick Connect 失败：${e.message ?? e.type.name}');
    }
    final init = initRes.data;
    if (init is! Map || init['Secret'] == null || init['Code'] == null) {
      throw ProviderAuthException(
          '发起 Quick Connect 失败（HTTP ${initRes.statusCode}）');
    }
    final secret = init['Secret'].toString();
    final code = init['Code'].toString();
    onCode?.call(code);

    // 打开服务器自己的 Web 端：登录后在「设置 → Quick Connect」输码。
    await ProviderAuth.openBrowser(Uri.parse('$base/web/index.html'));

    final deadline = DateTime.now().add(const Duration(minutes: 5));
    var authenticated = false;
    while (DateTime.now().isBefore(deadline)) {
      if (isCancelled?.call() ?? false) {
        throw ProviderAuthException('已取消授权');
      }
      await Future<void>.delayed(const Duration(seconds: 2));
      try {
        final res = await dio.get('$base/QuickConnect/Connect',
            queryParameters: {'secret': secret},
            options: Options(headers: _headers()));
        final body = res.data;
        if (body is Map && body['Authenticated'] == true) {
          authenticated = true;
          break;
        }
        if (res.statusCode == 404) {
          throw ProviderAuthException('Quick Connect 码已过期，请重新发起');
        }
      } on DioException {
        // 网络抖动继续轮询。
      }
    }
    if (!authenticated) {
      throw ProviderAuthException('Quick Connect 授权超时，请重新发起');
    }

    final Response<dynamic> authRes;
    try {
      authRes = await dio.post('$base/Users/AuthenticateWithQuickConnect',
          data: jsonEncode({'Secret': secret}),
          options: Options(headers: _headers()));
    } on DioException catch (e) {
      throw ProviderAuthException(
          'Quick Connect 登录失败：${e.message ?? e.type.name}');
    }
    final auth = authRes.data;
    if (auth is! Map || auth['AccessToken'] == null) {
      throw ProviderAuthException(
          'Quick Connect 登录失败（HTTP ${authRes.statusCode}）');
    }
    final user = auth['User'];
    final server = EmbyServer(
      id: serverId,
      name: displayName,
      url: base,
      userId: user is Map ? (user['Id'] ?? '').toString() : '',
      userName: user is Map ? (user['Name'] ?? '').toString() : '',
      accessToken: auth['AccessToken'].toString(),
      allowBadCertificate:
          GStorage.getSetting(SettingsKeys.allowBadCertificates),
    );
    await EmbyService.instance.upsert(server);
    await EmbyService.instance.setActive(server.id);
    return server;
  }
}
