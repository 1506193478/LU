import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:XL/modules/tmdb/tmdb_config.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/storage.dart';

/// 历史异常：内置 Key 上线后 TMDB 开箱即用，正常不会再抛；
/// 保留类型兼容旧 UI 的捕获分支。
class TmdbNotConfiguredException implements Exception {
  const TmdbNotConfiguredException();

  @override
  String toString() => 'TMDB 尚未配置';
}

class TmdbApiException implements Exception {
  const TmdbApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// TMDB v3 客户端（zh-CN）。
///
/// 连接配置见 [TmdbConfig]：接口地址 / API 代理 / 图片代理 /
/// API Key 都有内置默认值，Emby 设置枢纽「发现与 TMDB」区可
/// 自定义覆盖，留空回落内置。自定义凭据存安全存储：
/// - 32 位十六进制 = v3 API Key，走 `api_key` 查询参数；
/// - JWT 形态（含两个 `.`）= v4 Read Access Token，走 Bearer 头。
///
/// 缓存两层：内存 Map + 设置盒 JSON（key 带 TTL 时间戳）。
/// 趋势/发现 6 小时、详情 24 小时、类型表 7 天、搜索不落盘
/// （只内存 10 分钟）。缓存坏了就当没缓存，绝不挡请求。
class TmdbClient {
  TmdbClient._();

  static final TmdbClient instance = TmdbClient._();

