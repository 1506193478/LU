import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/request/core/dio_factory.dart';
import 'package:XL/request/core/network_config.dart';
import 'package:XL/services/logging/logger.dart';

/// Emby 接口返回的错误，已经翻成人话。
class EmbyApiException implements Exception {
  const EmbyApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'EmbyApiException($statusCode): $message';
}

/// 登录成功后服务端给的东西。
class EmbyAuthResult {
  const EmbyAuthResult({
    required this.accessToken,
    required this.userId,
    required this.userName,
    required this.serverName,
  });

  final String accessToken;
  final String userId;
  final String userName;
  final String serverName;
}

/// 起播前探针的结果。
///
/// 存在的意义：以前地址拼错时，播放器只是"打不开"，用户看到黑屏完全不知道
/// 发生了什么。现在把服务端那句 `Value cannot be null. (Parameter 'mediaSource')`
/// 原样带出来，至少能一眼看出是参数问题还是服务器问题。
class EmbyStreamProbe {
  const EmbyStreamProbe.ok() : isOk = true, statusCode = 200, message = '';

  const EmbyStreamProbe.failed({
    required this.statusCode,
    required this.message,
  }) : isOk = false;

  final bool isOk;
  final int? statusCode;
  final String message;

  /// 给用户看的错误说明。
  String get userMessage {
    final status = statusCode;
    if (message.contains('ffmpeg')) {
      return '服务器转码失败（ffmpeg 起不来），请在服务端重启 Emby，或改用直连播放';
    }
    if (status == 401 || status == 403) {
      return 'Emby 拒绝访问，请在服务器设置里重新登录';
    }
    if (status == 404) {
      return '服务器上找不到这个文件，可能已被删除或移动';
    }
    if (status == 400) {
      return message.isEmpty ? '播放地址被服务器拒绝' : '播放地址被服务器拒绝：$message';
    }
    if (status != null) {
      return message.isEmpty
          ? '服务器返回 HTTP $status'
          : '服务器返回 HTTP $status：$message';
    }
    return message.isEmpty ? '连不上服务器' : message;
  }
}

/// Emby / Jellyfin 的 HTTP 客户端。
///
/// 两者 API 基本同源，差异只在认证头：Emby 认 `X-Emby-Authorization`，
/// Jellyfin 认 `Authorization`。这里两个头都发同一份 MediaBrowser 串，
/// 谁认哪个都能过，不需要用户先选"我这是 Emby 还是 Jellyfin"。
///
/// 所有请求都用完整 URL 而不是 dio 的 baseUrl：Emby 允许装在子路径下
/// （`http://host/emby`），baseUrl 拼相对路径时容易被 `Uri.resolve` 的
/// 语义吃掉子路径，手拼反而更稳。
class EmbyClient {
  EmbyClient({
    required String serverUrl,
    List<String> backupUrls = const <String>[],
    this.accessToken,
    this.allowBadCertificate = false,
    String? deviceId,
  }) : _mainUrl = serverUrl,
       _backups = List<String>.unmodifiable(
         backupUrls.where((url) => url.trim().isNotEmpty),
       ),
       _activeUrl = serverUrl,
       _deviceId = deviceId ?? 'lu-emby-client' {
    final base = NetworkConfig.fromSettings(
      // 8 秒太紧了。实测对一台海外机器，冷启动后第一个 TLS 握手（DNS + TCP +
      // 完整握手）能跑到 10 秒以上，8 秒会把「只是慢」直接判成「连不上」。
      connectTimeout: const Duration(seconds: 20),
      // 取剧集列表时服务端可能要先扫库，给宽一点。
      receiveTimeout: const Duration(seconds: 30),
    );
    _dio = DioFactory.createForConfig(
      base.copyWith(
        // 代理开着时 NetworkConfig 自己会放行证书，这里不要覆盖掉。
        allowBadCertificates: allowBadCertificate || base.allowBadCertificates,
        // Emby 请求会带 Token，别把完整 URL 和头打进日志。
        enableLog: false,
      ),
    );
  }

  /// 主线路地址（用户在表单里填的那个）。
  final String _mainUrl;

  /// 备用线路，按用户在「备用线路」页里的排列顺序。
  final List<String> _backups;

  /// 当前正在用的线路。
  ///
  /// 一开始是主线路；某次请求发现它连不上，就会换成备用线路并**留在这里**，
  /// 后面的请求直接从能用的那条开始，不用每次都先等主线路超时。
  String _activeUrl;

  final String? accessToken;

  /// 允许自签证书。dio 与 mpv 必须一致：只放行 dio 时能登录不能播。
  final bool allowBadCertificate;
  final String _deviceId;

  String get deviceId => _deviceId;

  /// 服务端是不是 Jellyfin（清单名 main.m3u8）。从 PlaybackInfo 的
  /// TranscodingUrl 形态学到，学到之前按 Emby 的 master.m3u8 拼。
  bool _isJellyfin = false;
  bool get isJellyfin => _isJellyfin;
  late final Dio _dio;

  /// 当前生效的基址。图片、直链、HLS 地址都按它拼，所以切线路之后
  /// 海报和播放地址会一起跟着换。
  String get serverUrl => _activeUrl;

  /// 主线路基址。
  String get mainUrl => _mainUrl;

  /// 现在是不是跑在备用线路上（界面上可以据此提示用户）。
  bool get usingBackupLine => _activeUrl != _mainUrl;

  /// 播放起播失败时切到下一条线路，成功返回 true。
  /// 切完记住，后续请求和播放都从新线路走。
  /// 本轮起播已经试过且失败的线路。换线只往没试过的走，
  /// 绝不切回刚失败的那条（旧逻辑 lines[1] 常是死主线）。
  final Set<String> _triedLines = {};

  bool rotateLine() {
    final lines = _lines;
    if (lines.length < 2) return false;
    _triedLines.add(_activeUrl);
    for (final next in lines) {
      if (_triedLines.contains(next)) continue;
      _activeUrl = next;
      KazumiLogger().i('Emby: 播放失败切换线路 → $next');
      return true;
    }
    return false;
  }

  /// 新一轮起播（用户主动点播/换集）时清掉失败记录，线路重新可试。
  void resetLineRotation() => _triedLines.clear();

  /// 还有没试过的线路吗（回退链决策用）。
  bool get hasUntriedLine =>
      _lines.any((l) => l != _activeUrl && !_triedLines.contains(l));

  /// 要尝试的线路顺序：当前生效的排第一，然后主线路，最后按配置顺序的备用。
  List<String> get _lines {
    final list = <String>[];
    void add(String url) {
      if (url.isNotEmpty && !list.contains(url)) list.add(url);
    }

    add(_activeUrl);
    add(_mainUrl);
    for (final url in _backups) {
      add(url);
    }
    return list;
  }

  static const String _clientVersion = '1.0.0';

  void close() => _dio.close(force: true);

  /// 发请求，连不上就自动换下一条线路。
  ///
  /// 只对「连不上」换线路：4xx / 5xx 说明线路是通的、服务端在回话，换一条
  /// 也一样，直接抛给上层。全部线路都连不上时抛最后一次的错误。
  Future<Response<dynamic>> _send(
    Future<Response<dynamic>> Function(String baseUrl) build,
  ) async {
    DioException? last;
    for (final baseUrl in _lines) {
      try {
        final response = await build(baseUrl);
        if (baseUrl != _activeUrl) {
          _activeUrl = baseUrl;
          KazumiLogger().i('Emby: 线路切换 → $baseUrl');
        }
        _triedLines.remove(baseUrl);
        return response;
      } on DioException catch (e) {
        if (!_isLineDown(e)) rethrow;
        last = e;
        KazumiLogger().w('Emby: 线路 $baseUrl 连不上，试下一条', error: e);
      }
    }
    throw last!;
  }

  /// 这个错误算不算「线路本身不通」。
  ///
  /// 超时只认 connectTimeout：receiveTimeout 是服务器接了连接但回得慢，
  /// 换个地址通常也没用，反而把用户的等待时间翻倍。
  bool _isLineDown(DioException e) {
    // 反代网关错误（502/503/504）说明这条线路的后端不通，换线有意义；
    // 401/403/404 是账号/资源问题，换线也一样，不换。
    final status = e.response?.statusCode;
    if (status == 502 || status == 503 || status == 504) return true;
    return switch (e.type) {
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.unknown => true,
      _ => false,
    };
  }

  /// MediaBrowser 认证串，Emby / Jellyfin 通用格式。
  String _authorizationValue({String? token}) {
    final parts = <String>[
      'MediaBrowser Client="LU"',
      'Device="${_deviceLabel()}"',
      'DeviceId="$_deviceId"',
      'Version="$_clientVersion"',
      if (token != null && token.isNotEmpty) 'Token="$token"',
    ];
    return parts.join(', ');
  }

