import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:XL/services/emby/lu_cloud_drive.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/secret_store.dart';
import 'package:XL/services/storage/settings_keys.dart';
import 'package:XL/services/storage/storage.dart';

/// 服务商浏览器授权登录（Batch F）。
///
/// Clara 的要求：「添加的那几个服务器可以直接对接他们的 api，点击后会在
/// app 里拉起浏览器进入到网站进行登录授权，授权后返回 app 登录成功，
/// 除了 emby」。
///
/// 各家真实流程（均按官方文档核对，见 docs/provider-auth.md）：
/// - Plex：官方 PIN 流程。本地生成 UUID 作 X-Plex-Client-Identifier
///   （无需注册、无 secret），POST plex.tv/api/v2/pins 拿 code，应用内
///   浏览器打开 app.plex.tv/auth 登录授权，轮询 pins/{id} 拿 authToken，
///   再取 /api/v2/user 与 /api/v2/resources 选服务器。
/// - Jellyfin：Quick Connect。填服务器地址后 Initiate 拿 6 位码，
///   应用内浏览器打开服务器 Web 端输码授权，轮询 Connect 后
///   AuthenticateWithQuickConnect 换 token。服务器未开启时回退手动登录。
/// - Bangumi / 阿里 / 百度 / OneDrive / Dropbox：OAuth 2.0 授权码流程，
///   应用内浏览器打开官方授权页，回调 kazumi://auth/<provider> 返回 App。
///   OneDrive / Dropbox / 阿里走 PKCE 公共客户端（无 secret）；
///   Bangumi / 百度官方要求 client_secret，只能由 Clara 自己注册应用后
///   填入（设置里填或 --dart-define），绝不内置任何人的 secret。
/// - 123 账号密码、115 扫码保持原有官方接口；WebDAV/SMB/FTP/飞牛没有
///   OAuth 网站，保持凭据表单 + 连通性校验；Emby 按要求完全不动。
///
/// 回调 scheme 复用 App 已有的 kazumi（iOS Info.plist / Android
/// intent-filter 早已注册），新增 host=auth：kazumi://auth/<provider>。
/// 应用内浏览器用 url_launcher 的 inAppBrowserView（iOS
/// SFSafariViewController、Android Custom Tab），授权页跳 kazumi:// 时
/// 系统切回 App，app_links 把回调交给 [ProviderAuth.handleCallbackUri]。

class ProviderAuthException implements Exception {
  ProviderAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 一次 OAuth 换到的令牌。
class OAuthTokens {
  const OAuthTokens({
    required this.accessToken,
    this.refreshToken = '',
    this.expiresInSeconds = 0,
    this.extra = const {},
  });

  final String accessToken;
  final String refreshToken;
  final int expiresInSeconds;
  final Map<String, dynamic> extra;

  /// 过期时刻（毫秒）。0 表示未知/长期有效。
  int get expiresAtMs => expiresInSeconds > 0
      ? DateTime.now().millisecondsSinceEpoch + expiresInSeconds * 1000
      : 0;
}

/// 各服务商的 OAuth 应用配置（client_id / client_secret）。
///
/// 来源优先级：设置页里填的（client_id 存设置盒，secret 只进安全存储）
/// > 编译期 --dart-define。两者都没有时浏览器授权按钮会明确提示先注册，
/// 不会拿假 id 去撞官方接口。注册步骤见 docs/provider-auth.md。
class ProviderAuthConfig {
  ProviderAuthConfig._();

  static const Map<String, String> _envClientId = {
    'bangumi': String.fromEnvironment('LU_BANGUMI_CLIENT_ID'),
    'aliyun': String.fromEnvironment('LU_ALIYUN_CLIENT_ID'),
    'baidu': String.fromEnvironment('LU_BAIDU_CLIENT_ID'),
    'onedrive': String.fromEnvironment('LU_ONEDRIVE_CLIENT_ID'),
    'dropbox': String.fromEnvironment('LU_DROPBOX_CLIENT_ID'),
  };