  static const _cacheKey = SettingKey<String>(
    'tmdbResponseCache',
    '{}',
    group: SettingGroup.misc,
  );

  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: TmdbConfig.defaultApiProxyUrl,
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      headers: {'Accept': 'application/json'},
    ),
  );

  final Map<String, ({DateTime at, Map<String, dynamic> body})> _memory = {};
  Map<String, dynamic>? _diskCache;

  /// 当前生效配置：从设置读自定义值（旧版本填的 Key 即自定义
  /// 覆盖），并同步给模型层拼图片 URL 用。
  TmdbConfig get config {
    final resolved = TmdbConfig(
      customApiKey: GStorage.getSetting(SettingsKeys.tmdbApiKey),
      customApiBaseUrl: GStorage.getSetting(SettingsKeys.tmdbApiBaseUrl),
      customApiProxyUrl: GStorage.getSetting(SettingsKeys.tmdbApiProxyUrl),
      customImageProxyUrl: GStorage.getSetting(SettingsKeys.tmdbImageProxyUrl),
    );
    TmdbConfig.current = resolved;
    return resolved;
  }

  /// 用户自填的凭据（空 = 正在用内置 Key，界面只展示这一项）。
  String get customApiKey =>
      GStorage.getSetting(SettingsKeys.tmdbApiKey).trim();

  /// 内置 Key 保证开箱即用，恒为 true；保留给旧 UI 分支。
  /// 顺带把当前配置同步给模型层（图片代理）。
  bool get isConfigured {
    config;
    return true;
  }

  Future<void> saveApiKey(String value) => saveConfig(apiKey: value);

  /// 保存自定义配置：任一参数传 null 表示不改，传空字符串表示
  /// 清除自定义、回落内置。配置变化时清响应缓存。
  Future<void> saveConfig({
    String? apiKey,
    String? apiBaseUrl,
    String? apiProxyUrl,
    String? imageProxyUrl,
  }) async {
    final before = config.fingerprint;
    if (apiKey != null) {
      await GStorage.putSetting(SettingsKeys.tmdbApiKey, apiKey.trim());
    }
    if (apiBaseUrl != null) {
      await GStorage.putSetting(SettingsKeys.tmdbApiBaseUrl, apiBaseUrl.trim());
    }
    if (apiProxyUrl != null) {
      await GStorage.putSetting(
        SettingsKeys.tmdbApiProxyUrl,
        apiProxyUrl.trim(),
      );
    }
    if (imageProxyUrl != null) {
      await GStorage.putSetting(
        SettingsKeys.tmdbImageProxyUrl,
        imageProxyUrl.trim(),
      );
    }
    if (config.fingerprint != before) clearCache();
    _memory.clear();
  }

  /// 用给定（或当前）配置探活 /configuration，不走缓存、
  /// 不回显凭据。返回 null 表示成功，否则是失败原因文案。
  Future<String?> testConnection([TmdbConfig? override]) async {
    final cfg = override ?? config;
    try {
      final response = await _dio.get<dynamic>(
        '${cfg.requestBaseUrl}/configuration',
        queryParameters: {if (!cfg.isBearerToken) 'api_key': cfg.apiKey},
        options: Options(
          headers: {
            if (cfg.isBearerToken) 'Authorization': 'Bearer ${cfg.apiKey}',
          },
        ),
      );
      return response.data is Map ? null : 'TMDB 返回了无法识别的数据';
    } on DioException catch (e) {
      return switch (e.response?.statusCode) {
        401 => '凭据无效，请检查 API Key',
        429 => '请求太频繁，稍后再试',
        _ => '连接失败，请检查接口/代理地址与网络',
      };
    } catch (_) {
      return '连接失败，请检查接口/代理地址与网络';
    }
  }

  // ---------------------------------------------------------- 缓存

  Map<String, dynamic> _loadDiskCache() {
    if (_diskCache != null) return _diskCache!;
    try {
      final decoded = jsonDecode(GStorage.getSetting(_cacheKey));
      _diskCache = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      _diskCache = <String, dynamic>{};
    }
    return _diskCache!;
  }

  Map<String, dynamic>? _cached(String key, Duration ttl) {
    final now = DateTime.now();
    final mem = _memory[key];
    if (mem != null && now.difference(mem.at) < ttl) return mem.body;
    final disk = _loadDiskCache()[key];
    if (disk is Map) {
      final at = (disk['at'] as num?)?.toInt() ?? 0;
      final body = disk['body'];
      if (body is Map && now.millisecondsSinceEpoch - at < ttl.inMilliseconds) {
        final parsed = Map<String, dynamic>.from(body);
        _memory[key] = (
          at: DateTime.fromMillisecondsSinceEpoch(at),
          body: parsed,
        );
        return parsed;
      }
    }
    return null;
  }

  void _storeCache(
    String key,
    Map<String, dynamic> body, {
    required bool persist,
  }) {
    _memory[key] = (at: DateTime.now(), body: body);
    if (!persist) return;
    try {
      final disk = _loadDiskCache();
      disk[key] = {'at': DateTime.now().millisecondsSinceEpoch, 'body': body};
      // 防止缓存无限膨胀：超过 60 条丢最旧的。
      if (disk.length > 60) {
        final entries = disk.entries.toList()
          ..sort((a, b) {
            final atA =
                (a.value is Map ? (a.value as Map)['at'] : 0) as num? ?? 0;
            final atB =
                (b.value is Map ? (b.value as Map)['at'] : 0) as num? ?? 0;
            return atA.compareTo(atB);
          });
        for (final e in entries.take(disk.length - 60)) {
          disk.remove(e.key);
        }
      }
      GStorage.putSetting(_cacheKey, jsonEncode(disk));
    } catch (e) {
      KazumiLogger().w('TMDB: cache write failed', error: e);
    }
  }

  void clearCache() {
    _memory.clear();
    _diskCache = <String, dynamic>{};
    GStorage.putSetting(_cacheKey, '{}');
  }

  // ---------------------------------------------------------- 请求

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String> query = const {},
    Duration ttl = const Duration(hours: 6),
    bool persistCache = true,
    bool forceRefresh = false,
  }) async {
    final cfg = config;
    final cacheKey =
        '${cfg.fingerprint}$path?${(query.entries.toList()..sort((a, b) => a.key.compareTo(b.key))).map((e) => '${e.key}=${e.value}').join('&')}';
    if (!forceRefresh) {
      final hit = _cached(cacheKey, ttl);
      if (hit != null) return hit;
    }
    try {
      final response = await _dio.get<dynamic>(
        '${cfg.requestBaseUrl}$path',
        queryParameters: {
          'language': 'zh-CN',
          ...query,
          if (!cfg.isBearerToken) 'api_key': cfg.apiKey,
        },
        options: Options(
          headers: {
            if (cfg.isBearerToken) 'Authorization': 'Bearer ${cfg.apiKey}',
          },
        ),
      );
      final data = response.data;
      if (data is! Map) {
        throw const TmdbApiException('TMDB 返回了无法识别的数据');
      }
      final body = Map<String, dynamic>.from(data);
      _storeCache(cacheKey, body, persist: persistCache);
      return body;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final serverMessage = e.response?.data is Map
          ? (e.response!.data as Map)['status_message']?.toString()
          : null;
      throw TmdbApiException(switch (status) {
        401 =>
          cfg.usesBuiltInKey
              ? 'TMDB 内置凭据失效，可在 Emby 设置「发现与 TMDB」填写自己的 API Key'
              : 'TMDB 凭据无效，请检查 API Key 是否填对',
        404 => 'TMDB 上找不到这条内容',
        429 => 'TMDB 请求太频繁，稍后再试',
        _ => serverMessage ?? 'TMDB 请求失败，请检查网络',
      }, statusCode: status);
    }
  }

  List<TmdbItem> _itemsOf(
    Map<String, dynamic> body, {
    TmdbMediaType? fallbackType,
  }) {
    final results = body['results'];
    if (results is! List) return const [];
    return [
      for (final e in results)
        if (e is Map && e['media_type'] != 'person')
          TmdbItem.fromJson(
            Map<String, dynamic>.from(e),
            fallbackType: fallbackType,
          ),
    ].where((e) => e.id > 0 && e.title.isNotEmpty).toList();
  }

  // ---------------------------------------------------------- 接口

  /// 今日趋势（电影+剧集混合）。[window] 可传 `week`。
  Future<List<TmdbItem>> trending({
    String window = 'day',
    bool forceRefresh = false,
  }) async {
    final body = await _get(
      '/trending/all/$window',
      forceRefresh: forceRefresh,
    );
    return _itemsOf(body);
  }

  Future<List<TmdbItem>> popular(
    TmdbMediaType type, {
    int page = 1,
    bool forceRefresh = false,
  }) async {
    final body = await _get(
      '/${type.path}/popular',
      query: {'page': '$page'},
      forceRefresh: forceRefresh,
    );
    return _itemsOf(body, fallbackType: type);
  }

  Future<List<TmdbItem>> upcoming({bool forceRefresh = false}) async {
    final body = await _get('/movie/upcoming', forceRefresh: forceRefresh);
    return _itemsOf(body, fallbackType: TmdbMediaType.movie);
  }

  Future<List<TmdbItem>> topRated(
    TmdbMediaType type, {
    bool forceRefresh = false,
  }) async {
    final body = await _get(
      '/${type.path}/top_rated',
      forceRefresh: forceRefresh,
    );
    return _itemsOf(body, fallbackType: type);
  }

  Future<List<TmdbItem>> discover(
    TmdbDiscoverFilter filter, {
    int page = 1,
    bool forceRefresh = false,
  }) async {
    final body = await _get(
      '/discover/${filter.mediaType.path}',
      query: {...filter.toQuery(), 'page': '$page'},
      forceRefresh: forceRefresh,
    );
    return _itemsOf(body, fallbackType: filter.mediaType);
  }

  /// 为你推荐的粗版：按库内高频类型拉 discover，排除已在库的由调用方做。
  Future<List<TmdbItem>> discoverByGenres(
    TmdbMediaType type,
    List<int> genreIds, {
    bool forceRefresh = false,
  }) async {
    if (genreIds.isEmpty) return popular(type, forceRefresh: forceRefresh);
    final body = await _get(
      '/discover/${type.path}',
      query: {
        'with_genres': genreIds.take(3).join('|'),
        'sort_by': 'popularity.desc',
        'vote_count.gte': '50',
        'include_adult': 'false',
      },
      forceRefresh: forceRefresh,
    );
    return _itemsOf(body, fallbackType: type);
  }

  Future<List<TmdbItem>> search(
    String query, {
    TmdbMediaType? type,
    bool forceRefresh = false,
  }) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return const [];
    final body = await _get(
      type == null ? '/search/multi' : '/search/${type.path}',
      query: {'query': keyword, 'include_adult': 'false'},
      ttl: const Duration(minutes: 10),
      persistCache: false,
      forceRefresh: forceRefresh,
    );
    return _itemsOf(body, fallbackType: type);
  }

  Future<List<TmdbGenre>> genres(TmdbMediaType type) async {
    final body = await _get(
      '/genre/${type.path}/list',
      ttl: const Duration(days: 7),
    );
    final genres = body['genres'];
    if (genres is! List) return const [];
    return [
      for (final g in genres)
        if (g is Map) TmdbGenre.fromJson(Map<String, dynamic>.from(g)),
    ].where((g) => g.id > 0 && g.name.isNotEmpty).toList();
  }

  /// 详情一次带齐演员/相似/预告/logo，避免详情页发四次请求。
  Future<TmdbDetail> detail(
    TmdbMediaType type,
    int id, {
    bool forceRefresh = false,
  }) async {
    final body = await _get(
      '/${type.path}/$id',
      query: const {
        'append_to_response': 'credits,similar,videos,images',
        'include_image_language': 'zh,en,null',
        'include_video_language': 'zh,en',
      },
      ttl: const Duration(hours: 24),
      forceRefresh: forceRefresh,
    );
    return TmdbDetail.fromJson(body, mediaType: type);
  }

  /// 某季全部集（含 air_date，日历与详情选集用）。
  Future<List<TmdbEpisode>> seasonEpisodes(
    int tvId,
    int seasonNumber, {
    bool forceRefresh = false,
  }) async {
    final body = await _get(
      '/tv/$tvId/season/$seasonNumber',
      ttl: const Duration(hours: 12),
      forceRefresh: forceRefresh,
    );
    final episodes = body['episodes'];
    if (episodes is! List) return const [];
    return [
      for (final e in episodes)
        if (e is Map) TmdbEpisode.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// 按标题在 TMDB 反查（Emby 条目没刮到 Tmdb id 时日历用）。
  Future<TmdbItem?> findByTitle(
    String title, {
    TmdbMediaType type = TmdbMediaType.tv,
    int? year,
  }) async {
    final results = await search(title, type: type);
    if (results.isEmpty) return null;
    for (final item in results) {
      if (year == null || item.year == null || (item.year! - year).abs() <= 1) {
        return item;
      }
    }
    return results.first;
  }
}