  String _deviceLabel() {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    if (Platform.isIOS) return 'iOS';
    return 'Unknown';
  }

  String get userAgent => 'LU/$_clientVersion (${_deviceLabel()})';

  Map<String, String> get _authHeaders {
    final value = _authorizationValue(token: accessToken);
    return {
      'X-Emby-Authorization': value,
      'Authorization': value,
      'Accept': 'application/json',
      'User-Agent': userAgent,
    };
  }

  /// mpv 起播请求头：与 dio 同一套完整身份（Client/Device/DeviceId/
  /// Version/Token）+ UA + Referer。旧版只有 Token，卖家 WAF/会话绑定
  /// 会造成「API 通、播放 401/403」。
  Map<String, String> get playbackHeaders {
    final value = _authorizationValue(token: accessToken);
    return {
      if (accessToken != null && accessToken!.isNotEmpty)
        'X-Emby-Token': accessToken!,
      'X-Emby-Authorization': value,
      'Authorization': value,
      'User-Agent': userAgent,
      'Referer': serverUrl.endsWith('/') ? serverUrl : '$serverUrl/',
    };
  }

  /// 把 Token 同时塞进查询串。反向代理经常把自定义头吃掉，`api_key`
  /// 是 Emby 和 Jellyfin 都认的兜底方式。
  Map<String, dynamic> _query(Map<String, dynamic> extra) => {
    ...extra,
    if (accessToken != null && accessToken!.isNotEmpty) 'api_key': accessToken,
  };

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, dynamic> query = const {},
  }) async {
    try {
      final response = await _send(
        (baseUrl) => _dio.get<dynamic>(
          '$baseUrl$path',
          queryParameters: _query(query),
          options: Options(headers: _authHeaders),
        ),
      );
      return _asMap(response.data);
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  Map<String, dynamic> _asMap(Object? data) {
    if (data is Map) return Map<String, dynamic>.from(data);
    return const {};
  }

  /// 有些接口（Latest、Seasons 之外还有几个）直接返回数组，不是 `{Items:[]}`。
  /// 用 [_getJsonList] 把它们也塞进统一的 map 形状，省得每个调用点各判断一次。
  Future<Map<String, dynamic>> _getJsonList(
    String path, {
    Map<String, dynamic> query = const {},
  }) async {
    try {
      final response = await _send(
        (baseUrl) => _dio.get<dynamic>(
          '$baseUrl$path',
          queryParameters: _query(query),
          options: Options(headers: _authHeaders),
        ),
      );
      final data = response.data;
      if (data is List) return {'Items': data};
      return _asMap(data);
    } on DioException catch (e) {
      throw _translate(e);
    }
  }

  /// POST / DELETE 用。播放上报这类接口失败不该打断播放，
  /// 所以带 [ignoreErrors] 的调用会把异常吞掉只留日志。
  Future<Map<String, dynamic>> _postJson(
    String path, {
    Map<String, dynamic> query = const {},
    Object? data,
    String method = 'POST',
    bool ignoreErrors = false,
  }) async {
    try {
      final response = await _send(
        (baseUrl) => _dio.request<dynamic>(
          '$baseUrl$path',
          data: data,
          queryParameters: _query(query),
          options: Options(method: method, headers: _authHeaders),
        ),
      );
      return _asMap(response.data);
    } on DioException catch (e) {
      if (ignoreErrors) {
        KazumiLogger().d('Emby: $method $path failed (ignored)', error: e);
        return const {};
      }
      throw _translate(e);
    }
  }

  /// 登录。Emby 的登录接口就是按用户名密码换 Token。
  Future<EmbyAuthResult> authenticate({
    required String username,
    required String password,
  }) async {
    try {
      final response = await _send(
        (baseUrl) => _dio.post<dynamic>(
          '$baseUrl/Users/AuthenticateByName',
          data: {'Username': username, 'Pw': password},
          options: Options(headers: _authHeaders),
        ),
      );
      final body = _asMap(response.data);
      final token = body['AccessToken']?.toString() ?? '';
      if (token.isEmpty) {
        throw const EmbyApiException('服务器没有返回 Token，请确认这是 Emby 或 Jellyfin 服务');
      }
      final user = _asMap(body['User']);
      return EmbyAuthResult(
        accessToken: token,
        userId: user['Id']?.toString() ?? '',
        userName: user['Name']?.toString() ?? username,
        serverName: await _fetchServerName(),
      );
    } on DioException catch (e) {
      // 登录接口的 401 就是密码错了，别报"服务器异常"。
      if (e.response?.statusCode == 401) {
        throw const EmbyApiException('账号或密码不正确', statusCode: 401);
      }
      throw _translate(e);
    }
  }

  /// 服务器名，只用于界面展示，取不到就用 host 兜底。
  Future<String> _fetchServerName() async {
    try {
      final body = await _getJson('/System/Info/Public');
      final name = body['ServerName']?.toString() ?? '';
      if (name.isNotEmpty) return name;
    } catch (e) {
      KazumiLogger().d('Emby: failed to read server name', error: e);
    }
    return Uri.tryParse(serverUrl)?.authority ?? serverUrl;
  }

  /// 媒体库列表。
  ///
  /// Emby documents `/Users/{id}/Views`; Jellyfin and newer Emby-compatible
  /// servers also expose `/UserViews`. Try both: on some servers the first
  /// route returns only film/TV views (or 404s), which made music/audiobook
  /// libraries disappear even though the content was there.
  Future<List<EmbyLibrary>> fetchLibraries(String userId) async {
    List<EmbyLibrary> parse(Map<String, dynamic> body) {
      final items = body['Items'];
      if (items is! List) return const [];
      return [
        for (final item in items)
          if (item is Map)
            EmbyLibrary.fromJson(Map<String, dynamic>.from(item)),
      ].where((library) => library.id.isNotEmpty).toList();
    }

    Object? firstError;
    try {
      final libraries = parse(await _getJson('/Users/$userId/Views'));
      if (libraries.any((library) => library.isMediaKindLibrary)) {
        return libraries;
      }
      try {
        final alternate = parse(
          await _getJson('/UserViews', query: {'UserId': userId}),
        );
        if (alternate.length > libraries.length) return alternate;
      } catch (_) {}
      return libraries;
    } catch (e) {
      firstError = e;
    }
    try {
      return parse(await _getJson('/UserViews', query: {'UserId': userId}));
    } catch (_) {
      throw firstError;
    }
  }

  /// 某个媒体库下的内容（**全量**，内部自动分页）。
  ///
  /// [includeItemTypes] 传 `Series,Movie` 这类；不传就让服务端按库类型返回，
  /// 但那样会把文件夹也带出来，所以调用方最好显式指定。
  ///
  /// 以前写死 `Limit: 500`，大库会被静默截断。现在按
  /// StartIndex/Limit=200 逐页拉到 TotalRecordCount（或短页）为止；
  /// 需要边滚边加载的页面请直接用 [fetchItemsPage] / [fetchItemsPaged]。
  Future<List<EmbyItem>> fetchItems({
    required String userId,
    required String parentId,
    String includeItemTypes = 'Series,Movie',
  }) {
    return _fetchAllPages(
      (startIndex, limit) => _fetchItemsPageRaw(
        userId: userId,
        parentId: parentId,
        includeItemTypes: includeItemTypes,
        startIndex: startIndex,
        limit: limit,
        fields:
            'ProductionYear,CommunityRating,Overview,ImageTags,RunTimeTicks,ProviderIds,Genres,UserData,ChildCount,RecursiveItemCount',
      ),
    );
  }

  /// 收藏列表（**全量**，内部自动分页）。
  ///
  /// `Filters=IsFavorite` 是服务端侧的过滤，只回用户真正收藏过的条目；
  /// 排序用「最近收藏」，刚收藏的那部排在最前面才是收藏夹该有的样子。
  ///
  /// [limit] 不传 = 拉全量（旧版默认 300 会静默截断）；显式传了才只取
  /// 前 [limit] 条。只要数量时用 [fetchFavoritesPage] 传 `limit: 0`
  /// 读 total，别把整表拉回来数长度。
  Future<List<EmbyItem>> fetchFavorites({
    required String userId,
    int? limit,
  }) async {
    if (limit != null) {
      final page = await fetchFavoritesPage(userId: userId, limit: limit);
      return page.items;
    }
    return _fetchAllPages(
      (startIndex, pageLimit) => fetchFavoritesPage(
        userId: userId,
        startIndex: startIndex,
        limit: pageLimit,
      ),
    );
  }

  /// 收藏列表的单页 + 总数。
  Future<({List<EmbyItem> items, int total})> fetchFavoritesPage({
    required String userId,
    int startIndex = 0,
    int limit = 60,
  }) async {
    final body = await _getJson(
      '/Users/$userId/Items',
      query: {
        'UserId': userId,
        'Filters': 'IsFavorite',
        'Recursive': 'true',
        'IncludeItemTypes':
            'Movie,Series,BoxSet,Video,TvChannel,MusicAlbum,Audio,AudioBook,Playlist',
        'Fields': _itemFields,
        'SortBy': 'DateCreated',
        'SortOrder': 'Descending',
        'StartIndex': '$startIndex',
        'Limit': '$limit',
        'EnableTotalRecordCount': 'true',
        'EnableImageTypes': 'Primary',
      },
    );
    return _pageOf(body);
  }

  /// 逐页拉全量：以 TotalRecordCount 为准，服务端不给总数时以短页收尾。
  ///
  /// 防护：个别反代会忽略 StartIndex 每页都回第一页——用 id 去重，
  /// 一页没有新条目就停并记日志，不会死循环也不会重复展示。
  Future<List<EmbyItem>> _fetchAllPages(
    Future<({List<EmbyItem> items, int total})> Function(
      int startIndex,
      int limit,
    )
    fetchPage, {
    int pageSize = 200,
  }) async {
    final all = <EmbyItem>[];
    final seen = <String>{};
    var startIndex = 0;
    while (true) {
      final page = await fetchPage(startIndex, pageSize);
      var added = 0;
      for (final item in page.items) {
        if (seen.add(item.id)) {
          all.add(item);
          added++;
        }
      }
      startIndex += page.items.length;
      if (page.items.isEmpty || page.items.length < pageSize) break;
      if (page.total > 0 && startIndex >= page.total) break;
      if (added == 0) {
        KazumiLogger().w(
          'Emby: pagination returned no new items at $startIndex, stopping',
        );
        break;
      }
    }
    return all;
  }

  ({List<EmbyItem> items, int total}) _pageOf(Map<String, dynamic> body) {
    final items = _itemsOf(body);
    // -1 = 服务端没给总数，调用方退回「短页收尾」判断。
    final total = (body['TotalRecordCount'] as num?)?.toInt() ?? -1;
    return (items: items, total: total);
  }

  Future<({List<EmbyItem> items, int total})> _fetchItemsPageRaw({
    required String userId,
    required String parentId,
    required String includeItemTypes,
    required int startIndex,
    required int limit,
    required String fields,
    String sortBy = 'SortName',
    String sortOrder = 'Ascending',
    List<String> genres = const [],
    int? year,
    bool? isPlayed,
    Map<String, dynamic> extraQuery = const {},
  }) async {
    final body = await _getJson(
      '/Users/$userId/Items',
      query: {
        if (parentId.isNotEmpty) 'ParentId': parentId,
        'IncludeItemTypes': includeItemTypes,
        'Recursive': 'true',
        'Fields': fields,
        'SortBy': sortBy,
        'SortOrder': sortOrder,
        'StartIndex': '$startIndex',
        'Limit': '$limit',
        'EnableTotalRecordCount': 'true',
        if (genres.isNotEmpty) 'Genres': genres.join('|'),
        if (year != null) 'Years': '$year',
        if (isPlayed != null) 'Filters': isPlayed ? 'IsPlayed' : 'IsUnplayed',
        'EnableImageTypes': 'Primary',
        ...extraQuery,
      },
    );
    return _pageOf(body);
  }

  /// 某部剧的所有集。电影在调用方直接当成"唯一一集"处理，不查这个接口。
  ///
  /// [seasonId] 传了就只拉该季；不传拉全部季的集（服务端按季号排序）。
  Future<List<EmbyItem>> fetchEpisodes({
    required String userId,
    required String seriesId,
    String? seasonId,
  }) async {
    final body = await _getJson(
      '/Shows/$seriesId/Episodes',
      query: {
        'UserId': userId,
        'Fields':
            'Overview,ImageTags,RunTimeTicks,ProductionYear,PremiereDate,'
            'MediaSources,MediaStreams',
        if (seasonId != null && seasonId.isNotEmpty) 'SeasonId': seasonId,
      },
    );
    return _itemsOf(body);
  }

  List<EmbyItem> _itemsOf(Map<String, dynamic> body) {
    final items = body['Items'];
    if (items is! List) return const [];
    return [
      for (final item in items)
        if (item is Map) EmbyItem.fromJson(Map<String, dynamic>.from(item)),
    ].where((item) => item.id.isNotEmpty).toList();
  }

  /// 封面图地址。`tag` 带上才能命中服务端缓存，不带每次都会重转。
  String imageUrl(String itemId, {int maxHeight = 400, String? tag}) =>
      embyImageUrl(
        serverUrl: serverUrl,
        itemId: itemId,
        accessToken: accessToken,
        maxHeight: maxHeight,
        tag: tag,
      );

  /// 标题 Logo 图地址（透明底）。没有 Logo tag 时调用方别调这个，
  /// 直接退回排版文字，免得白发一个 404。
  String logoUrl(String itemId, {int maxWidth = 900, String? tag}) =>
      embyLogoUrl(
        serverUrl: serverUrl,
        itemId: itemId,
        accessToken: accessToken,
        maxWidth: maxWidth,
        tag: tag,
      );

  /// 原盘直连地址：不转码，mpv 自己解。绝大多数片源都该走这条。
  ///
  /// [mediaSourceId] 必须来自 `PlaybackInfo`，**不能传条目 id**——传错就是 400。
  /// 传 null 时地址里不带该参数，服务端会自己挑唯一媒体源。
  String directStreamUrl(
    String itemId, {
    String? mediaSourceId,
    String? container,
    String? playSessionId,
  }) => embyDirectStreamUrl(
    serverUrl: serverUrl,
    itemId: itemId,
    accessToken: accessToken,
    mediaSourceId: mediaSourceId,
    container: container,
    deviceId: _deviceId,
    playSessionId: playSessionId,
  );

  /// 服务端给的出流地址（DirectStreamUrl/TranscodingUrl）补成当前线路
  /// 完整地址。优先用它，不要手拼。
  String serverStreamUrl(String relativeOrAbsolute) => embyAbsoluteUrl(
    serverUrl: serverUrl,
    relativeOrAbsolute: relativeOrAbsolute,
    accessToken: accessToken,
  );

  /// 转码兜底：让服务端出 HLS。遇到 mpv 解不了的编码时才用。
  String hlsStreamUrl(
    String itemId, {
    String? mediaSourceId,
    int maxBitrateBps = 0,
    String? playSessionId,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) => embyHlsStreamUrl(
    serverUrl: serverUrl,
    itemId: itemId,
    accessToken: accessToken,
    mediaSourceId: mediaSourceId,
    maxBitrateBps: maxBitrateBps,
    playSessionId: playSessionId,
    startTimeTicks: startTimeTicks,
    audioStreamIndex: audioStreamIndex,
    subtitleStreamIndex: subtitleStreamIndex,
    deviceId: _deviceId,
    isJellyfin: _isJellyfin,
  );

  // ------------------------------------------------------------ 播放信息

  /// PlaybackInfo 短缓存：详情页选中集时已经预取过一次（媒体信息胶囊），
  /// 点播放时播放器再问一遍就是白等一个 RTT——秒播的第一刀砍这里。
  ///
  /// key 是 `userId:itemId`（客户端本身按服务器复用，见 EmbyService），
  /// TTL 60 秒：够覆盖「看详情 → 点播放」「片尾预热下一集 → 自动连播」，
  /// 又不至于把过期的媒体源/字幕列表喂给很久以后的一次播放。
  static const Duration _playbackInfoTtl = Duration(seconds: 60);
  final Map<String, ({EmbyMediaSource source, DateTime at})>
  _playbackInfoCache = {};
  final Map<String, Future<EmbyMediaSource?>> _playbackInfoInFlight = {};

  String _playbackInfoKey(
    String itemId,
    String userId, {
    String? mediaSourceId,
    int maxBitrateBps = 0,
    bool enableDirectPlay = true,
    bool enableTranscoding = true,
  }) =>
      '$userId:$itemId:${mediaSourceId ?? ''}:$maxBitrateBps:'
      '${enableDirectPlay ? 1 : 0}${enableTranscoding ? 1 : 0}';

  /// 预取 PlaybackInfo（详情页选中集 / 播放器预热下一集时调用）。
  ///
  /// 失败静默：预取只是让真正的起播少等一个 RTT，失败时起播自己会再问。
  void prefetchPlaybackInfo({required String itemId, required String userId}) {
    if (itemId.isEmpty) return;
    unawaited(fetchPlaybackInfo(itemId: itemId, userId: userId));
  }

  /// 让某个条目的缓存失效。下次播放重新问服务端（媒体源/字幕可能变了）。
  void invalidatePlaybackInfo(String itemId, {String? userId}) {
    // key 是 userId:itemId:source:bitrate:flags，必须删全部变体，
    // 否则换线/下载字幕后带 mediaSourceId 的旧缓存还会命中。
    _playbackInfoCache.removeWhere((key, _) {
      final parts = key.split(':');
      if (parts.length < 2 || parts[1] != itemId) return false;
      return userId == null || parts[0] == userId;
    });
    _playbackInfoInFlight.removeWhere((key, _) {
      final parts = key.split(':');
      if (parts.length < 2 || parts[1] != itemId) return false;
      return userId == null || parts[0] == userId;
    });
  }

  /// 问服务端「这一条到底怎么播」。
  ///
  /// 这是唯一能拿到**真实媒体源 id** 的接口。之前手拼地址时把条目 id 当媒体源
  /// id 用，Emby 4.9+ 直接 400，整块播放功能不可用。所有起播都必须先走这里。
  ///
  /// [consume] 为 true 时（真正的起播路径），命中缓存后立刻把这条缓存
  /// 摘掉：这次播放用的是预取结果，下次再播同一集重新问，避免拿着
  /// 几分钟前的媒体源信息起播。[forceRefresh] 跳过缓存直接问服务端。
  Future<EmbyMediaSource?> fetchPlaybackInfo({
    required String itemId,
    required String userId,
    bool autoOpenLiveStream = false,
    bool consume = false,
    bool forceRefresh = false,
    String? mediaSourceId,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int maxBitrateBps = 0,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    bool enableTranscoding = true,
  }) {
    // 直播流是一次性的（LiveStreamId 用完要关），不能走缓存/预取复用。
    if (autoOpenLiveStream) {
      return _fetchPlaybackInfoUncached(
        itemId: itemId,
        userId: userId,
        autoOpenLiveStream: true,
        mediaSourceId: mediaSourceId,
        startTimeTicks: startTimeTicks,
        audioStreamIndex: audioStreamIndex,
        subtitleStreamIndex: subtitleStreamIndex,
        maxBitrateBps: maxBitrateBps,
        enableDirectPlay: enableDirectPlay,
        enableDirectStream: enableDirectStream,
        enableTranscoding: enableTranscoding,
      );
    }
    final key = _playbackInfoKey(
      itemId,
      userId,
      mediaSourceId: mediaSourceId,
      maxBitrateBps: maxBitrateBps,
      enableDirectPlay: enableDirectPlay,
      enableTranscoding: enableTranscoding,
    );
    if (!forceRefresh) {
      final cached = _playbackInfoCache[key];
      if (cached != null &&
          DateTime.now().difference(cached.at) < _playbackInfoTtl) {
        if (consume) _playbackInfoCache.remove(key);
        KazumiLogger().d(
          'Emby: playback info cache hit item=$itemId consume=$consume',
        );
        return Future.value(cached.source);
      }
      final inFlight = _playbackInfoInFlight[key];
      if (inFlight != null) {
        // 预取还在路上就点了播放：等同一份请求，别再发第二个。
        return inFlight.then((source) {
          if (consume) _playbackInfoCache.remove(key);
          return source;
        });
      }
    }
    final future =
        _fetchPlaybackInfoUncached(
          itemId: itemId,
          userId: userId,
          mediaSourceId: mediaSourceId,
          startTimeTicks: startTimeTicks,
          audioStreamIndex: audioStreamIndex,
          subtitleStreamIndex: subtitleStreamIndex,
          maxBitrateBps: maxBitrateBps,
          enableDirectPlay: enableDirectPlay,
          enableDirectStream: enableDirectStream,
          enableTranscoding: enableTranscoding,
        ).then((source) {
          if (source != null) {
            _playbackInfoCache[key] = (source: source, at: DateTime.now());
          }
          return source;
        });
    _playbackInfoInFlight[key] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_playbackInfoInFlight[key], future)) {
          _playbackInfoInFlight.remove(key);
        }
      }),
    );
    return future;
  }

  Future<EmbyMediaSource?> _fetchPlaybackInfoUncached({
    required String itemId,
    required String userId,
    bool autoOpenLiveStream = false,
    String? mediaSourceId,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int maxBitrateBps = 0,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    bool enableTranscoding = true,
  }) async {
    // 协商字段同时进 query 与 body：Emby/Jellyfin 不同版本认的位置
    // 不一致，买的账号后面还可能挡着只透传一边的反代。原画不限码率时
    // 不传上限（旧版写死 1e9，服务端可能判不支持直连只给转码）。
    final negotiation = <String, dynamic>{
      'UserId': userId,
      'AutoOpenLiveStream': autoOpenLiveStream,
      'EnableDirectPlay': enableDirectPlay,
      'EnableDirectStream': enableDirectStream,
      'EnableTranscoding': enableTranscoding,
      if (mediaSourceId != null && mediaSourceId.isNotEmpty)
        'MediaSourceId': mediaSourceId,
      if (startTimeTicks != null && startTimeTicks > 0)
        'StartTimeTicks': startTimeTicks,
      if (audioStreamIndex != null) 'AudioStreamIndex': audioStreamIndex,
      if (subtitleStreamIndex != null)
        'SubtitleStreamIndex': subtitleStreamIndex,
      if (maxBitrateBps > 0) 'MaxStreamingBitrate': maxBitrateBps,
    };
    try {
      final body = await _postJson(
        '/Items/$itemId/PlaybackInfo',
        query: negotiation,
        data: {...negotiation, 'DeviceProfile': _mpvDeviceProfile},
      );
      final sources = body['MediaSources'];
      if (sources is! List || sources.isEmpty) return null;
      final playSessionId = body['PlaySessionId']?.toString();
      EmbyMediaSource? picked;
      for (final raw in sources) {
        if (raw is! Map) continue;
        final source = EmbyMediaSource.fromJson(Map<String, dynamic>.from(raw));
        if (source.id.isEmpty) continue;
        picked ??= source;
        if (mediaSourceId != null && source.id == mediaSourceId) {
          picked = source;
          break;
        }
      }
      if (picked == null) return null;
      final transcoding = picked.transcodingUrl ?? '';
      if (transcoding.contains('main.m3u8')) _isJellyfin = true;
      if (transcoding.contains('master.m3u8')) _isJellyfin = false;
      return picked.withPlaySessionId(playSessionId);
    } on EmbyApiException catch (e) {
      // 状态码保留进日志（脱敏：不打 URL/token），上层靠手拼兜底。
      KazumiLogger().w(
        'Emby: playback info failed status=${e.statusCode} '
        'msg=${e.message}, fallback to plain url',
      );
      return null;
    } catch (e) {
      KazumiLogger().w(
        'Emby: playback info failed, fallback to plain url',
        error: e,
      );
      return null;
    }
  }

  /// mpv 的直连能力声明（Emby/Jellyfin 的 DeviceProfile 形状）。
  ///
  /// iOS 不声明 av1：iPhone 没有 AV1 硬解（Clara 的 iOS 16 设备更没有），
  /// 声明了服务端就直连推过来，mpv 软解 4K AV1 只会卡成幻灯片甚至黑屏；
  /// 不声明服务端会转码成 h264。其它平台保留 av1。
  static Map<String, dynamic> get _mpvDeviceProfile => {
    'Name': 'LU (mpv)',
    'DirectPlayProfiles': [
      {
        'Container': 'mkv,mp4,m4v,mov,ts,m2ts,webm,avi',
        'Type': 'Video',
        'VideoCodec': Platform.isIOS
            ? 'h264,hevc,vp9,mpeg4'
            : 'h264,hevc,vp9,av1,mpeg4',
        'AudioCodec': 'aac,mp3,ac3,eac3,dts,flac,opus,vorbis,pcm',
      },
      {'Container': 'mp3,flac,aac,m4a,ogg,opus,wav', 'Type': 'Audio'},
    ],
    'TranscodingProfiles': [
      {
        'Container': 'ts',
        'Type': 'Video',
        'VideoCodec': 'h264',
        'AudioCodec': 'aac,mp3',
        'Protocol': 'hls',
        'Context': 'Streaming',
      },
      {
        'Container': 'mp4',
        'Type': 'Video',
        'VideoCodec': 'h264',
        'AudioCodec': 'aac,mp3',
        'Protocol': 'hls',
        'Context': 'Streaming',
      },
      {
        'Container': 'mp3',
        'Type': 'Audio',
        'AudioCodec': 'mp3',
        'Protocol': 'http',
        'Context': 'Streaming',
      },
    ],
    // IsRequired=true：宽高缺失或超 4K 时不许直连，服务端转码。
    // 旧版 false 时条件形同虚设（属性缺失也放行），8K 原盘会直连推过来
    // 把解码器压垮。只用 Width/Height 这两个已在用的确定属性名；
    // VideoBitDepth/VideoRangeType 在 Emby 侧未核实，不猜，避免服务端
    // 因不认识的枚举拒绝整份 DeviceProfile。
    'CodecProfiles': [
      {
        'Type': 'Video',
        'Conditions': [
          {
            'Condition': 'LessThanEqual',
            'Property': 'Width',
            'Value': '3840',
            'IsRequired': true,
          },
          {
            'Condition': 'LessThanEqual',
            'Property': 'Height',
            'Value': '2160',
            'IsRequired': true,
          },
        ],
      },
    ],
    'SubtitleProfiles': [
      {'Format': 'srt', 'Method': 'External'},
      {'Format': 'srt', 'Method': 'Embed'},
      {'Format': 'ass', 'Method': 'External'},
      {'Format': 'ass', 'Method': 'Embed'},
      {'Format': 'ssa', 'Method': 'External'},
      {'Format': 'vtt', 'Method': 'External'},
      {'Format': 'vtt', 'Method': 'Embed'},
      {'Format': 'pgssub', 'Method': 'Embed'},
    ],
  };

  /// 条目详情里的媒体源。
  ///
  /// 少数服务端（或前面挡了一层反向代理缓存）的 `PlaybackInfo` 只回
  /// `MediaSources` 的壳、不带 `MediaStreams`，字幕面板就会空着。
  /// 这里再问一次 `/Items/{id}?Fields=MediaSources`，两条路取并集。
  Future<EmbyMediaSource?> fetchItemMediaSource({
    required String itemId,
    required String userId,
  }) async {
    try {
      final body = await _getJson(
        '/Items/$itemId',
        query: {
          'UserId': userId,
          'Fields': 'MediaSources,MediaStreams,Chapters',
        },
      );
      final sources = body['MediaSources'];
      if (sources is! List || sources.isEmpty) return null;
      final first = sources.first;
      if (first is! Map) return null;
      final source = EmbyMediaSource.fromJson(Map<String, dynamic>.from(first));
      return source.mediaStreams.isEmpty && source.id.isEmpty ? null : source;
    } catch (e) {
      KazumiLogger().w('Emby: item media source failed', error: e);
      return null;
    }
  }

  /// 条目详情（完整字段：演职员、媒体源、Logo、预告）。
  ///
  /// 列表接口只回海报墙需要的字段，详情页靠这个补齐。走
  /// `/Users/{userId}/Items/{itemId}` 而不是 `/Items/{itemId}`，
  /// 前者才带 UserData（已看 / 收藏 / 续播位置）。
  /// 失败返回 null，调用方退回列表里那份条目，不让详情页打不开。
  Future<EmbyItem?> fetchItemDetail({
    required String itemId,
    required String userId,
  }) async {
    try {
      final body = await _getJson(
        '/Users/$userId/Items/$itemId',
        query: {
          'Fields': '$_detailFields,Album,AlbumArtist,ParentId,Chapters',
          'EnableImageTypes': 'Primary,Backdrop,Logo',
        },
      );
      if (body.isEmpty) return null;
      final item = EmbyItem.fromJson(body);
      return item.id.isEmpty ? null : item;
    } catch (e) {
      KazumiLogger().w('Emby: item detail failed', error: e);
      return null;
    }
  }

  /// 当前账号是不是服务器管理员（`Policy.IsAdministrator`）。
  ///
  /// 自动刮削（触发服务端刷新元数据）只有管理员能做；非管理员调
  /// Refresh 会被服务端 403。返回 null = 没问出来（网络 / 反代问题），
  /// 调用方按「不是管理员」处理，宁可不刷也不能乱刷。
  Future<bool?> fetchIsAdministrator({required String userId}) async {
    try {
      final body = await _getJson('/Users/$userId');
      final policy = body['Policy'];
      if (policy is Map) return policy['IsAdministrator'] == true;
      return null;
    } catch (e) {
      KazumiLogger().w('Emby: failed to read user policy', error: e);
      return null;
    }
  }

  /// 让服务端重新刮削这一条的元数据 + 图片（自动刮削用，管理员权限）。
  ///
  /// `FullRefresh` 是「重新识别」档：会重新匹配 TMDB 等数据源补齐
  /// 海报 / Logo / 简介。`ReplaceAllMetadata/Images=false` 明确写上，
  /// 保证用户手动改过的标题、换过的海报不会被覆盖——只补缺的。
  /// 失败抛 [EmbyApiException]，节流 / 去重在调用方
  /// （`EmbyAutoScrape`）做，这里只管发请求。
  Future<void> refreshItemMetadata({required String itemId}) async {
    await _postJson(
      '/Items/$itemId/Refresh',
      query: {
        'Recursive': 'false',
        'MetadataRefreshMode': 'FullRefresh',
        'ImageRefreshMode': 'Default',
        'ReplaceAllMetadata': 'false',
        'ReplaceAllImages': 'false',
      },
    );
  }

  /// 问服务端有哪些外挂字幕可下（走服务器上配好的 OpenSubtitles 插件）。
  ///
  /// Emby 的接口是 `/Items/{id}/RemoteSearch/Subtitles/{语言三字码}`。
  /// 服务器没装字幕插件时这里会 400/404，调用方按「搜不到」处理即可。
  Future<List<EmbyRemoteSubtitle>> searchRemoteSubtitles({
    required String itemId,
    required String language,
  }) async {
    final body = await _getJsonList(
      '/Items/$itemId/RemoteSearch/Subtitles/$language',
    );
    final items = body['Items'];
    if (items is! List) return const [];
    return [
      for (final item in items)
        if (item is Map)
          EmbyRemoteSubtitle.fromJson(Map<String, dynamic>.from(item)),
    ].where((s) => s.id.isNotEmpty).toList();
  }

  /// 下载选中的外挂字幕到服务器，之后重新问 PlaybackInfo 就能看到新轨道。
  Future<void> downloadRemoteSubtitle({
    required String itemId,
    required String subtitleId,
  }) async {
    await _postJson('/Items/$itemId/RemoteSearch/Subtitles/$subtitleId');
  }

  /// 起播前探一下地址，把 4xx/5xx 拦在播放器外面。
  ///
  /// 不探的话用户看到的是黑屏 + 播放器里一行 "failed to open"，根本不知道
  /// 是 Token 过期、媒体源 id 不对，还是服务端转码挂了。这里只取 1KB，
  /// 成本极低。
  Future<EmbyStreamProbe> probeStream(String url) async {
    try {
      final response = await _dio.get<ResponseBody>(
        url,
        options: Options(
          headers: {
            ..._authHeaders,
            // HLS 清单带 Range 可能被服务端误判/截断，只对直连文件探 1KB。
            if (!url.contains('.m3u8')) 'Range': 'bytes=0-1023',
          },
          responseType: ResponseType.stream,
          // 探针不该等太久，卡住就说明这条地址不通。
          receiveTimeout: const Duration(seconds: 12),
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final status = response.statusCode ?? 0;
      final contentType = response.headers.value('content-type') ?? '';
      final isSuccess = status == 200 || status == 206;
      // 反向代理没配好时，播放地址常被回一张登录页（200 + text/html）。
      // 这种「成功」喂给播放器还是黑屏，必须当失败处理。
      final looksLikeHtml = contentType.contains('text/html');
      if (isSuccess && !looksLikeHtml) {
        // 取消响应流，别占着并发槽（买的账号常限并发）。
        unawaited(response.data?.stream.listen((_) {}).cancel());
        return const EmbyStreamProbe.ok();
      }
      if (isSuccess && looksLikeHtml) {
        return const EmbyStreamProbe.failed(
          statusCode: 200,
          message: '播放地址返回的是网页而不是视频，请检查反向代理是否拦截了 /Videos 路径',
        );
      }
      final message = await _readErrorBody(response.data);
      return EmbyStreamProbe.failed(
        statusCode: status,
        message: message.isEmpty ? 'HTTP $status' : message,
      );
    } on DioException catch (e) {
      return EmbyStreamProbe.failed(
        statusCode: e.response?.statusCode,
        message: _translate(e).message,
      );
    }
  }

  Future<String> _readErrorBody(ResponseBody? body) async {
    if (body == null) return '';
    try {
      final bytes = <int>[];
      await for (final chunk in body.stream) {
        bytes.addAll(chunk);
        if (bytes.length > 512) break;
      }
      return String.fromCharCodes(bytes).replaceAll(RegExp(r'\s+'), ' ').trim();
    } catch (_) {
      return '';
    }
  }

  // ------------------------------------------------------------ 首页数据

  /// 继续观看。服务端按 `UserData.PlaybackPositionTicks` 挑出来的。
  Future<List<EmbyItem>> fetchResume({
    required String userId,
    int limit = 12,
    String mediaTypes = 'Video',
  }) async {
    final body = await _getJson(
      '/Users/$userId/Items/Resume',
      query: {
        'UserId': userId,
        'Limit': '$limit',
        'MediaTypes': mediaTypes,
        'Recursive': 'true',
        'Fields': _itemFields,
        'ImageTypeLimit': '1',
        // Logo 必须带：hero 要用它当标题，自动刮削也靠它判断缺不缺图
        // （不带的话服务端不回 Logo tag，会误判成「缺 Logo」去刷）。
        'EnableImageTypes': 'Primary,Backdrop,Logo',
      },
    );
    return _itemsOf(body);
  }

  /// 最新入库。
  Future<List<EmbyItem>> fetchLatest({
    required String userId,
    String? parentId,
    int limit = 16,
    String? includeItemTypes,
  }) async {
    final body = await _getJsonList(
      '/Users/$userId/Items/Latest',
      query: {
        'UserId': userId,
        'Limit': '$limit',
        if (parentId != null && parentId.isNotEmpty) 'ParentId': parentId,
        if (includeItemTypes != null && includeItemTypes.isNotEmpty)
          'IncludeItemTypes': includeItemTypes,
        'Fields': _itemFields,
        'EnableImageTypes': 'Primary,Backdrop,Logo',
      },
    );
    return _itemsOf(body);
  }

  /// 某个剧的所有季。
  Future<List<EmbyItem>> fetchSeasons({
    required String seriesId,
    required String userId,
  }) async {
    final body = await _getJson(
      '/Shows/$seriesId/Seasons',
      query: {
        'UserId': userId,
        'Fields': _itemFields,
        'EnableImageTypes': 'Primary',
      },
    );
    return _itemsOf(body);
  }

  /// 相关推荐。
  Future<List<EmbyItem>> fetchSimilar({
    required String itemId,
    required String userId,
    int limit = 12,
  }) async {
    final body = await _getJson(
      '/Items/$itemId/Similar',
      query: {
        'UserId': userId,
        'Limit': '$limit',
        'Fields': _itemFields,
        'EnableImageTypes': 'Primary',
      },
    );
    return _itemsOf(body);
  }

  /// 花絮 / 特别收录（SpecialFeatures），没有时返回空。
  Future<List<EmbyItem>> fetchExtras({
    required String itemId,
    required String userId,
  }) async {
    try {
      final body = await _getJson(
        '/Users/$userId/Items/$itemId/SpecialFeatures',
        query: {'Fields': _itemFields, 'EnableImageTypes': 'Primary'},
      );
      return _itemsOf(body);
    } catch (_) {
      return const [];
    }
  }

  /// 服务器内容统计（电影 / 节目 / 集数），媒体库页统计条用。
  ///
  /// `/Items/Counts` 是 Emby/Jellyfin 的标准接口；个别反代可能关掉它，
  /// 调用方要 catch 住，统计条缺失不该影响整页。
  Future<EmbyItemCounts> fetchItemCounts({required String userId}) async {
    final body = await _getJson('/Items/Counts', query: {'UserId': userId});
    return EmbyItemCounts.fromJson(body);
  }

  /// 某个媒体库的条目总数。`Limit=0` 只拿 TotalRecordCount，开销极小。
  Future<int> fetchLibraryCount({
    required String userId,
    required String parentId,
    String includeItemTypes = 'Series,Movie,Episode',
  }) async {
    final body = await _getJson(
      '/Users/$userId/Items',
      query: {
        'ParentId': parentId,
        'Recursive': 'true',
        'IncludeItemTypes': includeItemTypes,
        'Limit': '0',
        'EnableTotalRecordCount': 'true',
      },
    );
    return (body['TotalRecordCount'] as num?)?.toInt() ?? 0;
  }

  /// 服务器版本号（/System/Info 的 Version 字段），「我的」页签展示用。
  Future<String> fetchServerVersion() async {
    final body = await _getJson('/System/Info');
    return body['Version']?.toString() ?? '';
  }

  /// 跨库搜索。
  /// 搜索。
  ///
  /// [includeItemTypes] 默认只给「剧集 / 电影 / 合集」——资源库的搜索页要求
  /// **只出剧，不出集**（搜「仙逆」不该把 194 个单集全列出来）。要看单集就显式
  /// 传 `Episode`。
  Future<List<EmbyItem>> search({
    required String userId,
    required String keyword,
    int limit = 60,
    String includeItemTypes =
        'Movie,Series,BoxSet,Video,TvChannel,MusicAlbum,MusicArtist,Audio,AudioBook,Playlist',
  }) async {
    final body = await _getJson(
      '/Users/$userId/Items',
      query: {
        'UserId': userId,
        'SearchTerm': keyword,
        'Recursive': 'true',
        'IncludeItemTypes': includeItemTypes,
        'Fields': _audioItemFields,
        'Limit': '$limit',
        'EnableImageTypes': 'Primary',
      },
    );
    return _itemsOf(body);
  }

  /// 某位演职员的作品（跨服搜索点演员用）。
  Future<List<EmbyItem>> fetchPersonWorks({
    required String userId,
    required String personId,
  }) async {
    final body = await _getJson(
      '/Users/$userId/Items',
      query: {
        'UserId': userId,
        'Recursive': 'true',
        'PersonIds': personId,
        'IncludeItemTypes': 'Movie,Series',
        'Fields': _audioItemFields,
        'Limit': '60',
        'EnableImageTypes': 'Primary',
        'SortBy': 'PremiereDate',
        'SortOrder': 'Descending',
      },
    );
    return _itemsOf(body);
  }

  /// 媒体库内容，带分页（单页 + 总数，total=-1 表示服务端没给总数；
  /// UI 边滚边加载用这个判断 hasMore，
  /// 不要再靠「这一页满不满」猜——最后一页恰好满页时会多发一次空请求）。
  Future<({List<EmbyItem> items, int total})> fetchItemsPage({
    required String userId,
    required String parentId,
    String includeItemTypes = 'Series,Movie',
    int startIndex = 0,
    int limit = 60,
    String sortBy = 'SortName',
    String sortOrder = 'Ascending',
    List<String> genres = const [],
    int? year,
    bool? isPlayed,
  }) {
    return _fetchItemsPageRaw(
      userId: userId,
      parentId: parentId,
      includeItemTypes: includeItemTypes,
      startIndex: startIndex,
      limit: limit,
      fields: _itemFields,
      sortBy: sortBy,
      sortOrder: sortOrder,
      genres: genres,
      year: year,
      isPlayed: isPlayed,
    );
  }

  /// 媒体库内容，带分页（只要条目、不要总数的旧调用方）。
  Future<List<EmbyItem>> fetchItemsPaged({
    required String userId,
    required String parentId,
    String includeItemTypes = 'Series,Movie',
    int startIndex = 0,
    int limit = 60,
    String sortBy = 'SortName',
    String sortOrder = 'Ascending',
    List<String> genres = const [],
    int? year,
    bool? isPlayed,
  }) async {
    final page = await fetchItemsPage(
      userId: userId,
      parentId: parentId,
      includeItemTypes: includeItemTypes,
      startIndex: startIndex,
      limit: limit,
      sortBy: sortBy,
      sortOrder: sortOrder,
      genres: genres,
      year: year,
      isPlayed: isPlayed,
    );
    return page.items;
  }

  static const String _itemFields =
      'ProductionYear,CommunityRating,Overview,ImageTags,BackdropImageTags,'
      'RunTimeTicks,UserData,Genres,OfficialRating,SeriesName,ChildCount,'
      'RecursiveItemCount,ParentIndexNumber,IndexNumber,PremiereDate,ProviderIds';

  /// 详情页要的字段：比列表多演职员、媒体源（徽标）和预告外链。
  static const String _detailFields =
      '$_itemFields,People,MediaSources,MediaStreams,RemoteTrailers,Taglines';

  /// 音频条目多要专辑 / 艺人 / 父级，列表副标题才有东西可写。
  static const String _audioItemFields =
      '$_itemFields,Album,AlbumArtist,ParentId';

  // ------------------------------------------------------------ 直播 / 音乐 / 有声书

  /// 直播频道列表（含当前节目）。
  ///
  /// 服务器没开直播、没加直播源、或账号没直播权限时，这里通常回空列表
  /// （个别服务端回 404），调用方按「无直播」处理，别把整页打成错误态。
  /// 直播本身需要 Emby Premiere + 已配置的直播源（M3U / 调谐器）。
  Future<List<EmbyItem>> fetchLiveChannels({required String userId}) async {
    Future<List<EmbyItem>> channels(Map<String, dynamic> query) async {
      final body = await _getJson('/LiveTv/Channels', query: query);
      return _itemsOf(body);
    }

    Object? lastError;
    var anySucceeded = false;
    try {
      final result = await channels({
        'UserId': userId,
        'EnableImageTypes': 'Primary,Thumb',
        'ImageTypeLimit': '1',
        'AddCurrentProgram': 'true',
        'EnableUserData': 'true',
        'Fields': 'Overview,Genres,Tags,MediaType,ChannelNumber',
      });
      anySucceeded = true;
      if (result.isNotEmpty) return result;
    } catch (e) {
      lastError = e;
    }
    // Some servers reject AddCurrentProgram/Fields combinations or return
    // an empty first page unless a limit is present. A minimal request is
    // the compatibility path used by other open-source clients.
    try {
      final result = await channels({
        'UserId': userId,
        'AddCurrentProgram': 'true',
        'Limit': '1000',
      });
      anySucceeded = true;
      if (result.isNotEmpty) return result;
    } catch (e) {
      lastError = e;
    }
    // Channels are also ordinary items on Emby/Jellyfin. This catches
    // servers where LiveTv is enabled for playback/search but the guide
    // endpoint is disabled or permission-scoped differently.
    try {
      final page = await _fetchItemsPageRaw(
        userId: userId,
        parentId: '',
        includeItemTypes: 'TvChannel,LiveTvChannel',
        startIndex: 0,
        limit: 1000,
        fields: 'Overview,Genres,Tags,MediaType,ChannelNumber,UserData',
      );
      anySucceeded = true;
      if (page.items.isNotEmpty) return page.items;
    } catch (e) {
      lastError = e;
    }
    // 任一路径成功返回空 = 服务器确实没直播，不能被其它路径的错误盖掉。
    if (!anySucceeded && lastError != null) throw lastError;
    return const [];
  }

  /// 节目单：某段时间窗内指定频道的节目（算「正在播 / 下一档」用）。
  Future<List<EmbyProgram>> fetchPrograms({
    required String userId,
    required List<String> channelIds,
    required DateTime from,
    required DateTime to,
  }) async {
    if (channelIds.isEmpty) return const [];
    final body = await _getJson(
      '/LiveTv/Programs',
      query: {
        'UserId': userId,
        'ChannelIds': channelIds.join(','),
        'MinStartDate': from.toUtc().toIso8601String(),
        'MaxStartDate': to.toUtc().toIso8601String(),
        'EnableUserData': 'false',
        'ImageTypeLimit': '0',
        'SortBy': 'StartDate',
        'SortOrder': 'Ascending',
      },
    );
    final items = body['Items'];
    if (items is! List) return const [];
    return [
      for (final item in items)
        if (item is Map) EmbyProgram.fromJson(Map<String, dynamic>.from(item)),
    ].where((program) => program.id.isNotEmpty).toList();
  }

  /// 打开一路直播流，返回可直接喂给播放器的 HLS 地址。
  ///
  /// 必须先 PlaybackInfo 带 `AutoOpenLiveStream=true`，服务端才会打开
  /// 调谐器并给出 LiveStreamId；直接拼 `/Videos/{频道id}/master.m3u8`
  /// 在多数服务端上是 400。地址优先用服务端给的 TranscodingUrl。
  /// 播完调用方要 [closeLiveStream]，否则调谐器一直被占着。
  Future<({String url, String? mediaSourceId, String? liveStreamId})>
  openLiveStream({required String userId, required String channelId}) async {
    final source = await fetchPlaybackInfo(
      itemId: channelId,
      userId: userId,
      autoOpenLiveStream: true,
    );
    final transcoding = source?.transcodingUrl?.trim() ?? '';
    final url = transcoding.isNotEmpty
        ? embyAbsoluteUrl(
            serverUrl: serverUrl,
            relativeOrAbsolute: transcoding,
            accessToken: accessToken,
          )
        : embyLiveHlsUrl(
            serverUrl: serverUrl,
            itemId: channelId,
            accessToken: accessToken,
            mediaSourceId: source?.id,
            liveStreamId: source?.liveStreamId,
          );
    return (
      url: url,
      mediaSourceId: source?.id,
      liveStreamId: source?.liveStreamId,
    );
  }

  /// 关闭直播流，释放调谐器。失败不该打断退出流程，吞掉只记日志。
  Future<void> closeLiveStream(String? liveStreamId) async {
    if (liveStreamId == null || liveStreamId.isEmpty) return;
    await _postJson(
      '/LiveStreams/Close',
      query: {'LiveStreamId': liveStreamId},
      ignoreErrors: true,
    );
  }

  /// 按类型取某个库（或全库）条目，内部自动分页。
  ///
  /// [parentId] 传空 = 跨库（歌单常常不在音乐库下面，要跨库取）。
  Future<List<EmbyItem>> fetchTypedItems({
    required String userId,
    String parentId = '',
    required String includeItemTypes,
    String sortBy = 'SortName',
    String sortOrder = 'Ascending',
    Map<String, dynamic> extraQuery = const {},
  }) {
    return _fetchAllPages(
      (startIndex, limit) => _fetchItemsPageRaw(
        userId: userId,
        parentId: parentId,
        includeItemTypes: includeItemTypes,
        startIndex: startIndex,
        limit: limit,
        fields: _audioItemFields,
        sortBy: sortBy,
        sortOrder: sortOrder,
        extraQuery: extraQuery,
      ),
    );
  }

  Future<List<EmbyItem>> fetchMusicAlbums({
    required String userId,
    required String parentId,
  }) => fetchTypedItems(
    userId: userId,
    parentId: parentId,
    includeItemTypes: 'MusicAlbum',
  );

  Future<List<EmbyItem>> fetchMusicArtists({
    required String userId,
    required String parentId,
  }) => fetchTypedItems(
    userId: userId,
    parentId: parentId,
    includeItemTypes: 'MusicArtist',
  );

  /// 歌曲全量可能上万首，这里只取前 [limit] 首（按名称），
  /// 页面上会注明；找歌走搜索或专辑 / 歌手进。
  Future<List<EmbyItem>> fetchSongs({
    required String userId,
    required String parentId,
    int limit = 500,
  }) async {
    final page = await _fetchItemsPageRaw(
      userId: userId,
      parentId: parentId,
      includeItemTypes: 'Audio',
      startIndex: 0,
      limit: limit,
      fields: _audioItemFields,
    );
    return page.items;
  }

  /// 歌单跨库取：歌单在 Emby 里是独立集合，不挂在音乐库下面。
  Future<List<EmbyItem>> fetchPlaylists({required String userId}) =>
      fetchTypedItems(userId: userId, includeItemTypes: 'Playlist');

  Future<List<EmbyItem>> fetchAudiobooks({
    required String userId,
    required String parentId,
    bool includeBooks = false,
  }) async {
    // Older servers use Type=AudioBook. Newer Emby models an audiobook as
    // a MusicAlbum inside an `audiobooks` collection (the same query the
    // official web client uses), so both shapes must be merged.
    final results = await Future.wait([
      fetchTypedItems(
        userId: userId,
        parentId: parentId,
        includeItemTypes: includeBooks ? 'AudioBook,Book' : 'AudioBook',
      ),
      fetchTypedItems(
        userId: userId,
        parentId: parentId,
        includeItemTypes: 'MusicAlbum',
        extraQuery: const {'CollectionTypes': 'audiobooks'},
      ).catchError((_) => <EmbyItem>[]),
    ]);
    final byId = <String, EmbyItem>{};
    for (final item in [...results[0], ...results[1]]) {
      byId[item.id] = item;
    }
    return byId.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  /// Lightweight content probe used when library CollectionType is missing
  /// or a server puts music/audiobooks in a mixed library. Each query asks
  /// for one item only; failures count as “not found”, never as a home error.
  Future<({bool live, bool music, bool audiobook})> probeMediaKinds({
    required String userId,
  }) async {
    Future<bool> exists(
      String types, {
      Map<String, dynamic> extraQuery = const {},
    }) async {
      try {
        final page = await _fetchItemsPageRaw(
          userId: userId,
          parentId: '',
          includeItemTypes: types,
          startIndex: 0,
          limit: 1,
          fields: 'MediaType,CollectionType',
          extraQuery: extraQuery,
        );
        return page.items.isNotEmpty || page.total > 0;
      } catch (_) {
        return false;
      }
    }

    Future<bool> liveEnabled() async {
      try {
        final body = await _getJson('/LiveTv/Info');
        if (body['IsEnabled'] == true) return true;
        final services = body['Services'];
        return services is List && services.isNotEmpty;
      } catch (_) {
        return false;
      }
    }

    final results = await Future.wait([
      exists('TvChannel,LiveTvChannel'),
      liveEnabled(),
      exists(
        'MusicAlbum,Audio',
        extraQuery: const {'CollectionTypes': 'music'},
      ),
      exists('AudioBook'),
      exists('MusicAlbum', extraQuery: const {'CollectionTypes': 'audiobooks'}),
      exists('Book', extraQuery: const {'CollectionTypes': 'audiobooks,books'}),
    ]);
    var music = results[2];
    if (!music) {
      // Mixed libraries may not honour CollectionTypes. Only use the broad
      // audio probe when there is no audiobook-shaped album to confuse it.
      final anyAlbum = await exists('MusicAlbum,Audio');
      music = anyAlbum && !results[4];
    }
    return (
      live: results[0] || results[1],
      music: music,
      audiobook: results[3] || results[4] || results[5],
    );
  }

  /// 专辑里的歌 / 有声书的分段文件。按碟号 + 曲号排。
  Future<List<EmbyItem>> fetchAudioChildren({
    required String userId,
    required String parentId,
  }) => fetchTypedItems(
    userId: userId,
    parentId: parentId,
    includeItemTypes: 'Audio,AudioBook',
    sortBy: 'ParentIndexNumber,IndexNumber,SortName',
  );

  /// 某个歌手的专辑。ParentId 对歌手不生效，要用 ArtistIds 过滤。
  Future<List<EmbyItem>> fetchArtistAlbums({
    required String userId,
    required String artistId,
  }) => fetchTypedItems(
    userId: userId,
    includeItemTypes: 'MusicAlbum',
    extraQuery: {'ArtistIds': artistId},
  );

  /// 歌单里的条目（`/Playlists/{id}/Items`，顺序是歌单顺序，别重排）。
  Future<List<EmbyItem>> fetchPlaylistItems({
    required String userId,
    required String playlistId,
  }) async {
    final body = await _getJson(
      '/Playlists/$playlistId/Items',
      query: {
        'UserId': userId,
        'Fields': _audioItemFields,
        'EnableImageTypes': 'Primary',
      },
    );
    return _itemsOf(body);
  }

  /// 收藏的歌曲（音乐页「我喜欢」）。
  Future<List<EmbyItem>> fetchFavoriteSongs({required String userId}) =>
      fetchTypedItems(
        userId: userId,
        includeItemTypes: 'Audio',
        extraQuery: const {'Filters': 'IsFavorite'},
      );

  /// 最近播放的歌曲（音乐页「最近收听」），按上次播放时间倒序。
  Future<List<EmbyItem>> fetchRecentSongs({
    required String userId,
    int limit = 50,
  }) async {
    final page = await _fetchItemsPageRaw(
      userId: userId,
      parentId: '',
      includeItemTypes: 'Audio',
      startIndex: 0,
      limit: limit,
      fields: _audioItemFields,
      sortBy: 'DatePlayed',
      sortOrder: 'Descending',
      extraQuery: const {'Filters': 'IsPlayed'},
    );
    return page.items;
  }

  /// 新建歌单，返回歌单 id；服务端不支持时抛错由调用方提示。
  Future<String> createPlaylist({
    required String userId,
    required String name,
  }) async {
    final body = await _postJson(
      '/Playlists',
      data: {'Name': name, 'UserId': userId, 'MediaType': 'Audio'},
    );
    return body['Id']?.toString() ?? '';
  }

  /// 把条目加入歌单。
  Future<void> addToPlaylist({
    required String userId,
    required String playlistId,
    required List<String> itemIds,
  }) async {
    await _postJson(
      '/Playlists/$playlistId/Items',
      query: {'UserId': userId, 'Ids': itemIds.join(',')},
    );
  }

  /// 歌词（Jellyfin 风格 `/Audio/{id}/Lyrics`；Emby 多数没有，
  /// 404 / 空都回空列表，界面不显示假歌词）。
  Future<List<({Duration? start, String text})>> fetchLyrics(
    String itemId,
  ) async {
    try {
      final body = await _getJson('/Audio/$itemId/Lyrics');
      final lines = body['Lyrics'];
      if (lines is! List) return const [];
      return [
        for (final line in lines)
          if (line is Map &&
              (line['Text']?.toString().trim().isNotEmpty ?? false))
            (
              start: line['Start'] is num
                  ? Duration(
                      microseconds: ((line['Start'] as num) / 10).round(),
                    )
                  : null,
              text: line['Text'].toString().trim(),
            ),
      ];
    } catch (e) {
      KazumiLogger().d('Emby lyrics unavailable for $itemId: $e');
      return const [];
    }
  }

  /// 音频直连地址（歌曲 / 有声书），见 embyAudioStreamUrl。
  String audioStreamUrl(String itemId, {String? mediaSourceId}) =>
      embyAudioStreamUrl(
        serverUrl: serverUrl,
        itemId: itemId,
        accessToken: accessToken,
        mediaSourceId: mediaSourceId,
      );

  // ------------------------------------------------------------ 播放上报

  /// 开始播放。服务端靠它把这条记进「正在播放」，也是续播进度的起点。
  Future<void> reportPlaybackStart({
    required String itemId,
    required String mediaSourceId,
    int positionTicks = 0,
    String? playSessionId,
    String playMethod = 'DirectStream',
  }) async {
    await _postJson(
      '/Sessions/Playing',
      data: {
        'ItemId': itemId,
        'MediaSourceId': mediaSourceId,
        'PositionTicks': positionTicks,
        'CanSeek': true,
        'IsPaused': false,
        'IsMuted': false,
        'PlayMethod': playMethod,
        if (playSessionId != null && playSessionId.isNotEmpty)
          'PlaySessionId': playSessionId,
      },
      ignoreErrors: true,
    );
  }

  /// 进度心跳。十秒一次，退出时再来一发 Stopped。
  Future<void> reportPlaybackProgress({
    required String itemId,
    required String mediaSourceId,
    required int positionTicks,
    bool isPaused = false,
    String? playSessionId,
    String playMethod = 'DirectStream',
  }) async {
    await _postJson(
      '/Sessions/Playing/Progress',
      data: {
        'ItemId': itemId,
        'MediaSourceId': mediaSourceId,
        'PositionTicks': positionTicks,
        'CanSeek': true,
        'IsPaused': isPaused,
        'IsMuted': false,
        'PlayMethod': playMethod,
        if (playSessionId != null && playSessionId.isNotEmpty)
          'PlaySessionId': playSessionId,
      },
      ignoreErrors: true,
    );
  }

  Future<void> reportPlaybackStopped({
    required String itemId,
    required String mediaSourceId,
    required int positionTicks,
    String? playSessionId,
    String playMethod = 'DirectStream',
  }) async {
    await _postJson(
      '/Sessions/Playing/Stopped',
      data: {
        'ItemId': itemId,
        'MediaSourceId': mediaSourceId,
        'PositionTicks': positionTicks,
        'PlayMethod': playMethod,
        if (playSessionId != null && playSessionId.isNotEmpty)
          'PlaySessionId': playSessionId,
      },
      ignoreErrors: true,
    );
  }

  /// 标记已看 / 未看。
  Future<void> setPlayed(
    String itemId,
    bool played, {
    required String userId,
  }) async {
    await _postJson(
      '/Users/$userId/PlayedItems/$itemId',
      method: played ? 'POST' : 'DELETE',
    );
  }

  /// 收藏 / 取消收藏。
  Future<void> setFavorite(
    String itemId,
    bool favorite, {
    required String userId,
  }) async {
    await _postJson(
      '/Users/$userId/FavoriteItems/$itemId',
      method: favorite ? 'POST' : 'DELETE',
    );
  }

  EmbyApiException _translate(DioException e) {
    final status = e.response?.statusCode;
    if (status == 401 || status == 403) {
      return EmbyApiException('登录状态已失效，请在服务器设置里重新登录', statusCode: status);
    }
    if (status == 404) {
      return EmbyApiException(
        '接口不存在，请确认地址填的是 Emby / Jellyfin 服务器根地址',
        statusCode: status,
      );
    }
    switch (e.type) {
      case DioExceptionType.badCertificate:
        return const EmbyApiException('证书校验失败。局域网自签证书的服务器，请在服务器设置里打开「允许自签证书」');
      case DioExceptionType.connectionTimeout:
        // 「连不上」和「连上了但不回话」是两回事，给用户的下一步动作也不同，
        // 原来三种超时共用一句「连接超时，服务器没响应」，等于什么都没说。
        return const EmbyApiException('连接超时：一直没连上服务器。检查地址、端口，或者换一条线路');
      case DioExceptionType.receiveTimeout:
        return const EmbyApiException('服务器连上了但一直没回数据，可能正在扫库或负载过高');
      case DioExceptionType.sendTimeout:
        return const EmbyApiException('上传请求超时，网络上行太慢');
      case DioExceptionType.connectionError:
        final reason = e.error?.toString() ?? '';
        if (reason.contains('HandshakeException')) {
          return const EmbyApiException(
            'TLS 握手被中断。多半是中间网络在拦，换个网络或打开「允许自签证书」再试',
          );
        }
        return const EmbyApiException('连不上服务器，请检查地址、端口和是否在同一局域网');
      default:
        return EmbyApiException(
          '请求失败${status == null ? '' : '（HTTP $status）'}',
          statusCode: status,
        );
    }
  }
}