  static const Map<String, String> _envClientSecret = {
    'bangumi': String.fromEnvironment('LU_BANGUMI_CLIENT_SECRET'),
    'aliyun': String.fromEnvironment('LU_ALIYUN_CLIENT_SECRET'),
    'baidu': String.fromEnvironment('LU_BAIDU_CLIENT_SECRET'),
  };

  /// 官方流程必须带 client_secret 的服务商（无 PKCE 公共客户端）。
  static const Set<String> secretRequired = {'bangumi', 'baidu'};

  /// 支持 PKCE、无 secret 也能走的服务商（填了 secret 则优先用 secret，
  /// 阿里带 secret 才能拿到 refresh_token）。
  static const Set<String> pkceProviders = {'aliyun', 'onedrive', 'dropbox'};

  static SettingKey<String> _clientIdKey(String provider) =>
      SettingKey<String>('oauth.$provider.clientId', '',
          group: provider == 'bangumi'
              ? SettingGroup.bangumi
              : SettingGroup.emby);

  static String clientId(String provider) {
    final saved = GStorage.getSetting(_clientIdKey(provider)).trim();
    if (saved.isNotEmpty) return saved;
    return (_envClientId[provider] ?? '').trim();
  }

  static Future<void> saveClientId(String provider, String value) =>
      GStorage.putSetting(_clientIdKey(provider), value.trim());

  static String _secretKey(String provider) =>
      SecretStore.oauthTokenKey(provider, 'config', 'clientSecret');

  /// secret 只从安全存储缓存 / dart-define 读，永不落 Hive 明文。
  static String clientSecret(String provider) {
    final saved = SecretStore.cached(_secretKey(provider)) ?? '';
    if (saved.isNotEmpty) return saved;
    return (_envClientSecret[provider] ?? '').trim();
  }

  static Future<void> saveClientSecret(String provider, String value) =>
      SecretStore.write(_secretKey(provider), value.trim());

  /// 配置是否齐到能发起浏览器授权；不齐返回给用户看的原因。
  static String? missingReason(String provider, String label) {
    if (clientId(provider).isEmpty) {
      return '$label 浏览器授权需要先注册开发者应用并填入 client_id'
          '（注册步骤见 docs/provider-auth.md），也可以继续用下方的高级方式。';
    }
    if (secretRequired.contains(provider) &&
        clientSecret(provider).isEmpty) {
      return '$label 官方 OAuth 必须带 client_secret，请把注册应用时拿到的 '
          'secret 一并填入（只存在本机安全存储）。';
    }
    return null;
  }
}

class ProviderAuth {
  ProviderAuth._();

  static const String callbackScheme = 'kazumi';
  static String redirectUri(String provider) =>
      '$callbackScheme://auth/$provider';

  static final Map<String, Completer<Uri>> _pending = {};

  /// app_links 收到 kazumi://auth/<provider> 时调用。
  /// 返回 true 表示有正在等待的授权流程接住了它。
  static bool handleCallbackUri(Uri uri) {
    if (uri.scheme != callbackScheme || uri.host != 'auth') return false;
    if (uri.pathSegments.isEmpty) return false;
    final provider = uri.pathSegments.first;
    final completer = _pending.remove(provider);
    if (completer == null || completer.isCompleted) {
      KazumiLogger().w('ProviderAuth: callback for $provider with no pending flow');
      return false;
    }
    completer.complete(uri);
    return true;
  }

  static bool isAuthCallback(Uri uri) =>
      uri.scheme == callbackScheme && uri.host == 'auth';

  /// 取消正在等待回调的流程（用户在 App 内点了取消）。
  static void cancelPending(String provider) {
    final completer = _pending.remove(provider);
    if (completer != null && !completer.isCompleted) {
      completer.completeError(ProviderAuthException('已取消授权'));
    }
  }

