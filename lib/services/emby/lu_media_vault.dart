import 'dart:convert';

import 'package:XL/services/storage/secret_store.dart';
import 'package:XL/services/storage/settings_keys.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:dio/dio.dart';

/// 本地导入的一条视频。
///
/// kind 决定它归到资源库的哪张卡片下面：
/// - `local`   本地文件
/// - `private` 本地私密
/// - `gallery` 相册视频
/// - `link`    网络链接
class LuMediaEntry {
  const LuMediaEntry({
    required this.id,
    required this.name,
    required this.source,
    required this.kind,
    this.addedAt = 0,
  });

  final String id;
  final String name;

  /// 本地文件路径，或者网络链接。
  final String source;
  final String kind;
  final int addedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'source': source,
    'kind': kind,
    'addedAt': addedAt,
  };

  factory LuMediaEntry.fromJson(Map<String, dynamic> json) => LuMediaEntry(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    source: json['source']?.toString() ?? '',
    kind: json['kind']?.toString() ?? 'local',
    addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
  );
}

/// 一条备用线路（服务器表单里「备用线路」页新增的那种）。
///
/// 跟主线路的区别：**没有账号密码**。备用线路只是同一台服务器换了个
/// 地址（换个域名、走内网、走中转），登录态是跟着 server 走的，所以这里
/// 只存地址四件套 + 一个给人看的名字。
class LuBackupLine {
  const LuBackupLine({
    required this.id,
    this.name = '',
    this.host = '',
    this.path = '',
    this.port = 0,
    this.https = false,
  });

  final String id;
  final String name;
  final String host;
  final String path;
  final int port;
  final bool https;

  /// 线路列表里显示的名字。没填名字就退回主机名。
  String get displayName => name.isNotEmpty ? name : host;

  /// 拼出基址，规则跟 [LuVaultServer.baseUrl] 完全一致，别各写一套。
  String get baseUrl =>
      buildBaseUrl(host: host, path: path, port: port, https: https);

  LuBackupLine copyWith({
    String? name,
    String? host,
    String? path,
    int? port,
    bool? https,
  }) => LuBackupLine(
    id: id,
    name: name ?? this.name,
    host: host ?? this.host,
    path: path ?? this.path,
    port: port ?? this.port,
    https: https ?? this.https,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'path': path,
    'port': port,
    'https': https,
  };

  factory LuBackupLine.fromJson(Map<String, dynamic> json) => LuBackupLine(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    host: json['host']?.toString() ?? '',
    path: json['path']?.toString() ?? '',
    port: (json['port'] as num?)?.toInt() ?? 0,
    https: json['https'] == true,
  );
}

/// 主机 / 路径 / 端口 / https → `https://host:8096/path`。
///
/// 抽成顶层函数是因为主线路和备用线路必须拼得一模一样，不然「主线路能连、
/// 备用线路连不上」这种问题会查很久。
String buildBaseUrl({
  required String host,
  String path = '',
  int port = 0,
  bool https = false,
}) {
  if (host.isEmpty) return '';
  final scheme = https ? 'https' : 'http';
  final p = port > 0 ? ':$port' : '';
  var h = host.trim();
  if (h.startsWith('http://') || h.startsWith('https://')) {
    h = h.replaceFirst(RegExp(r'^https?://'), '');
  }
  h = h.replaceAll(RegExp(r'/$'), '');
  var suffix = path.trim();
  if (suffix.isNotEmpty && !suffix.startsWith('/')) suffix = '/$suffix';
  suffix = suffix.replaceAll(RegExp(r'/$'), '');
  return '$scheme://$h$p$suffix';
}

/// 资源库里添加的一台"服务器"（Emby / Jellyfin / WebDAV / 网盘…）。
///
/// 表里每一项都按设计稿的表单原样保存，即便某些类型暂时不能直接连，
/// 也先把用户填的东西留住。
class LuVaultServer {
  const LuVaultServer({
    required this.id,
    required this.type,
    this.name = '',
    this.note = '',
    this.host = '',
    this.path = '',
    this.port = 0,
    this.https = false,
    this.user = '',
    this.password = '',
    this.addedAt = 0,
    this.backupLines = const <LuBackupLine>[],
    this.reportProgress = true,
    this.strmDirect = false,
    this.unplayedReminderDays = 0,
  });

