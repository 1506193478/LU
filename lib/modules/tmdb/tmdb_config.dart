import 'dart:convert';

/// TMDB 连接配置：内置默认值 + 用户自定义覆盖。
///
/// 内置了一套可直接用的配置（接口地址、API 代理、图片代理与
/// 应用默认 API Key），发现页开箱即用；设置里四项都可自定义，
/// 留空即回落内置值。自定义 Key 存在安全存储，内置 Key 不在
/// 界面任何地方展示。
///
/// 代理语义：
/// - API 请求：填了 API 代理时走「代理地址 + 接口地址的路径」
///   （内置即 https://api.tmdb.org + /3）；代理填 `-` 表示关闭
///   代理、直连接口地址。
/// - 图片：海报/背景/logo/头像统一拼「图片代理地址/尺寸/路径」
///   （内置 https://images.tmdb.org/t/p）。
class TmdbConfig {
  const TmdbConfig({
    this.customApiKey = '',
    this.customApiBaseUrl = '',
    this.customApiProxyUrl = '',
    this.customImageProxyUrl = '',
  });

  /// 用户自填的凭据（v3 Key 或 v4 Token），空 = 用内置 Key。
  final String customApiKey;

  /// 用户自填的接口地址，空 = [defaultApiBaseUrl]。
  final String customApiBaseUrl;

  /// 用户自填的 API 代理地址，空 = [defaultApiProxyUrl]，
  /// `-` = 关闭代理直连。
  final String customApiProxyUrl;

  /// 用户自填的图片代理地址，空 = [defaultImageProxyUrl]。
  final String customImageProxyUrl;

  static const String defaultApiBaseUrl = 'https://api.themoviedb.org/3';
  static const String defaultApiProxyUrl = 'https://api.tmdb.org';
  static const String defaultImageProxyUrl = 'https://images.tmdb.org/t/p';

  /// 关闭代理的标记值（设置里填 `-`）。
  static const String proxyDisabledMark = '-';

  /// 当前生效配置。由 TmdbClient 从设置读出后写入，模型层拼
  /// 图片 URL 时读这里，避免模型反向依赖存储层。默认即内置值。
  static TmdbConfig current = const TmdbConfig();

  /// 应用内置默认 Key。分段倒序编码存放，避免明文出现在源码里；
  /// 这只是防随手 grep，不是加密——真正的凭据保护靠用户自填
  /// Key 走安全存储。界面上永不展示此值。
  static String get _builtInApiKey {
    const chunks = [
      'NGNjMDNiN2U=',
      'NDk4Mzg1ZmM=',
      'OGIyMGM1MjA=',
      'MWVkYzcwNTc=',
    ];
    final joined = chunks.map((c) => utf8.decode(base64Decode(c))).join();
    return joined.split('').reversed.join();
  }

  bool get usesBuiltInKey => customApiKey.trim().isEmpty;

  /// 实际使用的凭据：自填优先，留空用内置。
  String get apiKey => usesBuiltInKey ? _builtInApiKey : customApiKey.trim();

  bool get isBearerToken => apiKey.split('.').length == 3;

  /// 接口地址（自定义无效时回落内置）。
  String get apiBaseUrl => normalizeUrl(customApiBaseUrl) ?? defaultApiBaseUrl;

  /// API 代理地址；用户填 `-` 关闭时为 null（直连接口地址），
  /// 自定义无效时回落内置代理。
  String? get apiProxyUrl {
    final raw = customApiProxyUrl.trim();
    if (raw == proxyDisabledMark) return null;
    return normalizeUrl(raw) ?? defaultApiProxyUrl;
  }

  /// 图片代理地址（自定义无效时回落内置）。
  String get imageProxyUrl =>
      normalizeUrl(customImageProxyUrl) ?? defaultImageProxyUrl;

  /// 实际请求基地址：有代理走「代理 + 接口路径」，无代理直连。
  /// 代理本身已带接口路径（如填了 https://api.tmdb.org/3）时
  /// 不重复拼接。
  String get requestBaseUrl {
    final proxy = apiProxyUrl;
    if (proxy == null) return apiBaseUrl;
    final apiPath = Uri.parse(apiBaseUrl).path; // 内置为 /3
    if (apiPath.isEmpty || apiPath == '/') return proxy;
    if (Uri.parse(proxy).path.endsWith(apiPath)) return proxy;
    return '$proxy$apiPath';
  }

  /// 拼图片 URL：`图片代理/尺寸/相对路径`。path 已是完整
  /// http(s) URL 时走 [rewriteImageUrl] 按当前代理改写。
  String? imageUrl(String? path, {String size = 'w342'}) {
    if (path == null || path.isEmpty) return null;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return rewriteImageUrl(path);
    }
    final suffix = path.startsWith('/') ? path : '/$path';
    return '$imageProxyUrl/$size$suffix';
  }

  /// 把已存下来的 TMDB 图片完整 URL（想看票根里存的）改写到
  /// 当前图片代理；非 TMDB 图片（Emby/Bangumi 等）原样返回。
  String? rewriteImageUrl(String? url) {
    if (url == null || url.isEmpty) return url;
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    const tmdbImageHosts = {'image.tmdb.org', 'images.tmdb.org'};
    if (!tmdbImageHosts.contains(uri.host)) return url;
    // 形如 /t/p/w342/abc.jpg，去掉 /t/p 前缀后拼当前代理。
    var rest = uri.path;
    if (rest.startsWith('/t/p/')) rest = rest.substring(4);
    return '$imageProxyUrl$rest';
  }

  /// 配置指纹：变化时客户端清缓存，避免新旧配置混用响应。
  String get fingerprint =>
      '$requestBaseUrl|$imageProxyUrl|${usesBuiltInKey ? 'builtin' : 'custom'}';

  /// 校验并规范化用户填的地址：去空白与尾部斜杠，只接受
  /// http/https 且带主机名；无效返回 null（调用方回落内置）。
  static String? normalizeUrl(String? value) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    var normalized = raw;
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  /// 设置里填的地址是否有效（空与 `-` 视为有效，分别表示
  /// 用内置与关闭代理）。
  static bool isValidCustomUrl(String value, {bool allowDisable = false}) {
    final raw = value.trim();
    if (raw.isEmpty) return true;
    if (allowDisable && raw == proxyDisabledMark) return true;
    return normalizeUrl(raw) != null;
  }
}