  static Future<Uri> _waitCallback(
    String provider, {
    Duration timeout = const Duration(minutes: 5),
  }) {
    cancelPending(provider);
    final completer = Completer<Uri>();
    _pending[provider] = completer;
    return completer.future.timeout(timeout, onTimeout: () {
      _pending.remove(provider);
      throw ProviderAuthException('授权超时，请重新发起');
    });
  }

  /// 应用内浏览器打开授权页。iOS 是 SFSafariViewController、Android 是
  /// Custom Tab，都算「在 app 里拉起浏览器」；桌面端没有应用内浏览器，
  /// 回退系统浏览器，回调 scheme 在桌面注册情况不一，超时会有提示。
  static Future<void> openBrowser(Uri url) async {
    final mobile = Platform.isIOS || Platform.isAndroid;
    var opened = false;
    try {
      opened = await launchUrl(
        url,
        mode: mobile
            ? LaunchMode.inAppBrowserView
            : LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      try {
        opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
    }
    if (!opened) throw ProviderAuthException('无法打开浏览器，请稍后重试');
  }

  static String randomToken([int bytes = 32]) {
    final random = Random.secure();
    return base64Url
        .encode([for (var i = 0; i < bytes; i++) random.nextInt(256)])
        .replaceAll('=', '');
  }

  static String pkceChallenge(String verifier) => base64Url
      .encode(sha256.convert(utf8.encode(verifier)).bytes)
      .replaceAll('=', '');

  static Dio _dio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        validateStatus: (code) => code != null && code < 500,
        headers: {'Accept': 'application/json'},
      ));

  // ---------------------------------------------------------- 通用 OAuth