  final String id;

  /// `emby` / `jellyfin` / `plex` / `feiniu` / `webdav` / `smb` / `ftp` /
  /// `115` / `123` / `guangya` / `baidu` / `aliyun` / `onedrive` / `dropbox`
  final String type;
  final String name;
  final String note;
  final String host;
  final String path;
  final int port;

  /// 有没有勾 https。
  final bool https;
  final String user;
  final String password;
  final int addedAt;

  /// 备用线路。主线路连不上时按这个顺序依次顶上去。
  final List<LuBackupLine> backupLines;
  final bool reportProgress;
  final bool strmDirect;
  final int unplayedReminderDays;

  /// 真正能直连浏览的只有 WebDAV（含走 WebDAV 网关的网盘）。
  bool get isWebdav => type == 'webdav';

  /// Emby / Jellyfin 走 Emby 那套 API。
  bool get isEmbyLike =>
      type == 'emby' || type == 'jellyfin' || type == 'feiniu';

  String get displayName => name.isNotEmpty ? name : typeLabel;

  String get typeLabel => switch (type) {
    'emby' => 'Emby',
    'jellyfin' => 'Jellyfin',
    'plex' => 'Plex',
    'feiniu' => '飞牛影视',
    'webdav' => 'WebDAV',
    'smb' => 'SMB',
    'ftp' => 'FTP',
    '115' => '115网盘',
    '123' => '123云盘',
    'guangya' => '光鸭云盘',
    'baidu' => '百度网盘',
    'aliyun' => '阿里网盘',
    'onedrive' => 'OneDrive',
    'dropbox' => 'Dropbox',
    _ => '资源',
  };

  /// 拼出基础地址，例如 `https://host:8096/path`。
  String get baseUrl =>
      buildBaseUrl(host: host, path: path, port: port, https: https);

  /// 备用线路里能真正拼出地址的那些（空主机的直接跳过）。
  List<String> get backupUrls => [
    for (final line in backupLines)
      if (line.baseUrl.isNotEmpty) line.baseUrl,
  ];

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'name': name,
    'note': note,
    'host': host,
    'path': path,
    'port': port,
    'https': https,
    'user': user,
    'password': password,
    'addedAt': addedAt,
    'backupLines': [for (final line in backupLines) line.toJson()],
    'reportProgress': reportProgress,
    'strmDirect': strmDirect,
    'unplayedReminderDays': unplayedReminderDays,
  };

  LuVaultServer copyWith({
    String? name,
    String? note,
    String? host,
    String? path,
    int? port,
    bool? https,
    String? user,
    String? password,
    List<LuBackupLine>? backupLines,
    bool? reportProgress,
    bool? strmDirect,
    int? unplayedReminderDays,
  }) => LuVaultServer(
    id: id,
    type: type,
    name: name ?? this.name,
    note: note ?? this.note,
    host: host ?? this.host,
    path: path ?? this.path,
    port: port ?? this.port,
    https: https ?? this.https,
    user: user ?? this.user,
    password: password ?? this.password,
    addedAt: addedAt,
    backupLines: backupLines ?? this.backupLines,
    reportProgress: reportProgress ?? this.reportProgress,
    strmDirect: strmDirect ?? this.strmDirect,
    unplayedReminderDays: unplayedReminderDays ?? this.unplayedReminderDays,
  );

  /// 落 Hive 的 JSON：默认不带 password（密码在安全存储里，见
  /// SecretStore.vaultPasswordKey；Plex/Jellyfin 等类型同理）。
  /// 安全存储不可用时 [includePassword] 回退明文，避免凭据丢失。
  Map<String, dynamic> toStorageJson({bool includePassword = false}) => {
    ...toJson(),
    if (!includePassword) 'password': '',
  };

  factory LuVaultServer.fromJson(Map<String, dynamic> json) => LuVaultServer(
    id: json['id']?.toString() ?? '',
    type: json['type']?.toString() ?? 'emby',
    name: json['name']?.toString() ?? '',
    note: json['note']?.toString() ?? '',
    host: json['host']?.toString() ?? '',
    path: json['path']?.toString() ?? '',
    port: (json['port'] as num?)?.toInt() ?? 0,
    https: json['https'] == true,
    user: json['user']?.toString() ?? '',
    password: json['password']?.toString() ?? '',
    addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
    backupLines: [
      for (final item in (json['backupLines'] as List<dynamic>? ?? const []))
        if (item is Map) LuBackupLine.fromJson(Map<String, dynamic>.from(item)),
    ],
    reportProgress: json['reportProgress'] != false,
    strmDirect: json['strmDirect'] == true,
    unplayedReminderDays: (json['unplayedReminderDays'] as num?)?.toInt() ?? 0,
  );
}

