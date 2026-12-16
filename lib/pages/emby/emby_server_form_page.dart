import 'dart:async';

import 'package:flutter/material.dart';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/pages/emby/emby_backup_lines.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/pages/emby/emby_sheet_fields.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/services/emby/emby_discovery.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/auth/plex_jellyfin_auth.dart';
import 'package:XL/services/auth/provider_auth.dart';
import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/services/emby/server_import_parser.dart';
import 'package:XL/services/emby/server_latency.dart';
import 'package:XL/services/storage/storage.dart';

/// 唯一的 Emby / Jellyfin 导入与编辑表单——底部玻璃面板。
///
/// 资源库导入、Emby 服务器列表新增/编辑、扫码预填都走这里，
/// 不再保留另一套整页「添加服务器」表单。
///
/// 按 #6~#11 五张设计稿做的：
///   Emby / Jellyfin：名称备注 → 服务器地址（主机/路径/端口/https）→ 登录信息
///   → 备用线路 / 高级设置（展开里面才是 STRM 开关）→（无 iCloud 行）
///   WebDAV：端口是 `Port (可选)`，底下多一张「自动生成预览图」卡 + 风控提示
///   SMB：只有主机 + 端口 445，卡下写「支持 SMB2 和 SMB3 协议」
///   FTP：主机 + 路径 + 端口 21
///
/// Emby / Jellyfin 点保存会真的去 `AuthenticateByName`，登不上就不入库。
/// Batch F：Plex 点「浏览器授权登录」走官方 PIN 流程选服务器入库；
/// Jellyfin 可走 Quick Connect（应用内浏览器打开服务器 Web 输码）；
/// 飞牛/WebDAV/SMB/FTP 没有 OAuth 网站，保持凭据表单；Emby 不动。
Future<LuVaultServer?> showEmbyServerSheet(
  BuildContext context, {
  required String type,
  LuVaultServer? existing,

  /// 扫码预填：只填字段，不当编辑处理（保存时生成新 id）。
  LuVaultServer? prefill,

  /// 从 Emby 服务器列表编辑时传入。地址和账号未变且密码留空时，
  /// 沿用已保存 Token，不强迫用户重填密码。
  EmbyServer? existingEmbyServer,
}) {
  return showModalBottomSheet<LuVaultServer>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.30),
    // 弹层进出走弹簧感曲线，不瞬间蹦出来；材质在 _ServerSheet 里
    // 跟随液态玻璃总开关（玻璃=模糊透底，关=优化实色）。
    sheetAnimationStyle: luSheetAnimationStyle(context),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.94,
      child: _ServerSheet(
        type: type,
        existing: existing,
        prefill: prefill,
        existingEmbyServer: existingEmbyServer,
      ),
    ),
  );
}

class _ServerSheet extends StatefulWidget {
  const _ServerSheet({
    required this.type,
    this.existing,
    this.prefill,
    this.existingEmbyServer,
  });

  final String type;
  final LuVaultServer? existing;
  final LuVaultServer? prefill;
  final EmbyServer? existingEmbyServer;

  @override
  State<_ServerSheet> createState() => _ServerSheetState();
}

class _ServerSheetState extends State<_ServerSheet> {
  late final TextEditingController _name;
  late final TextEditingController _note;
  late final TextEditingController _host;
  late final TextEditingController _path;
  late final TextEditingController _port;
  late final TextEditingController _user;
  late final TextEditingController _password;

  bool _https = false;
  bool _allowBadCertificate = false;
  bool _obscure = true;
  bool _strm = false;
  bool _reportProgress = true;
  int _reminderDays = 0;
  bool _probing = false;
  bool _portTouched = false;
  String _latencyLabel = '';
  Timer? _probeTimer;
  Timer? _latencyTimer;
  bool _advanced = false;
  bool _preview = true;
  bool _busy = false;
  bool _authCancelled = false;
  String _quickConnectCode = '';
  String _message = '';
  bool _failed = false;

  /// 备用线路。在「备用线路」页里增删，保存服务器时一起落盘。
  List<LuBackupLine> _lines = const <LuBackupLine>[];