  /// 授权端点与参数（各家官方文档核对结果，见 docs/provider-auth.md）。
  static Uri _authorizeUrl(
    String provider, {
    required String clientId,
    required String state,
    String? codeChallenge,
  }) {
    final redirect = redirectUri(provider);
    switch (provider) {
      case 'bangumi':
        return Uri.https('bgm.tv', '/oauth/authorize', {
          'client_id': clientId,
          'response_type': 'code',
          'redirect_uri': redirect,
          'state': state,
        });
      case 'aliyun':
        return Uri.https('www.alipan.com', '/o/oauth/authorize', {
          'client_id': clientId,
          'redirect_uri': redirect,
          'scope': 'user:base,file:all:read,file:all:write',
          'response_type': 'code',
          'state': state,
          if (codeChallenge != null) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
          },
        });
      case 'baidu':
        return Uri.https('openapi.baidu.com', '/oauth/2.0/authorize', {
          'response_type': 'code',
          'client_id': clientId,
          'redirect_uri': redirect,
          'scope': 'basic,netdisk',
          'state': state,
          'display': 'mobile',
        });
      case 'onedrive':
        return Uri.https(
            'login.microsoftonline.com', '/common/oauth2/v2.0/authorize', {
          'client_id': clientId,
          'response_type': 'code',
          'redirect_uri': redirect,
          'response_mode': 'query',
          'scope': 'offline_access User.Read Files.Read',
          'state': state,
          if (codeChallenge != null) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
          },
        });
      case 'dropbox':
        return Uri.https('www.dropbox.com', '/oauth2/authorize', {
          'client_id': clientId,
          'response_type': 'code',
          'redirect_uri': redirect,
          'token_access_type': 'offline',
          'state': state,
          if (codeChallenge != null) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
          },
        });
      default:
        throw ProviderAuthException('不支持的服务商：$provider');
    }
  }

  /// 发起浏览器 OAuth：打开官方授权页 → 等 kazumi://auth 回调 →
  /// 校验 state → 用 code 换 token。取消/超时/官方报错都抛
  /// [ProviderAuthException]，文案可直接展示。
  static Future<OAuthTokens> browserOAuth(
    String provider, {
    required String label,
  }) async {
    final missing = ProviderAuthConfig.missingReason(provider, label);
    if (missing != null) throw ProviderAuthException(missing);
    final clientId = ProviderAuthConfig.clientId(provider);
    final secret = ProviderAuthConfig.clientSecret(provider);
    // 有 secret 就走机密客户端（阿里这样才有 refresh_token）；
    // 没 secret 的 PKCE 家走 code_verifier。
    final usePkce =
        secret.isEmpty && ProviderAuthConfig.pkceProviders.contains(provider);
    final verifier = usePkce ? randomToken(48) : null;
    final state = randomToken(24);

    final callbackFuture = _waitCallback(provider);
    await openBrowser(_authorizeUrl(
      provider,
      clientId: clientId,
      state: state,
      codeChallenge: verifier == null ? null : pkceChallenge(verifier),
    ));
    final callback = await callbackFuture;
    final params = callback.queryParameters;
    final error = params['error'];
    if (error != null && error.isNotEmpty) {
      throw ProviderAuthException(
          '$label 授权未完成：${params['error_description'] ?? error}');
    }
    if (params['state'] != state) {
      throw ProviderAuthException('$label 授权校验失败（state 不匹配），请重试');
    }
    final code = params['code'] ?? '';
    if (code.isEmpty) {
      throw ProviderAuthException('$label 授权回调里没有 code，请重试');
    }
    return _exchangeCode(provider,
        code: code, clientId: clientId, secret: secret, verifier: verifier);
  }

  static Future<OAuthTokens> _exchangeCode(
    String provider, {
    required String code,
    required String clientId,
    required String secret,
    String? verifier,
  }) async {
    final redirect = redirectUri(provider);
    final dio = _dio();
    Response<dynamic> res;
    try {
      switch (provider) {
        case 'bangumi':
          res = await dio.post('https://bgm.tv/oauth/access_token', data: {
            'grant_type': 'authorization_code',
            'client_id': clientId,
            'client_secret': secret,
            'code': code,
            'redirect_uri': redirect,
          });
        case 'aliyun':
          res = await dio.post('https://openapi.alipan.com/oauth/access_token',
              data: {
                'client_id': clientId,
                if (secret.isNotEmpty) 'client_secret': secret,
                'grant_type': 'authorization_code',
                'code': code,
                if (verifier != null) 'code_verifier': verifier,
              });
        case 'baidu':
          res = await dio.get('https://openapi.baidu.com/oauth/2.0/token',
              queryParameters: {
                'grant_type': 'authorization_code',
                'code': code,
                'client_id': clientId,
                'client_secret': secret,
                'redirect_uri': redirect,
              });
        case 'onedrive':
          res = await dio.post(
            'https://login.microsoftonline.com/common/oauth2/v2.0/token',
            data: {
              'client_id': clientId,
              'scope': 'offline_access User.Read Files.Read',
              'code': code,
              'redirect_uri': redirect,
              'grant_type': 'authorization_code',
              if (verifier != null) 'code_verifier': verifier,
            },
            options: Options(
                contentType: Headers.formUrlEncodedContentType),
          );
        case 'dropbox':
          res = await dio.post('https://api.dropboxapi.com/oauth2/token',
              data: {
                'code': code,
                'grant_type': 'authorization_code',
                'client_id': clientId,
                'redirect_uri': redirect,
                if (verifier != null) 'code_verifier': verifier,
              },
              options: Options(
                  contentType: Headers.formUrlEncodedContentType));
        default:
          throw ProviderAuthException('不支持的服务商：$provider');
      }
    } on DioException catch (e) {
      throw ProviderAuthException('换取令牌失败：${e.message ?? e.type.name}');
    }
    return _parseTokens(provider, res);
  }

  static OAuthTokens _parseTokens(String provider, Response<dynamic> res) {
    final body = res.data;
    if (body is! Map || body['access_token'] == null) {
      final detail = body is Map
          ? (body['error_description'] ??
              body['error'] ??
              body['message'] ??
              res.statusCode)
          : res.statusCode;
      throw ProviderAuthException('换取令牌失败：$detail');
    }
    return OAuthTokens(
      accessToken: body['access_token'].toString(),
      refreshToken: body['refresh_token']?.toString() ?? '',
      expiresInSeconds: (body['expires_in'] as num?)?.toInt() ?? 0,
      extra: {
        if (body['scope'] != null) 'scope': body['scope'].toString(),
        if (body['account_id'] != null)
          'accountId': body['account_id'].toString(),
        if (body['uid'] != null) 'uid': body['uid'].toString(),
      },
    );
  }

  /// 用 refresh_token 换新 access_token。配置不齐/无 refresh 时返回 null，
  /// 调用方保持原 token 并提示重新授权，不静默吞掉账号。
  static Future<OAuthTokens?> refreshOAuth(
    String provider, {
    required String refreshToken,
  }) async {
    if (refreshToken.isEmpty) return null;
    final clientId = ProviderAuthConfig.clientId(provider);
    if (clientId.isEmpty) return null;
    final secret = ProviderAuthConfig.clientSecret(provider);
    if (ProviderAuthConfig.secretRequired.contains(provider) &&
        secret.isEmpty) {
      return null;
    }
    final dio = _dio();
    try {
      final Response<dynamic> res;
      switch (provider) {
        case 'bangumi':
          res = await dio.post('https://bgm.tv/oauth/access_token', data: {
            'grant_type': 'refresh_token',
            'client_id': clientId,
            'client_secret': secret,
            'refresh_token': refreshToken,
            'redirect_uri': redirectUri(provider),
          });
        case 'aliyun':
          if (secret.isEmpty) return null; // PKCE 模式官方不发 refresh
          res = await dio.post('https://openapi.alipan.com/oauth/access_token',
              data: {
                'client_id': clientId,
                'client_secret': secret,
                'grant_type': 'refresh_token',
                'refresh_token': refreshToken,
              });
        case 'baidu':
          res = await dio.get('https://openapi.baidu.com/oauth/2.0/token',
              queryParameters: {
                'grant_type': 'refresh_token',
                'refresh_token': refreshToken,
                'client_id': clientId,
                'client_secret': secret,
              });
        case 'onedrive':
          res = await dio.post(
            'https://login.microsoftonline.com/common/oauth2/v2.0/token',
            data: {
              'client_id': clientId,
              'scope': 'offline_access User.Read Files.Read',
              'refresh_token': refreshToken,
              'grant_type': 'refresh_token',
            },
            options:
                Options(contentType: Headers.formUrlEncodedContentType),
          );
        case 'dropbox':
          res = await dio.post('https://api.dropboxapi.com/oauth2/token',
              data: {
                'grant_type': 'refresh_token',
                'refresh_token': refreshToken,
                'client_id': clientId,
              },
              options:
                  Options(contentType: Headers.formUrlEncodedContentType));
        default:
          return null;
      }
      final tokens = _parseTokens(provider, res);
      // 有的家刷新不回新 refresh_token，沿用旧的。
      return OAuthTokens(
        accessToken: tokens.accessToken,
        refreshToken:
            tokens.refreshToken.isEmpty ? refreshToken : tokens.refreshToken,
        expiresInSeconds: tokens.expiresInSeconds,
        extra: tokens.extra,
      );
    } catch (e) {
      KazumiLogger().w('ProviderAuth: refresh $provider failed', error: e);
      return null;
    }
  }

  // ---------------------------------------------------------- Bangumi

  static String get _bangumiRefreshKey =>
      SecretStore.oauthTokenKey('bangumi', 'me', 'refreshToken');
  static String get _bangumiExpiryKey =>
      SecretStore.oauthTokenKey('bangumi', 'me', 'expiresAtMs');

  /// Bangumi 浏览器授权：换到 token 后写入既有设置项（已迁安全存储），
  /// refresh_token / 过期时刻单独存安全存储。返回 access_token，
  /// 调用方再走 BangumiSyncService.saveToken 验证用户名。
  static Future<String> bangumiBrowserLogin() async {
    final tokens = await browserOAuth('bangumi', label: 'Bangumi');
    await SecretStore.write(_bangumiRefreshKey, tokens.refreshToken);
    await SecretStore.write(
        _bangumiExpiryKey, tokens.expiresAtMs.toString());
    return tokens.accessToken;
  }

  /// Bangumi token 快过期时自动刷新（有 refresh_token 且配置齐时）。
  /// 返回是否刷新成功；失败保持原 token，由同步流程报错提示重连。
  static Future<bool> bangumiRefreshIfNeeded() async {
    final expiry =
        int.tryParse(SecretStore.cached(_bangumiExpiryKey) ?? '') ?? 0;
    if (expiry == 0) return false;
    if (DateTime.now().millisecondsSinceEpoch <
        expiry - const Duration(days: 1).inMilliseconds) {
      return false;
    }
    final refresh = SecretStore.cached(_bangumiRefreshKey) ??
        await SecretStore.read(_bangumiRefreshKey) ??
        '';
    final tokens =
        await refreshOAuth('bangumi', refreshToken: refresh);
    if (tokens == null) return false;
    await GStorage.putSetting(
        SettingsKeys.bangumiAccessToken, tokens.accessToken);
    await SecretStore.write(_bangumiRefreshKey, tokens.refreshToken);
    await SecretStore.write(
        _bangumiExpiryKey, tokens.expiresAtMs.toString());
    return true;
  }

  /// 退出 Bangumi：清 access/refresh token（官方无 revoke 接口，
  /// 本机删除即退出；也可在 bgm.tv 设置里撤销应用授权）。
  static Future<void> bangumiLogout() async {
    await GStorage.putSetting(SettingsKeys.bangumiAccessToken, '');
    await SecretStore.delete(_bangumiRefreshKey);
    await SecretStore.delete(_bangumiExpiryKey);
  }

  // ---------------------------------------------------------- 网盘账号

  /// 网盘浏览器授权 → 生成/更新 LuCloudAccount。
  /// 同 type + 同 user（或同 accountId）视为同一账号，更新令牌不重复建。
  static Future<LuCloudAccount> cloudBrowserLogin(
    String type, {
    required String label,
    LuCloudAccount? existing,
  }) async {
    final tokens =
        await browserOAuth(type, label: LuCloudDrive.labelOf(type));
    final user = await _cloudUserLabel(type, tokens);
    final extra = <String, dynamic>{
      ...?existing?.extraMap,
      ...tokens.extra,
      'auth': 'oauth',
      if (tokens.expiresAtMs > 0) 'expiresAtMs': tokens.expiresAtMs,
    };
    if (type == 'aliyun') {
      final driveId = await _aliyunDriveId(tokens.accessToken);
      if (driveId.isNotEmpty) extra['driveId'] = driveId;
    }
    final same = LuCloudStore.instance.accounts.where((a) =>
        a.type == type &&
        user.isNotEmpty &&
        (a.user == user ||
            (tokens.extra['accountId'] != null &&
                a.extraMap['accountId'] == tokens.extra['accountId'])));
    final account = LuCloudAccount(
      id: existing?.id ??
          (same.isNotEmpty
              ? same.first.id
              : LuCloudDrive.accountId(type)),
      type: type,
      label: label.isEmpty ? LuCloudDrive.labelOf(type) : label,
      user: user,
      token: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      extra: jsonEncode(extra),
      addedAt: existing?.addedAt ??
          (same.isNotEmpty
              ? same.first.addedAt
              : DateTime.now().millisecondsSinceEpoch),
    );
    await LuCloudStore.instance.save(account);
    return account;
  }

  static Future<String> _cloudUserLabel(
      String type, OAuthTokens tokens) async {
    try {
      final dio = _dio();
      switch (type) {
        case 'onedrive':
          final res = await dio.get('https://graph.microsoft.com/v1.0/me',
              options: Options(headers: {
                'Authorization': 'Bearer ${tokens.accessToken}'
              }));
          final body = res.data;
          if (body is Map) {
            return (body['userPrincipalName'] ??
                    body['mail'] ??
                    body['displayName'] ??
                    '')
                .toString();
          }
        case 'dropbox':
          final res = await dio.post(
              'https://api.dropboxapi.com/2/users/get_current_account',
              options: Options(headers: {
                'Authorization': 'Bearer ${tokens.accessToken}',
                'Content-Type': 'application/json',
              }));
          final body = res.data;
          if (body is Map) {
            final name = body['name'];
            return (body['email'] ??
                    (name is Map ? name['display_name'] : null) ??
                    body['account_id'] ??
                    '')
                .toString();
          }
        case 'aliyun':
          final res = await dio.post(
              'https://openapi.alipan.com/oauth/users/info',
              data: const {},
              options: Options(headers: {
                'Authorization': 'Bearer ${tokens.accessToken}',
                'Content-Type': 'application/json',
              }));
          final body = res.data;
          if (body is Map) {
            return (body['nick_name'] ?? body['name'] ?? body['id'] ?? '')
                .toString();
          }
        case 'baidu':
          final res = await dio.get(
              'https://pan.baidu.com/rest/2.0/xpan/nas',
              queryParameters: {
                'method': 'uinfo',
                'access_token': tokens.accessToken,
              });
          final body = res.data;
          if (body is Map) {
            return (body['baidu_name'] ?? body['uk'] ?? '').toString();
          }
      }
    } catch (_) {
      // 拿不到用户名不阻断登录，账号照样可用。
    }
    return tokens.extra['accountId']?.toString() ?? '';
  }

  static Future<String> _aliyunDriveId(String accessToken) async {
    try {
      final res = await _dio().post(
        'https://openapi.alipan.com/adrive/v1.0/user/getDriveInfo',
        data: const {},
        options: Options(headers: {
          'Authorization': 'Bearer $accessToken',
          'Content-Type': 'application/json',
        }),
      );
      final body = res.data;
      if (body is Map) {
        return (body['default_drive_id'] ??
                body['resource_drive_id'] ??
                body['backup_drive_id'] ??
                '')
            .toString();
      }
    } catch (_) {}
    return '';
  }

  /// 网盘 token 过期前刷新并回写账号；刷不动返回原账号，
  /// 由列目录的报错提示用户重新授权。
  static Future<LuCloudAccount> cloudRefreshIfNeeded(
      LuCloudAccount account) async {
    if (!ProviderAuthConfig.pkceProviders.contains(account.type) &&
        account.type != 'baidu') {
      return account;
    }
    final expiry = (account.extraMap['expiresAtMs'] as num?)?.toInt() ?? 0;
    if (expiry == 0 ||
        DateTime.now().millisecondsSinceEpoch <
            expiry - const Duration(minutes: 5).inMilliseconds) {
      return account;
    }
    final tokens = await refreshOAuth(account.type,
        refreshToken: account.refreshToken);
    if (tokens == null) return account;
    final extra = <String, dynamic>{
      ...account.extraMap,
      if (tokens.expiresAtMs > 0) 'expiresAtMs': tokens.expiresAtMs,
    };
    final updated = LuCloudAccount(
      id: account.id,
      type: account.type,
      label: account.label,
      user: account.user,
      token: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      extra: jsonEncode(extra),
      addedAt: account.addedAt,
    );
    await LuCloudStore.instance.save(updated);
    return updated;
  }
}