/// 本地资源库：管「本地文件 / 本地私密 / 相册视频 / 网络链接」四类导入，
/// 以及资源库里自己添加的服务器（含 WebDAV / 网盘）。
///
/// 全部落在设置盒里（JSON 字符串），跟着 App 一起备份，不需要额外开盒。
class LuMediaVault {
  LuMediaVault._();

  static final LuMediaVault instance = LuMediaVault._();

  static const _entriesKey = SettingKey<String>(
    'luVaultMediaEntries',
    '[]',
    group: SettingGroup.emby,
  );

  static const _serversKey = SettingKey<String>(
    'luVaultServers',
    '[]',
    group: SettingGroup.misc,
  );

  List<LuMediaEntry> _entries = const <LuMediaEntry>[];
  List<LuVaultServer> _servers = const <LuVaultServer>[];

  bool _loaded = false;

  void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    try {
      final rawEntries = GStorage.getSetting(_entriesKey);
      _entries = (jsonDecode(rawEntries) as List<dynamic>? ?? [])
          .map((e) => LuMediaEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      _entries = const <LuMediaEntry>[];
    }
    try {
      final rawServers = GStorage.getSetting(_serversKey);
      _servers = (jsonDecode(rawServers) as List<dynamic>? ?? [])
          .map((e) => LuVaultServer.fromJson(e as Map<String, dynamic>))
          .map(
            (server) => server.password.isNotEmpty
                ? server
                : server.copyWith(
                    password:
                        SecretStore.cached(
                          SecretStore.vaultPasswordKey(server.id),
                        ) ??
                        '',
                  ),
          )
          .toList();
    } catch (_) {
      _servers = const <LuVaultServer>[];
    }
  }

  Future<void> _saveEntries() async {
    await GStorage.putSetting(
      _entriesKey,
      jsonEncode(_entries.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _saveServers() async {
    final stored = <Map<String, dynamic>>[];
    for (final server in _servers) {
      final ok = await SecretStore.write(
        SecretStore.vaultPasswordKey(server.id),
        server.password,
      );
      stored.add(server.toStorageJson(includePassword: !ok));
    }
    await GStorage.putSetting(_serversKey, jsonEncode(stored));
  }

  List<LuMediaEntry> entriesOf(String kind) {
    _ensureLoaded();
    return _entries.where((e) => e.kind == kind).toList()
      ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
  }

  /// 备份导入后强制重读（设置盒被外部改写时内存缓存已过期）。
  void reload() {
    _loaded = false;
    _ensureLoaded();
  }

  List<LuVaultServer> get servers {
    _ensureLoaded();
    return List.unmodifiable(_servers);
  }

  /// 加一批（去重：同一 source + kind 只留一条，但刷新时间）。
  Future<void> addEntries(
    String kind,
    List<({String name, String source})> items,
  ) async {
    _ensureLoaded();
    final list = List<LuMediaEntry>.from(_entries);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final it in items) {
      list.removeWhere((e) => e.kind == kind && e.source == it.source);
      list.add(
        LuMediaEntry(
          id: '$kind-${now.hashCode}-${list.length}',
          name: it.name,
          source: it.source,
          kind: kind,
          addedAt: now,
        ),
      );
    }
    _entries = list;
    await _saveEntries();
  }

  Future<void> removeEntry(LuMediaEntry entry) async {
    _ensureLoaded();
    _entries = List.of(_entries)..removeWhere((e) => e.id == entry.id);
    await _saveEntries();
  }

  Future<void> saveServer(LuVaultServer server) async {
    _ensureLoaded();
    final list = List<LuVaultServer>.from(_servers)
      ..removeWhere((s) => s.id == server.id);
    list.add(server);
    _servers = list;
    await _saveServers();
  }

  Future<void> removeServer(String id) async {
    _ensureLoaded();
    _servers = List.of(_servers)..removeWhere((s) => s.id == id);
    await SecretStore.delete(SecretStore.vaultPasswordKey(id));
    await _saveServers();
  }
}

/// WebDAV 上列出来的一项。
class WebDavEntry {
  const WebDavEntry({
    required this.name,
    required this.href,
    required this.isDirectory,
  });

  final String name;
  final String href;
  final bool isDirectory;
}

/// 极简 WebDAV 客户端：只做列目录（PROPFIND），够资源库挑视频用了。
class LuWebDavClient {
  LuWebDavClient({required this.baseUrl, this.user = '', this.password = ''});

  final String baseUrl;
  final String user;
  final String password;

  Dio? _dio;

  Dio get _client {
    _dio ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        headers: {
          if (user.isNotEmpty)
            'Authorization':
                'Basic ${base64Encode(utf8.encode('$user:$password'))}',
        },
        validateStatus: (code) => code != null && code < 500,
      ),
    );
    return _dio!;
  }