  static const Map<String, int> _defaultPort = {
    'emby': 8096,
    'jellyfin': 8096,
    'smb': 445,
    'ftp': 21,
    'plex': 32400,
    'feiniu': 5666,
  };

  String get _type => widget.type;

  /// 有「路径 / https / 备用线路 / 高级设置」的只有这几类。
  bool get _hasPath => _type != 'smb';
  bool get _hasHttps =>
      _type == 'emby' ||
      _type == 'jellyfin' ||
      _type == 'feiniu' ||
      _type == 'webdav';
  bool get _hasAdvanced =>
      _type == 'emby' || _type == 'jellyfin' || _type == 'feiniu';
  bool get _hasPreview => _type == 'webdav';
  bool get _isEmbyLike =>
      _type == 'emby' || _type == 'jellyfin' || _type == 'feiniu';

  String get _title => LuVaultServer(id: '', type: _type).typeLabel;

  @override
  void initState() {
    super.initState();
    final e = widget.existing ?? widget.prefill;
    _name = TextEditingController(text: e?.name ?? '');
    _note = TextEditingController(text: e?.note ?? '');
    _host = TextEditingController(text: e?.host ?? '');
    _path = TextEditingController(text: e?.path ?? '');
    // 编辑已有服务器时 port=0 是「反代无端口」的明确语义，必须保留空，
    // 不能回填默认 8096 把地址改坏；只有新建才预填默认端口（提示不变）。
    final editing = widget.existing != null;
    _port = TextEditingController(
      text: (e?.port ?? 0) > 0
          ? '${e!.port}'
          : (editing
                ? ''
                : ((_defaultPort[_type] ?? 0) > 0
                      ? '${_defaultPort[_type]}'
                      : '')),
    );
    _user = TextEditingController(text: e?.user ?? '');
    _password = TextEditingController(text: e?.password ?? '');
    _https = e?.https ?? false;
    _allowBadCertificate =
        widget.existingEmbyServer?.allowBadCertificate ??
        GStorage.getSetting(SettingsKeys.allowBadCertificates);
    _lines = List<LuBackupLine>.of(e?.backupLines ?? const <LuBackupLine>[]);
    _strm = e?.strmDirect ?? false;
    _reportProgress = e?.reportProgress ?? true;
    _reminderDays = e?.unplayedReminderDays ?? 0;
    // 编辑时端口（含空=无端口）都是用户已定的，自动探测不许再注入。
    _portTouched = editing || (e?.port ?? 0) > 0;
    // 扫码 prefill 已填好字段，剪贴板自动导入不许覆盖它。
    if (widget.existing == null &&
        widget.existingEmbyServer == null &&
        widget.prefill == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_importClipboard(auto: true));
      });
    }
    _latencyTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_host.text.trim().isNotEmpty) unawaited(_refreshLatency());
    });
    if (_host.text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_refreshLatency());
      });
    }
  }

  bool _discovering = false;
  List<DiscoveredServer> _discovered = const [];

  Future<void> _discoverLan() async {
    if (_discovering) return;
    setState(() {
      _discovering = true;
      _discovered = const [];
      _message = '正在局域网里找服务器…';
      _failed = false;
    });
    final found = await discoverEmbyServers();
    if (!mounted) return;
    setState(() {
      _discovering = false;
      _discovered = found;
      _failed = found.isEmpty;
      _message = found.isEmpty
          ? '局域网里没发现服务器，确认手机和服务器在同一 Wi-Fi'
          : '发现 ${found.length} 台，点一台填入';
    });
  }

  void _applyDiscovered(DiscoveredServer server) {
    final parsed = parseServerImportText(server.address);
    setState(() {
      if (_name.text.trim().isEmpty) _name.text = server.name;
      if (parsed.hasServer) {
        _host.text = parsed.host;
        _path.text = parsed.path;
        if (parsed.port > 0) {
          _port.text = '${parsed.port}';
          _portTouched = true;
        }
        if (parsed.https != null) _https = parsed.https!;
      }
      _failed = false;
      _message = '已填入 ${server.name}，填账号密码后连接';
    });
    unawaited(_refreshLatency());
  }

  Future<void> _importClipboard({bool auto = false}) async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty) {
        if (!auto && mounted) {
          setState(() {
            _failed = true;
            _message = '剪贴板里没有可识别的服务器信息';
          });
        }
        return;
      }
      final parsed = parseServerImportText(text);
      if (!parsed.hasAny) {
        if (!auto && mounted) {
          setState(() {
            _failed = true;
            _message = '剪贴板内容里没识别到服务器地址';
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        if (parsed.name.isNotEmpty) _name.text = parsed.name;
        if (parsed.note.isNotEmpty) _note.text = parsed.note;
        if (parsed.hasServer) {
          _host.text = parsed.host;
          _path.text = parsed.path;
          if (parsed.port > 0) {
            _port.text = '${parsed.port}';
            _portTouched = true;
          } else if (widget.existing != null) {
            // 编辑时粘进来的地址没端口 = 反代无端口，保留空、不探测注入。
            _port.text = '';
            _portTouched = true;
          } else {
            _portTouched = false;
          }
          if (parsed.https != null) _https = parsed.https!;
        }
        if (parsed.user.isNotEmpty) _user.text = parsed.user;
        if (parsed.password.isNotEmpty) _password.text = parsed.password;
        if (parsed.backupLines.isNotEmpty) {
          final existing = _lines.map((line) => line.baseUrl).toSet();
          _lines = [
            ..._lines,
            for (final line in parsed.backupLines)
              if (!existing.contains(line.baseUrl)) line,
          ];
        }
        _failed = false;
        _message = parsed.backupLines.isEmpty
            ? '已从剪贴板识别并填入'
            : '已从剪贴板识别主线路和 ${parsed.backupLines.length} 条备用线路';
      });
      if (parsed.hasServer) unawaited(_detectPortAndLatency());
    } catch (_) {
      if (!auto && mounted) {
        setState(() {
          _failed = true;
          _message = '读取剪贴板失败，请手动粘贴到地址栏';
        });
      }
    }
  }

  void _onHostChanged(String value) {
    final parsed = parseServerImportText(value);
    if (parsed.hasServer &&
        (value.contains('://') || value.contains('/') || value.contains('@'))) {
      _host.text = parsed.host;
      _host.selection = TextSelection.collapsed(offset: _host.text.length);
      if (parsed.path.isNotEmpty) _path.text = parsed.path;
      if (parsed.port > 0) {
        _port.text = '${parsed.port}';
        _portTouched = true;
      } else if (widget.existing != null && value.contains('://')) {
        // 编辑时粘贴完整 URL 且没带端口 = 反代无端口，别留着旧端口。
        _port.text = '';
        _portTouched = true;
      }
      if (parsed.https != null) setState(() => _https = parsed.https!);
      if (parsed.user.isNotEmpty && _user.text.isEmpty) {
        _user.text = parsed.user;
      }
      if (parsed.password.isNotEmpty && _password.text.isEmpty) {
        _password.text = parsed.password;
      }
    }
    if (mounted) setState(() {});
    _probeTimer?.cancel();
    _probeTimer = Timer(const Duration(milliseconds: 650), () {
      unawaited(_detectPortAndLatency());
    });
  }

  Future<void> _detectPortAndLatency() async {
    final host = _host.text.trim();
    final pathSnapshot = _path.text.trim();
    final httpsSnapshot = _https;
    if (host.isEmpty || !_isEmbyLike || _probing) return;
    setState(() {
      _probing = true;
      _latencyLabel = '识别端口中…';
    });
    try {
      // 端口已被用户定下（含主动清空=反代无端口）就只测延迟，
      // 不许探测结果把空端口又填上 443/8096。
      if (_portTouched) {
        await _refreshLatency();
        return;
      }
      final detected = await detectServerEndpoint(
        host: host,
        path: pathSnapshot,
        preferHttps: httpsSnapshot,
        allowBadCertificate: _allowBadCertificate,
      );
      if (!mounted) return;
      // 探测期间用户改了 host/path/https：结果是旧地址的，丢弃，
      // 不能把旧探测的端口/https 写进新地址。
      if (_host.text.trim() != host ||
          _path.text.trim() != pathSnapshot ||
          _https != httpsSnapshot) {
        return;
      }
      if (detected == null) {
        setState(() => _latencyLabel = '未识别到可用端口');
        return;
      }
      setState(() {
        _https = detected.https;
        _port.text = '${detected.port}';
        _latencyLabel = detected.latency.label;
        if (_name.text.trim().isEmpty &&
            detected.latency.serverName.isNotEmpty) {
          _name.text = detected.latency.serverName;
        }
      });
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _refreshLatency() async {
    final host = _host.text.trim();
    if (host.isEmpty || !_isEmbyLike) return;
    final urls = <String>[
      buildBaseUrl(
        host: host,
        path: _path.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? 0,
        https: _https,
      ),
      for (final line in _lines) line.baseUrl,
    ].where((url) => url.isNotEmpty).toList();
    if (urls.isEmpty) return;
    final results = await Future.wait([
      for (final url in urls)
        measureServerLatency(url, allowBadCertificate: _allowBadCertificate),
    ]);
    if (!mounted) return;
    // 测延迟期间 host 变了，旧结果不许覆盖新地址的标签。
    if (_host.text.trim() != host) return;
    final main = results.first;
    final reachable = results.where((r) => r.reachable).toList()
      ..sort(
        (a, b) => (a.duration ?? Duration.zero).compareTo(
          b.duration ?? Duration.zero,
        ),
      );
    setState(() {
      _latencyLabel = main.reachable
          ? main.label
          : (reachable.isEmpty
                ? '不可达'
                : '主线路不可达 · 备用 ${reachable.first.label}');
    });
  }

  /// 打开「备用线路」页。那边的增删会实时回写 [_lines]，下滑关掉也不会丢。
  Future<void> _openLines() async {
    await showBackupLinesSheet(
      context,
      lines: _lines,
      onChanged: (lines) {
        if (!mounted) return;
        setState(() => _lines = lines);
      },
    );
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    _latencyTimer?.cancel();
    _name.dispose();
    _note.dispose();
    _host.dispose();
    _path.dispose();
    _port.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    // SMB/FTP 暂不支持直连、Plex 手动填主机也不会真的连上：
    // 明确阻止假保存，不留一个点开只能报错的死条目。入口保留（设计稿），
    // 但保存时说清楚。Plex 请走上方浏览器授权；已授权的 Plex 编辑可保存。
    if (_type == 'smb' || _type == 'ftp') {
      setState(() {
        _failed = true;
        _message =
            '${_title} 暂不支持直连，保存了也打不开。请在 NAS/服务器上开启 WebDAV 后用 WebDAV 添加。';
      });
      return;
    }
    if (_type == 'plex' && widget.existing == null) {
      setState(() {
        _failed = true;
        _message = 'Plex 手动填主机无法登录，请用上方「浏览器授权登录 Plex」。';
      });
      return;
    }
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() {
        _failed = true;
        _message = '请先填主机地址';
      });
      return;
    }

    setState(() {
      _busy = true;
      _failed = false;
      _message = '';
    });

    final server = LuVaultServer(
      id:
          widget.existing?.id ??
          widget.existingEmbyServer?.id ??
          'vault-${DateTime.now().millisecondsSinceEpoch}',
      type: _type,
      name: _name.text.trim(),
      note: _note.text.trim(),
      host: host,
      path: _path.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? 0,
      https: _https,
      user: _user.text.trim(),
      password: _password.text,
      addedAt: (widget.existing?.addedAt ?? 0) > 0
          ? widget.existing!.addedAt
          : DateTime.now().millisecondsSinceEpoch,
      backupLines: _lines,
      reportProgress: _reportProgress,
      strmDirect: _strm,
      unplayedReminderDays: _reminderDays,
    );

    if (_isEmbyLike) {
      try {
        final existingEmby = widget.existingEmbyServer;
        final bool reuseToken =
            existingEmby != null &&
            existingEmby.url == server.baseUrl &&
            existingEmby.userName == server.user &&
            server.password.isEmpty;
        if (existingEmby != null && server.password.isEmpty && !reuseToken) {
          throw const EmbyApiException('地址或账号已修改，请重新填写密码登录');
        }

        final String serverName;
        final String userId;
        final String userName;
        final String accessToken;
        if (reuseToken) {
          serverName = existingEmby.name;
          userId = existingEmby.userId;
          userName = existingEmby.userName;
          accessToken = existingEmby.accessToken;
        } else {
          // 备用线路也交给客户端：主线路连不上时登录会自动换到下一条，
          // 用户不用先把主线路改对才能存。
          final client = EmbyClient(
            serverUrl: server.baseUrl,
            backupUrls: server.backupUrls,
            allowBadCertificate: _allowBadCertificate,
            deviceId: EmbyService.instance.deviceId,
          );
          try {
            final auth = await client.authenticate(
              username: server.user,
              password: server.password,
            );
            serverName = auth.serverName;
            userId = auth.userId;
            userName = auth.userName;
            accessToken = auth.accessToken;
          } finally {
            client.close();
          }
        }
        await EmbyService.instance.upsert(
          EmbyServer(
            id: server.id,
            name: server.name.isEmpty ? serverName : server.name,
            url: server.baseUrl,
            userId: userId,
            userName: userName,
            accessToken: accessToken,
            allowBadCertificate: _allowBadCertificate,
            backupUrls: server.backupUrls,
          ),
        );
        await EmbyService.instance.setActive(server.id);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _failed = true;
          _message = '连接失败：${e.toString().split('\n').first}';
        });
        return;
      }
    }

    if (_type == 'webdav') {
      try {
        await LuWebDavClient(
          baseUrl: server.baseUrl,
          user: server.user,
          password: server.password,
        ).list('/');
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _failed = true;
          _message = 'WebDAV 连接校验失败：${e.toString().split('\n').first}';
        });
        return;
      }
    }

    await LuMediaVault.instance.saveServer(server);

    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = false;
      _message = _isEmbyLike ? '连接成功' : '已保存';
    });
    await Future<void>.delayed(const Duration(milliseconds: 260));
    if (mounted) Navigator.of(context).maybePop(server);
  }

  /// Plex 浏览器授权：官方 PIN 流程 → 选服务器 → 入库并关卡片。
  Future<void> _plexBrowserLogin() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _authCancelled = false;
      _failed = false;
      _message = '正在打开 Plex 登录页…';
    });
    try {
      final login = await PlexAuth.browserLogin(
        onStatus: (status) {
          if (mounted) setState(() => _message = status);
        },
        isCancelled: () => _authCancelled,
      );
      if (!mounted) return;
      if (login.servers.isEmpty) {
        throw ProviderAuthException(
          'Plex 登录成功（${login.username}），但账号下没有可用的 Plex Media Server',
        );
      }
      PlexServerChoice? choice = login.servers.first;
      if (login.servers.length > 1) {
        choice = await showModalBottomSheet<PlexServerChoice>(
          context: context,
          builder: (sheetContext) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(title: Text('选择 Plex 服务器')),
                for (final server in login.servers)
                  ListTile(
                    leading: const Icon(Icons.dns_rounded),
                    title: Text(server.name),
                    subtitle: Text(
                      '${server.owned ? '我的服务器' : '共享服务器'} · ${server.bestConnection}',
                    ),
                    onTap: () => Navigator.of(sheetContext).pop(server),
                  ),
              ],
            ),
          ),
        );
      }
      if (choice == null) {
        if (mounted) {
          setState(() {
            _busy = false;
            _message = '已取消选择服务器';
          });
        }
        return;
      }
      final chosen = choice;
      final saved = await PlexAuth.saveServer(login, chosen);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = false;
        _message = 'Plex 登录成功 · ${chosen.name}';
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (mounted) Navigator.of(context).maybePop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
        _message = e.toString();
      });
    }
  }

  /// Jellyfin Quick Connect：需要先填主机地址；码显示在卡片上，
  /// 同时应用内浏览器打开服务器 Web 端输码授权。
  Future<void> _jellyfinQuickConnect() async {
    FocusScope.of(context).unfocus();
    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() {
        _failed = true;
        _message = '请先填 Jellyfin 服务器主机地址，再用 Quick Connect';
      });
      return;
    }
    final baseUrl = buildBaseUrl(
      host: host,
      path: _path.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? 0,
      https: _https,
    );
    setState(() {
      _busy = true;
      _authCancelled = false;
      _failed = false;
      _quickConnectCode = '';
      _message = '正在发起 Quick Connect…';
    });
    try {
      final id =
          widget.existing?.id ??
          'vault-${DateTime.now().millisecondsSinceEpoch}';
      final server = await JellyfinQuickConnect.browserLogin(
        serverUrl: baseUrl,
        serverId: id,
        displayName: _name.text.trim().isEmpty ? 'Jellyfin' : _name.text.trim(),
        onCode: (code) {
          if (mounted) {
            setState(() {
              _quickConnectCode = code;
              _message =
                  '在打开的 Jellyfin 页面登录后，'
                  '到「设置 → Quick Connect」输入这个码：$code';
            });
          }
        },
        isCancelled: () => _authCancelled,
      );
      await LuMediaVault.instance.saveServer(
        LuVaultServer(
          id: id,
          type: 'jellyfin',
          name: server.name,
          note: _note.text.trim(),
          host: host,
          path: _path.text.trim(),
          port: int.tryParse(_port.text.trim()) ?? 0,
          https: _https,
          user: server.userName,
          addedAt: DateTime.now().millisecondsSinceEpoch,
          backupLines: _lines,
        ),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = false;
        _message = 'Jellyfin 登录成功 · ${server.userName}';
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
        _message = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);

    // 双材质：玻璃开时整张表单是模糊透底的玻璃板，关时是优化实色，
    // 布局/字段完全一致。LuGlassBuilder 保证开着表单拨总开关也即时换。
    return LuGlassBuilder(
      builder: (context, glass) => Material(
        color: glass.enabled
            ? LuColors.page(context).withValues(alpha: dark ? 0.58 : 0.72)
            : LuColors.page(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        clipBehavior: Clip.antiAlias,
        child: BackdropFilter(
          filter: glass.enabled
              ? ImageFilter.blur(sigmaX: 24, sigmaY: 24)
              : ImageFilter.blur(sigmaX: 0, sigmaY: 0),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: dark
                    ? const [Color(0xFF171A21), Color(0xFF101216)]
                    : [
                        LuSurfacePalette.lightPage.withValues(
                          alpha: glass.enabled ? 0.78 : 1,
                        ),
                        LuSurfacePalette.lightCard.withValues(
                          alpha: glass.enabled ? 0.72 : 1,
                        ),
                      ],
              ),
            ),
            child: Column(
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 38,
                  height: 5,
                  decoration: BoxDecoration(
                    color: LuColors.ink3(context).withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                SheetTopBar(
                  title:
                      '${widget.existing == null && widget.existingEmbyServer == null ? '添加' : '编辑'} $_title',
                  busy: _busy,
                  closeIcon: Icons.close_rounded,
                  trailingIcon: Icons.content_paste_go_rounded,
                  onTrailing: () => unawaited(_importClipboard()),
                  onClose: () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 34),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
                        child: Row(
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: LuColors.cardRaised(context),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: LuColors.hair(context),
                                ),
                              ),
                              child: Transform.rotate(
                                angle: 0.785398,
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF52B54B),
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Transform.rotate(
                                    angle: -0.785398,
                                    child: const Icon(
                                      Icons.play_arrow_rounded,
                                      size: 22,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _title,
                                    style: TextStyle(
                                      fontSize: 25,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.3,
                                      color: LuColors.ink(context),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _isEmbyLike
                                        ? '媒体库、元数据与播放进度'
                                        : '填写连接信息后保存到资源库',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: LuColors.ink2(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_isEmbyLike) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _discovering ? null : _discoverLan,
                                icon: _discovering
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.wifi_find_rounded,
                                        size: 18,
                                      ),
                                label: Text(_discovering ? '发现中…' : '局域网发现'),
                              ),
                              for (final server in _discovered)
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.dns_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    '${server.name} · ${server.address}',
                                  ),
                                  onPressed: () => _applyDiscovered(server),
                                ),
                            ],
                          ),
                        ),
                      ],
                      SheetGroup(
                        dark: dark,
                        children: [
                          SheetFieldRow(
                            dark: dark,
                            label: '名称',
                            hint: _title,
                            controller: _name,
                          ),
                          SheetFieldRow(
                            dark: dark,
                            label: '备注',
                            hint: '到期时间、账号归属…',
                            controller: _note,
                          ),
                          if (_type == 'plex') ...[
                            SheetGroupLabel(dark: dark, text: '浏览器授权'),
                            SizedBox(
                              height: 50,
                              child: FilledButton.icon(
                                onPressed: _busy ? null : _plexBrowserLogin,
                                icon: const Icon(
                                  Icons.open_in_browser_rounded,
                                  size: 19,
                                ),
                                label: const Text('浏览器授权登录 Plex'),
                              ),
                            ),
                            SheetHint(
                              dark: dark,
                              text:
                                  '点击后在应用内打开 Plex 官方登录页，授权后自动返回，'
                                  '再选择要添加的服务器。无需填主机和密码。',
                            ),
                            if (_busy)
                              TextButton(
                                onPressed: () =>
                                    setState(() => _authCancelled = true),
                                child: const Text('取消授权'),
                              ),
                          ],
                          if (_type == 'jellyfin') ...[
                            SheetGroupLabel(dark: dark, text: '浏览器授权'),
                            SizedBox(
                              height: 50,
                              child: FilledButton.icon(
                                onPressed: _busy ? null : _jellyfinQuickConnect,
                                icon: const Icon(
                                  Icons.open_in_browser_rounded,
                                  size: 19,
                                ),
                                label: const Text('Quick Connect 浏览器授权'),
                              ),
                            ),
                            SheetHint(
                              dark: dark,
                              text: _quickConnectCode.isEmpty
                                  ? '先填下方服务器地址，点按钮后在应用内打开服务器 Web 端，'
                                        '登录后输入显示的 6 位码即可；也可继续用账号密码保存。'
                                  : 'Quick Connect 码：$_quickConnectCode'
                                        '（在打开的页面「设置 → Quick Connect」输入）',
                            ),
                            if (_busy)
                              TextButton(
                                onPressed: () =>
                                    setState(() => _authCancelled = true),
                                child: const Text('取消授权'),
                              ),
                          ],
                          if (_type == 'feiniu' || _type == 'webdav')
                            SheetHint(
                              dark: dark,
                              text:
                                  '这类服务没有 OAuth 授权网站，使用下方账号密码连接；'
                                  '保存时会校验连通性，连不上不入库。',
                            ),
                          if (_type == 'smb' || _type == 'ftp')
                            SheetHint(
                              dark: dark,
                              text:
                                  '$_title 暂不支持直连：这里填了也保存不了、打不开。'
                                  '请在 NAS/服务器上开启 WebDAV，改用 WebDAV 添加。',
                            ),
                          SheetFieldRow(
                            dark: dark,
                            label: '地址',
                            hint: '服务器域名或 IP',
                            controller: _host,
                            onChanged: _onHostChanged,
                          ),
                          SheetFieldRow(
                            dark: dark,
                            label: '端口',
                            hint: '默认 ${_defaultPort[_type] ?? 8096}',
                            controller: _port,
                            onChanged: (_) => _portTouched = true,
                            keyboard: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                          ),
                          if (_hasPath)
                            SheetFieldRow(
                              dark: dark,
                              label: '路径',
                              hint: '可留空，如 /emby',
                              controller: _path,
                            ),
                          if (_hasHttps)
                            SheetSwitchRow(
                              dark: dark,
                              label: 'HTTPS',
                              subtitle: _https ? 'HTTPS 连接' : 'HTTP 连接',
                              value: _https,
                              onChanged: (v) {
                                setState(() => _https = v);
                                if (!_portTouched) {
                                  unawaited(_detectPortAndLatency());
                                } else {
                                  unawaited(_refreshLatency());
                                }
                              },
                            ),
                          if (_type == 'smb')
                            SheetHint(dark: dark, text: '支持 SMB2 和 SMB3 协议'),
                          SheetFieldRow(
                            dark: dark,
                            label: '用户名',
                            hint: '用户名',
                            controller: _user,
                          ),
                          SheetFieldRow(
                            dark: dark,
                            label: '密码',
                            hint: widget.existingEmbyServer == null
                                ? '密码'
                                : '留空沿用已保存登录',
                            controller: _password,
                            obscure: _obscure,
                            // 注意别用 IconButton：它自带 48×48 的最小点击区，
                            // 塞进 34 高的胶囊里会直接溢出。这里用裸图标 + 手势。
                            suffix: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => setState(() => _obscure = !_obscure),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: Icon(
                                  _obscure
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 17,
                                  color: const Color(0xFF007AFF),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_hasAdvanced) ...[
                        SheetGroupLabel(dark: dark, text: '播放'),
                        SheetGroup(
                          dark: dark,
                          children: [
                            SheetArrowRow(
                              dark: dark,
                              label: '备用线路',
                              subtitle: _latencyLabel.isEmpty
                                  ? '从服务器获取或手动添加'
                                  : '主线路延迟 $_latencyLabel · 自动刷新',
                              value: _lines.isEmpty ? '' : '${_lines.length} 条',
                              onTap: _openLines,
                            ),
                          ],
                        ),
                        SheetGroupLabel(dark: dark, text: '通知提醒'),
                        SheetGroup(
                          dark: dark,
                          children: [
                            SheetArrowRow(
                              dark: dark,
                              label: '未播放提醒',
                              subtitle: '这么多天没在这里播放时提醒你',
                              value: _reminderDays == 0
                                  ? '关闭'
                                  : '$_reminderDays 天',
                              onTap: () => setState(() {
                                _reminderDays = switch (_reminderDays) {
                                  0 => 7,
                                  7 => 14,
                                  14 => 30,
                                  _ => 0,
                                };
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        SheetGroup(
                          dark: dark,
                          children: [
                            SheetArrowRow(
                              dark: dark,
                              label: '高级设置',
                              expanded: _advanced,
                              onTap: () =>
                                  setState(() => _advanced = !_advanced),
                            ),
                            if (_advanced) ...[
                              SheetNestedSwitchRow(
                                dark: dark,
                                title: '数据上报',
                                subtitle: '向服务器同步播放进度，用于继续观看和已看标记',
                                value: _reportProgress,
                                onChanged: (v) =>
                                    setState(() => _reportProgress = v),
                              ),
                              SheetNestedSwitchRow(
                                dark: dark,
                                title: '允许自签证书',
                                subtitle: '局域网自建服务器使用自签 HTTPS 时开启',
                                value: _allowBadCertificate,
                                onChanged: (v) =>
                                    setState(() => _allowBadCertificate = v),
                              ),
                              SheetNestedSwitchRow(
                                dark: dark,
                                title: 'STRM 直连',
                                subtitle: '关闭时由服务器提供播放地址，适用于绝大多数服务器',
                                value: _strm,
                                onChanged: (v) => setState(() => _strm = v),
                              ),
                            ],
                          ],
                        ),
                      ],
                      if (_hasPreview) ...[
                        SheetGroup(
                          dark: dark,
                          children: [
                            SheetSwitchRow(
                              dark: dark,
                              label: '自动生成预览图',
                              value: _preview,
                              onChanged: (v) => setState(() => _preview = v),
                            ),
                          ],
                        ),
                        SheetHint(dark: dark, text: '挂载外部网盘，推荐关闭该选项，否则可能导致风控'),
                      ],
                      const SizedBox(height: 22),
                      LuGlassButton(
                        label: _busy ? '连接中…' : '连接并保存',
                        height: 58,
                        busy: _busy,
                        enabled: _host.text.trim().isNotEmpty,
                        onTap: _save,
                      ),
                      if (_latencyLabel.isNotEmpty)
                        SheetHint(
                          dark: dark,
                          text: _probing
                              ? '正在自动识别可用端口…'
                              : '线路延迟 $_latencyLabel，每 15 秒自动刷新',
                        ),
                      if (_message.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(top: 16),
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          decoration: BoxDecoration(
                            color: _failed
                                ? const Color(
                                    0xFFE4B7B2,
                                  ).withValues(alpha: dark ? 0.22 : 0.72)
                                : LuColors.green.withValues(
                                    alpha: dark ? 0.18 : 0.16,
                                  ),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: LuColors.hair(context)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                _failed
                                    ? Icons.error_outline_rounded
                                    : Icons.check_circle_outline_rounded,
                                size: 19,
                                color: _failed
                                    ? const Color(0xFFC0392B)
                                    : const Color(0xFF2E7D32),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  _message,
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.4,
                                    color: LuColors.ink(context),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