  /// baseUrl 里的路径前缀（已解码、去掉尾斜杠），如 `/dav`；
  /// base 是主机根时为空串。
  String get _basePath {
    final raw = Uri.tryParse(baseUrl)?.path ?? '';
    final decoded = _tryDecode(raw).replaceAll(RegExp(r'/$'), '');
    return decoded == '/' ? '' : decoded;
  }

  static String _tryDecode(String value) {
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  /// 把各种形态的路径归一成「主机上的绝对路径」（已解码、带 base 前缀）。
  ///
  /// 调用方传进来的有三种：根目录 '' / '/'、相对 base 的子路径、
  /// 以及 PROPFIND 返回的 href——href 本身已经含 base 前缀
  /// （如 base=`https://host/dav` 时 href=`/dav/Movies/`），
  /// 直接 `$baseUrl$href` 就会拼出 `/dav/dav/Movies/` 双前缀。
  /// 这里先判断 href 是否已带前缀，带了就原样用，没带才补。
  String _resolvePath(String subPath) {
    var path = subPath.trim();
    // href 有时是完整 URL，只取它的 path。
    if (path.startsWith('http://') || path.startsWith('https://')) {
      path = _tryDecode(Uri.tryParse(path)?.path ?? '');
    }
    final base = _basePath;
    if (path.isEmpty || path == '/') {
      return base.isEmpty ? '/' : '$base/';
    }
    if (!path.startsWith('/')) path = '/$path';
    if (base.isEmpty) return path;
    if (path == base || path.startsWith('$base/')) return path;
    // 没带前缀的绝对路径（反代把前缀剥掉了）或相对路径，都补到 base 下。
    return '$base$path';
  }

  /// 列目录。`subPath` 传 '' / '/' 是 base 根目录；传子目录时
  /// 既可传相对路径，也可直接传条目的 href（已含 base 前缀也不会重复拼）。
  Future<List<WebDavEntry>> list(String subPath) async {
    final path = _resolvePath(subPath);
    final uri = Uri.parse(baseUrl);
    final url = uri.replace(path: path).toString();

    final Response<String> resp;
    try {
      resp = await _client.request<String>(
        url,
        options: Options(
          method: 'PROPFIND',
          headers: {'Depth': '1'},
          responseType: ResponseType.plain,
        ),
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      throw Exception(
        code == null
            ? 'WebDAV 连接失败：${e.message ?? e.type.name}'
            : 'WebDAV 列目录失败（HTTP $code）',
      );
    }
    // validateStatus 放行了 <500，401/403/404 都会走到这里；
    // 不校验就会把错误页解析成空目录，误报「连接成功 / 目录是空的」。
    final code = resp.statusCode ?? 0;
    if (code == 401 || code == 403) {
      throw Exception('WebDAV 认证失败（HTTP $code），检查账号密码');
    }
    if (code < 200 || code >= 300) {
      throw Exception('WebDAV 列目录失败（HTTP $code），检查地址路径');
    }
    final body = resp.data ?? '';
    // 207 之外还可能是反代/登录页的 200 HTML，那不是 WebDAV 目录。
    if (!body.toLowerCase().contains('multistatus')) {
      throw Exception('对方返回的不是 WebDAV 目录（HTTP $code），检查地址路径');
    }
    return _parse(body, path);
  }

  /// 把 PROPFIND 的 XML 拆成条目。这里不引 xml 包，用正则就够了：
  /// 只需要 href 和它对应的 `<d:collection/>`（目录）标记。
  /// 命名空间前缀各家不一（d: / D: / 无前缀），正则不绑死前缀。
  List<WebDavEntry> _parse(String xml, String requestedPath) {
    final result = <WebDavEntry>[];
    final blocks = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>([\s\S]*?)'
      r'</(?:[A-Za-z0-9_-]+:)?response>',
      caseSensitive: false,
    ).allMatches(xml);
    for (final m in blocks) {
      final block = m.group(1) ?? '';
      final hrefMatch = RegExp(
        r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>([\s\S]*?)'
        r'</(?:[A-Za-z0-9_-]+:)?href>',
        caseSensitive: false,
      ).firstMatch(block);
      if (hrefMatch == null) continue;
      var rawHref = hrefMatch.group(1)!.trim();
      // href 里的 XML 实体先还原，再做百分号解码。
      rawHref = rawHref
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&apos;', "'")
          .replaceAll('&amp;', '&');
      final isDir = RegExp(
        r'<(?:[A-Za-z0-9_-]+:)?collection(?:\s*/>|\b[^>]*>)',
        caseSensitive: false,
      ).hasMatch(block);

      // 归一成带 base 前缀的绝对路径，后续进子目录 / 播放都不会再拼错。
      // 相对 href 是相对当前请求目录的，先补到请求目录下再归一。
      final String href;
      if (rawHref.startsWith('http://') ||
          rawHref.startsWith('https://') ||
          rawHref.startsWith('/')) {
        href = _resolvePath(_tryDecode(rawHref));
      } else {
        final dir = requestedPath.endsWith('/')
            ? requestedPath
            : '$requestedPath/';
        href = _resolvePath('$dir${_tryDecode(rawHref)}');
      }

      // 去掉自己这一级（请求目录本身），只留子项。
      if (_isSelf(href, requestedPath)) continue;
      final name = href
          .replaceAll(RegExp(r'/$'), '')
          .split('/')
          .where((s) => s.isNotEmpty)
          .lastOrNull;
      if (name == null || name.isEmpty) continue;
      result.add(WebDavEntry(name: name, href: href, isDirectory: isDir));
    }
    result.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return result;
  }

  bool _isSelf(String href, String requestedPath) {
    String norm(String p) => p.replaceAll(RegExp(r'/$'), '');
    final cur = norm(href);
    // 请求目录本身，或 base 根（子目录列表里偶尔也会带上父级）。
    return cur.isEmpty || cur == norm(requestedPath) || cur == _basePath;
  }

  /// 视频文件的可播地址。
  ///
  /// 需要账号密码的 WebDAV 没法给 media_kit 塞 header，所以把凭据编进 URL
  /// 的 userinfo 段——ffmpeg/libmpv 认这种写法。
  String playableUrl(WebDavEntry entry) {
    final uri = Uri.parse(baseUrl);
    // href 已含 base 前缀时原样用，没含才补，避免双前缀 / 丢前缀。
    final path = _resolvePath(entry.href);
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    final port = uri.hasPort ? ':${uri.port}' : '';
    final encodedPath = Uri(path: path).path;
    if (user.isEmpty) {
      return '${uri.scheme}://$host$port$encodedPath';
    }
    final encUser = Uri.encodeComponent(user);
    final encPass = Uri.encodeComponent(password);
    return '${uri.scheme}://$encUser:$encPass@$host$port$encodedPath';
  }
}
