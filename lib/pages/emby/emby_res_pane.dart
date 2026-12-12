import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

import 'package:XL/bean/dialog/lu_context_panel.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/pages/emby/emby_cloud_browse_page.dart';
import 'package:XL/pages/emby/emby_cloud_sheet.dart';
import 'package:XL/pages/emby/emby_favorites_page.dart';
import 'package:XL/pages/emby/emby_qr_scan_page.dart';
import 'package:XL/pages/emby/emby_stream_settings_page.dart';
import 'package:XL/pages/emby/emby_lu_play.dart';
import 'package:XL/pages/emby/emby_playlist_page.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_server_form_page.dart';
import 'package:XL/pages/emby/emby_vault_browse_page.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/services/emby/emby_watch_log.dart';
import 'package:XL/services/emby/lu_cloud_drive.dart';
import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/services/platform/cast_service.dart';
import 'package:XL/services/storage/settings_keys.dart';
import 'package:XL/services/storage/snapshot_cache.dart';
import 'package:XL/services/storage/storage.dart';

/// Emby「资源库」页签。
///
/// 渐变底 + 大标题 + 右上（列表/网格、添加、扫码、更多）双材质按钮；
/// 两列渐变卡：四个本地来源 + Emby 服务器（状态点 / 主线路 / 延迟或
/// 最近使用）+ WebDAV/SMB/FTP + 网盘。长按卡片：震动、卡片浮起、
/// 背景变暗模糊、液态玻璃上下文面板锚定在卡片旁（关总开关是实色）。
class EmbyResourcePane extends StatefulWidget {
  const EmbyResourcePane({
    super.key,
    required this.onSwitchServer,
    required this.onEditServer,
    required this.onOpenLibrary,
  });

  /// 点 Emby 服务器卡片：切到这台并回到媒体库页签。
  final ValueChanged<EmbyServer> onSwitchServer;

  /// 打开服务器管理页。
  final VoidCallback onEditServer;

  final VoidCallback onOpenLibrary;

  @override
  State<EmbyResourcePane> createState() => _EmbyResourcePaneState();
}

/// 一次连接测试的结果。
class _Probe {
  const _Probe({required this.ok, this.latencyMs, required this.at});

  final bool ok;
  final int? latencyMs;
  final DateTime at;
}

class _EmbyResourcePaneState extends State<EmbyResourcePane> {
  bool _showSearch = true;
  bool _showWatchedTime = true;
  bool _showMediaStats = true;
  bool _showConnState = true;
  bool _gridLayout = true;

  /// 长按浮起的那张卡。
  String? _liftedId;

  /// 每台 Emby 的（电影数, 集数），卡片上那行小字用。拉失败就不显示。
  final Map<String, (String, String)> _counts = {};

  /// 连接状态：key 是 entry id。没测过就不在表里，卡片显示「未检测」
  /// 的灰点，而不是假装在线的绿点。
  final Map<String, _Probe> _probes = {};

  /// 最近使用时间（毫秒），持久化，卡片右下角显示。
  Map<String, int> _lastUsed = {};

  final Map<String, GlobalKey> _cardKeys = {};

  static const _gridKey = SettingKey<bool>(
    'pv.resGridLayout',
    true,
    group: SettingGroup.emby,
  );
  static const _lastUsedKey = SettingKey<String>(
    'pv.resLastUsed',
    '{}',
    group: SettingGroup.emby,
  );

  @override
  void initState() {
    super.initState();
    _showSearch = GStorage.getSetting(const SettingKey<bool>(
      'pv.resShowSearch',
      true,
      group: SettingGroup.emby,
    ));
    _gridLayout = GStorage.getSetting(_gridKey);
    try {
      final decoded = jsonDecode(GStorage.getSetting(_lastUsedKey));
      if (decoded is Map) {
        _lastUsed = {
          for (final e in decoded.entries)
            e.key.toString(): (e.value as num?)?.toInt() ?? 0,
        };
      }
    } catch (_) {
      _lastUsed = {};
    }
    _loadCounts();
  }

  /// 只给服务器卡拉一次统计；拉到了顺带把状态点亮成绿色（确实连得上）。
  Future<void> _loadCounts({bool force = false}) async {
    for (final server in EmbyService.instance.servers) {
      if (!force && _counts.containsKey(server.id)) continue;
      try {
        final c = await EmbyService.instance
            .clientFor(server)
            .fetchItemCounts(userId: server.userId);
        if (!mounted) return;
        setState(() {
          _counts[server.id] = (_fmtCount(c.movies), _fmtCount(c.episodes));
          _probes.putIfAbsent(
            'emby:${server.id}',
            () => _Probe(ok: true, at: DateTime.now()),
          );
        });
      } catch (_) {
        // 反代把 /Items/Counts 关掉的情况很常见，直接不显示统计；
        // 状态点保持「未检测」，不误报离线。
      }
    }
  }

  static String _fmtCount(int value) {
    if (value >= 10000) {
      final v = value / 10000;
      return '${v.toStringAsFixed(v >= 10 ? 0 : 1)}万';
    }
    return '$value';
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _markUsed(String entryId) async {
    _lastUsed[entryId] = DateTime.now().millisecondsSinceEpoch;
    if (mounted) setState(() {});
    await GStorage.putSetting(_lastUsedKey, jsonEncode(_lastUsed));
  }

  // ------------------------------------------------------------ 本地来源

  Future<void> _importLocal(String kind) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: true,
      );
      final files = result?.files ?? [];
      if (files.isEmpty) return;
      final picked = files
          .where((f) => f.path != null)
          .map((f) => (name: f.name, source: f.path!))
          .toList();
      if (picked.isEmpty) return;
      await LuMediaVault.instance.addEntries(kind, picked);
      await _markUsed('local:$kind');
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => EmbyVaultBrowsePage(
          title: kind == 'private' ? '本地私密' : '本地文件',
          kind: kind,
        ),
      ));
      if (mounted) setState(() {});
    } catch (e) {
      _toast('导入失败：${e.toString().split('\n').first}');
    }
  }

  Future<void> _openLocal(String kind) async {
    await _markUsed('local:$kind');
    if (!mounted) return;
    // 还没有导入记录时点开就是导入（旧行为）；有记录则进浏览页看列表，
    // 导入入口在长按面板里。
    if (LuMediaVault.instance.entriesOf(kind).isEmpty) {
      switch (kind) {
        case 'gallery':
          await _importGallery();
        case 'link':
          await _addLink();
        default:
          await _importLocal(kind);
      }
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EmbyVaultBrowsePage(
        title: switch (kind) {
          'private' => '本地私密',
          'gallery' => '相册视频',
          'link' => '网络链接',
          _ => '本地文件',
        },
        kind: kind,
      ),
    ));
    if (mounted) setState(() {});
  }

  Future<void> _importGallery() async {
    try {
      final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
      if (file == null) return;
      await LuMediaVault.instance.addEntries('gallery', [
        (name: file.name, source: file.path),
      ]);
      await _markUsed('local:gallery');
      if (!mounted) return;
      luPlay(context, title: file.name, url: file.path);
    } catch (e) {
      _toast('读取相册失败：${e.toString().split('\n').first}');
    }
  }

  Future<void> _addLink() async {
    final controller = TextEditingController();
    final url = await showLuGlassDialog<String>(
      context: context,
      builder: (context) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '网络链接',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: dark ? Colors.white : const Color(0xFF17171B),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '粘贴视频直链，例如 https://.../a.mp4',
                isDense: true,
              ),
              onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(controller.text.trim()),
                    child: const Text('播放'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
    if (url == null || url.isEmpty) return;
    final name = Uri.tryParse(url)?.pathSegments.lastOrNull ?? '网络视频';
    await LuMediaVault.instance.addEntries('link', [(name: name, source: url)]);
    await _markUsed('local:link');
    if (!mounted) return;
    luPlay(context, title: name, url: url);
  }

  // ------------------------------------------------------------ 添加来源

  Future<void> _openAddMenu() async {
    const entries = <(String, String, IconData)>[
      ('WebDAV', 'webdav', Icons.cloud_outlined),
      ('SMB', 'smb', Icons.folder_shared_outlined),
      ('FTP', 'ftp', Icons.swap_vert_rounded),
      ('Emby', 'emby', Icons.play_circle_outline_rounded),
    ];
    await showPvMenu<Object>(
      context: context,
      position: const RelativeRect.fromLTRB(120, 110, 20, 200),
      minWidth: 240,
      items: [
        for (final (label, type, icon) in entries)
          PvMenuItem(label, icon: icon, onTap: () => _openForm(type)),
        PvMenuItem(
          '扫码添加',
          icon: Icons.qr_code_scanner_rounded,
          onTap: _scanAdd,
        ),
      ],
    );
  }

  /// 扫码添加：扫到/粘贴到内容 → 解析 → 打开预填表单确认保存。
  Future<void> _scanAdd() async {
    final draft = await Navigator.of(context).push<QrServerDraft>(
      MaterialPageRoute(builder: (_) => const EmbyQrScanPage()),
    );
    if (draft == null || !mounted) return;
    await showEmbyServerSheet(
      context,
      type: draft.type,
      prefill: LuVaultServer(
        id: '',
        type: draft.type,
        name: draft.name,
        host: draft.host,
        path: draft.path,
        port: draft.port,
        https: draft.https,
        user: draft.user,
        password: draft.password,
      ),
    );
    if (mounted) {
      setState(() {});
      _loadCounts(force: true);
    }
  }

  Future<void> _openForm(String type, {LuVaultServer? existing}) async {
    if (LuCloudDrive.isCloudType(type)) {
      await showLuCloudSheet(context, type: type);
      if (mounted) setState(() {});
      return;
    }
    await showEmbyServerSheet(context, type: type, existing: existing);
    if (mounted) {
      setState(() {});
      _loadCounts(force: true);
    }
  }

  Future<void> _openMoreMenu() async {
    await showPvMenu<Object>(
      context: context,
      position: const RelativeRect.fromLTRB(120, 110, 20, 260),
      minWidth: 240,
      items: [
        PvMenuItem('显示观看时间',
            icon: Icons.schedule_rounded,
            checked: _showWatchedTime,
            onTap: () => setState(() => _showWatchedTime = !_showWatchedTime)),
        PvMenuItem('显示媒体统计',
            icon: Icons.bar_chart_rounded,
            checked: _showMediaStats,
            onTap: () => setState(() => _showMediaStats = !_showMediaStats)),
        PvMenuItem('连接状态',
            icon: Icons.circle_outlined,
            checked: _showConnState,
            onTap: () => setState(() => _showConnState = !_showConnState)),
        PvMenuItem('搜索框',
            icon: Icons.search_rounded, checked: _showSearch, onTap: () async {
          setState(() => _showSearch = !_showSearch);
          await GStorage.putSetting(
            const SettingKey<bool>(
              'pv.resShowSearch',
              true,
              group: SettingGroup.emby,
            ),
            _showSearch,
          );
        }),
        PvMenuItem(
          _gridLayout ? '切换为列表' : '切换为网格',
          icon: _gridLayout
              ? Icons.view_list_rounded
              : Icons.grid_view_rounded,
          onTap: _toggleLayout,
        ),
      ],
    );
  }

  Future<void> _toggleLayout() async {
    HapticFeedback.selectionClick();
    setState(() => _gridLayout = !_gridLayout);
    await GStorage.putSetting(_gridKey, _gridLayout);
  }

  // ------------------------------------------------------------ 打开 / 测试

  Future<void> _openEntry(_Entry entry) async {
    await _markUsed(entry.id);
    if (!mounted) return;
    if (entry.localKind != null) {
      await _openLocal(entry.localKind!);
      return;
    }
    if (entry.emby != null) {
      widget.onSwitchServer(entry.emby!);
      return;
    }
    final cloud = entry.cloud;
    if (cloud != null) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => LuCloudBrowsePage(account: cloud),
      ));
      if (mounted) setState(() {});
      return;
    }
    final v = entry.vault;
    if (v == null) return;
    if (v.isWebdav) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => EmbyVaultBrowsePage(
          title: v.displayName,
          server: v,
        ),
      ));
      if (mounted) setState(() {});
      return;
    }
    if (v.isEmbyLike) {
      widget.onEditServer();
      return;
    }
    _toast('${v.typeLabel} 暂不支持直连，请改用 WebDAV 方式接入');
  }

  /// 测试连接并记录延迟。Emby 拉版本号，WebDAV 列根目录，网盘列根目录。
  Future<void> _testConnection(_Entry entry) async {
    _toast('正在测试「${entry.title}」…');
    final watch = Stopwatch()..start();
    var ok = false;
    try {
      if (entry.emby != null) {
        await EmbyService.instance
            .clientFor(entry.emby!)
            .fetchServerVersion()
            .timeout(const Duration(seconds: 10));
        ok = true;
      } else if (entry.cloud != null) {
        await LuCloudApi.list(entry.cloud!)
            .timeout(const Duration(seconds: 15));
        ok = true;
      } else if (entry.vault != null && entry.vault!.isWebdav) {
        final v = entry.vault!;
        await LuWebDavClient(
          baseUrl: v.baseUrl,
          user: v.user,
          password: v.password,
        ).list('').timeout(const Duration(seconds: 12));
        ok = true;
      }
    } catch (_) {
      ok = false;
    }
    watch.stop();
    if (!mounted) return;
    setState(() {
      _probes[entry.id] = _Probe(
        ok: ok,
        latencyMs: ok ? watch.elapsedMilliseconds : null,
        at: DateTime.now(),
      );
    });
    _toast(ok
        ? '「${entry.title}」连接正常 · ${watch.elapsedMilliseconds} ms'
        : '「${entry.title}」连不上，检查地址/网络后再试');
  }

  bool _canTest(_Entry entry) =>
      entry.emby != null ||
      entry.cloud != null ||
      (entry.vault?.isWebdav ?? false);

  // ------------------------------------------------------------ 长按面板

  Rect _anchorOf(_Entry entry) {
    final box =
        _cardKeys[entry.id]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      final size = MediaQuery.sizeOf(context);
      return Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: 160,
        height: 100,
      );
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _longPressEntry(_Entry entry) async {
    final actions = _actionsFor(entry);
    setState(() => _liftedId = entry.id);
    final index = await showLuContextPanel(
      context: context,
      anchor: _anchorOf(entry),
      title: entry.title,
      subtitle: entry.panelSubtitle,
      actions: [for (final a in actions) a.$1],
    );
    if (mounted) setState(() => _liftedId = null);
    if (index == null || index >= actions.length || !mounted) return;
    await actions[index].$2();
  }

  List<(LuContextAction, Future<void> Function())> _actionsFor(_Entry entry) {
    final list = <(LuContextAction, Future<void> Function())>[
      (
        const LuContextAction(
          label: '打开',
          icon: Icons.open_in_new_rounded,
        ),
        () => _openEntry(entry),
      ),
    ];

    if (entry.localKind != null) {
      final kind = entry.localKind!;
      final count = LuMediaVault.instance.entriesOf(kind).length;
      if (kind == 'local' || kind == 'private') {
        list.add((
          const LuContextAction(
            label: '导入视频',
            icon: Icons.file_upload_outlined,
          ),
          () => _importLocal(kind),
        ));
      } else if (kind == 'gallery') {
        list.add((
          const LuContextAction(
            label: '从相册添加',
            icon: Icons.photo_library_outlined,
          ),
          _importGallery,
        ));
      } else if (kind == 'link') {
        list.add((
          const LuContextAction(
            label: '添加链接',
            icon: Icons.add_link_rounded,
          ),
          _addLink,
        ));
      }
      if (count > 0) {
        list.add((
          LuContextAction(
            label: '清空记录',
            icon: Icons.delete_outline_rounded,
            subtitle: '共 $count 条，不删原文件',
            destructive: true,
          ),
          () => _clearLocal(entry),
        ));
      }
      return list;
    }

    if (_canTest(entry)) {
      final probe = _probes[entry.id];
      list.add((
        LuContextAction(
          label: '测试连接',
          icon: Icons.speed_rounded,
          subtitle: probe == null
              ? '测一下延迟'
              : probe.ok
                  ? '上次 ${probe.latencyMs ?? '-'} ms · ${SnapshotCache.ageLabel(probe.at)}'
                  : '上次连不上 · ${SnapshotCache.ageLabel(probe.at)}',
        ),
        () => _testConnection(entry),
      ));
    }

    final vault = entry.vault ??
        (entry.emby == null
            ? null
            : LuMediaVault.instance.servers
                .where((v) => v.id == entry.emby!.id)
                .firstOrNull);
    if (vault != null && vault.isEmbyLike) {
      list.add((
        LuContextAction(
          label: '切换线路',
          icon: Icons.alt_route_rounded,
          subtitle: vault.backupLines.isEmpty
              ? '还没有备用线路'
              : '主线路 + ${vault.backupLines.length} 条备用',
        ),
        () => _switchRoute(entry, vault),
      ));
    }

    list.add((
      const LuContextAction(
        label: '重命名',
        icon: Icons.edit_outlined,
      ),
      () => _rename(entry),
    ));

    if (entry.cloud != null) {
      list.add((
        const LuContextAction(
          label: '编辑账号',
          icon: Icons.manage_accounts_outlined,
        ),
        () async {
          await showLuCloudSheet(
            context,
            type: entry.cloud!.type,
            existing: entry.cloud,
          );
          if (mounted) setState(() {});
        },
      ));
    } else if (vault != null) {
      list.add((
        const LuContextAction(
          label: '管理 / 编辑服务器',
          icon: Icons.dns_outlined,
        ),
        () => _openForm(vault.type, existing: vault),
      ));
    } else if (entry.emby != null) {
      list.add((
        const LuContextAction(
          label: '管理服务器',
          icon: Icons.dns_outlined,
        ),
        () async => widget.onEditServer(),
      ));
    }

    list.add((
      const LuContextAction(
        label: '删除',
        icon: Icons.delete_outline_rounded,
        destructive: true,
      ),
      () => _deleteEntry(entry),
    ));
    return list;
  }

  Future<void> _clearLocal(_Entry entry) async {
    final kind = entry.localKind!;
    final entries = LuMediaVault.instance.entriesOf(kind);
    final ok = await showLuConfirmDialog(
      context: context,
      title: '清空「${entry.title}」记录？',
      message: '将移除 ${entries.length} 条导入记录，原文件不会被删除。',
      confirmLabel: '清空',
    );
    if (!ok) return;
    for (final e in entries) {
      await LuMediaVault.instance.removeEntry(e);
    }
    if (mounted) setState(() {});
  }

  /// 切换线路：把选中的备用线路提为主线路，原主线路降为备用，
  /// Emby 登录态（token/user）跟着服务器走，不用重新登录。
  Future<void> _switchRoute(_Entry entry, LuVaultServer vault) async {
    if (vault.backupLines.isEmpty) {
      _toast('还没有备用线路，先在编辑里添加');
      await _openForm(vault.type, existing: vault);
      return;
    }
    final index = await showLuContextPanel(
      context: context,
      anchor: _anchorOf(entry),
      title: '切换线路',
      subtitle: '当前主线路：${vault.host}',
      actions: [
        for (final line in vault.backupLines)
          LuContextAction(
            label: line.displayName,
            icon: Icons.alt_route_rounded,
            subtitle: line.baseUrl,
          ),
      ],
    );
    if (index == null || !mounted) return;
    final chosen = vault.backupLines[index];
    final oldMain = LuBackupLine(
      id: 'line-${DateTime.now().millisecondsSinceEpoch}',
      name: '原主线路',
      host: vault.host,
      path: vault.path,
      port: vault.port,
      https: vault.https,
    );
    final nextLines = [
      oldMain,
      for (var i = 0; i < vault.backupLines.length; i++)
        if (i != index) vault.backupLines[i],
    ];
    final nextVault = vault.copyWith(
      host: chosen.host,
      path: chosen.path,
      port: chosen.port,
      https: chosen.https,
      backupLines: nextLines,
    );
    await LuMediaVault.instance.saveServer(nextVault);
    final emby = entry.emby;
    if (emby != null) {
      await EmbyService.instance.upsert(emby.copyWith(
        url: nextVault.baseUrl,
        backupUrls: nextVault.backupUrls,
      ));
    }
    if (!mounted) return;
    setState(() => _probes.remove(entry.id));
    _toast('已切换到线路「${chosen.displayName}」');
    await _testConnection(entry);
  }

  Future<void> _rename(_Entry entry) async {
    final controller = TextEditingController(text: entry.title);
    final name = await showLuGlassDialog<String>(
      context: context,
      builder: (context) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '重命名',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: dark ? Colors.white : const Color(0xFF17171B),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '显示名称',
                isDense: true,
              ),
              onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(controller.text.trim()),
                    child: const Text('保存'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
    if (name == null || name.isEmpty || name == entry.title) return;
    if (entry.cloud != null) {
      await LuCloudStore.instance.save(entry.cloud!.copyWith(label: name));
    } else {
      final vault = entry.vault ??
          (entry.emby == null
              ? null
              : LuMediaVault.instance.servers
                  .where((v) => v.id == entry.emby!.id)
                  .firstOrNull);
      if (vault != null) {
        await LuMediaVault.instance.saveServer(vault.copyWith(name: name));
      }
      if (entry.emby != null) {
        await EmbyService.instance
            .upsert(entry.emby!.copyWith(name: name));
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _deleteEntry(_Entry entry) async {
    final ok = await showLuConfirmDialog(
      context: context,
      title: '删除「${entry.title}」？',
      message: entry.emby != null
          ? '将移除这台服务器的配置与登录态，服务器上的媒体不受影响。'
          : '将移除这个来源的配置，已导入/下载的文件不受影响。',
    );
    if (!ok) return;
    if (entry.cloud != null) {
      await LuCloudStore.instance.remove(entry.cloud!.id);
    }
    if (entry.emby != null) {
      await EmbyService.instance.remove(entry.emby!.id);
      await LuMediaVault.instance.removeServer(entry.emby!.id);
    } else if (entry.vault != null) {
      await LuMediaVault.instance.removeServer(entry.vault!.id);
    }
    if (mounted) {
      setState(() {
        _probes.remove(entry.id);
        _counts.remove(entry.emby?.id);
      });
    }
  }

  // ------------------------------------------------------------ 构建

  List<_Entry> _entries() {
    final embyServers = EmbyService.instance.servers;
    final vaultServers = LuMediaVault.instance.servers;
    String localFoot(String kind) {
      final n = LuMediaVault.instance.entriesOf(kind).length;
      return n == 0 ? '未观看' : '$n 个';
    }

    return [
      _Entry(
        id: 'local:local',
        title: '本地文件',
        subtitle: '本地',
        localKind: 'local',
        glyph: _Glyph.folder,
        tone: _Tone.amber,
        footRight: _showWatchedTime ? localFoot('local') : '',
      ),
      _Entry(
        id: 'local:private',
        title: '本地私密',
        subtitle: '私密',
        localKind: 'private',
        glyph: _Glyph.folderLock,
        tone: _Tone.amber,
        footRight: _showWatchedTime ? localFoot('private') : '',
      ),
      _Entry(
        id: 'local:gallery',
        title: '相册视频',
        subtitle: '相册',
        localKind: 'gallery',
        glyph: _Glyph.album,
        tone: _Tone.gold,
        footRight: _showWatchedTime ? localFoot('gallery') : '',
      ),
      _Entry(
        id: 'local:link',
        title: '网络链接',
        subtitle: '链接',
        localKind: 'link',
        glyph: _Glyph.link,
        tone: _Tone.sky,
        footRight: _showWatchedTime ? localFoot('link') : '',
      ),
      for (final s in embyServers)
        _Entry(
          id: 'emby:${s.id}',
          title: s.name,
          subtitle: '主线路 · ${Uri.tryParse(s.url)?.host ?? s.url}',
          panelSubtitle: s.url,
          glyph: _Glyph.emby,
          tone: _Tone.green,
          emby: s,
          stats: _showMediaStats ? _counts[s.id] : null,
        ),
      for (final v in vaultServers.where((v) => !v.isEmbyLike))
        _Entry(
          id: 'vault:${v.id}',
          title: v.displayName,
          subtitle: '${v.typeLabel} · ${v.host}',
          panelSubtitle: v.baseUrl,
          glyph: _Glyph.server,
          tone: _Tone.sky,
          vault: v,
        ),
      for (final a in LuCloudStore.instance.accounts)
        _Entry(
          id: 'cloud:${a.id}',
          title: a.label.isNotEmpty ? a.label : a.typeLabel,
          subtitle: a.typeLabel,
          panelSubtitle: a.user.isEmpty ? a.typeLabel : a.user,
          glyph: _Glyph.cloud,
          tone: _Tone.gold,
          cloud: a,
        ),
    ];
  }

  /// 卡片右下角状态文案：延迟 > 最近使用 > 未检测。
  String _statusText(_Entry entry) {
    if (entry.localKind != null) return entry.footRight;
    final probe = _probes[entry.id];
    if (probe != null && !probe.ok) return '连不上';
    if (probe?.latencyMs != null) return '${probe!.latencyMs} ms';
    final used = _lastUsed[entry.id] ?? 0;
    if (used > 0 && _showWatchedTime) {
      return SnapshotCache.ageLabel(
        DateTime.fromMillisecondsSinceEpoch(used),
      );
    }
    return probe != null ? '刚刚' : '未检测';
  }

  Color? _dotColor(_Entry entry) {
    if (!_showConnState || entry.localKind != null) return null;
    final probe = _probes[entry.id];
    if (probe == null) return const Color(0xFFC7C7CC); // 未检测：灰
    return probe.ok
        ? const Color(0xFF2FBF5C)
        : const Color(0xFFFF3B30);
  }

  @override
  Widget build(BuildContext context) {
    final dark = PvColors.isDark(context);
    final entries = _entries();

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [
                  Color(0xFF1B1A21),
                  Color(0xFF15141A),
                  Color(0xFF12141C),
                ]
              : const [
                  Color(0xFFF8F1E9),
                  Color(0xFFF3F1F2),
                  Color(0xFFEBF1FA),
                ],
          stops: const [0, 0.45, 1],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            await _loadCounts(force: true);
            if (mounted) setState(() {});
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _ResHeaderDelegate(
                  dark: dark,
                  gridLayout: _gridLayout,
                  onToggleLayout: _toggleLayout,
                  onAdd: _openAddMenu,
                  onScan: _scanAdd,
                  onMore: _openMoreMenu,
                ),
              ),
              if (_showSearch)
                SliverToBoxAdapter(
                  child: PvSearchField(
                    hint: '搜索',
                    onTap: () => _toast('搜索请到「搜索」页签'),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                sliver: SliverToBoxAdapter(
                  child: AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 380),
                    switchInCurve: const Cubic(0.34, 1.20, 0.44, 1.0),
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: 0.96, end: 1)
                            .animate(animation),
                        child: child,
                      ),
                    ),
                    child: _gridLayout
                        ? _buildGrid(entries, dark)
                        : _buildList(entries, dark),
                  ),
                ),
              ),
              const SliverPadding(
                padding: EdgeInsets.only(bottom: pvSubDockClearance),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(List<_Entry> entries, bool dark) {
    return GridView.builder(
      key: const ValueKey('res-grid'),
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 11,
        crossAxisSpacing: 11,
        mainAxisExtent: 120,
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final entry = entries[i];
        return _StaggerIn(
          index: i,
          child: _LibCard(
            key: _cardKeys.putIfAbsent(entry.id, GlobalKey.new),
            entry: entry,
            dark: dark,
            statusText: _statusText(entry),
            dotColor: _dotColor(entry),
            lifted: _liftedId == entry.id,
            onTap: () => _openEntry(entry),
            onLongPress: () => _longPressEntry(entry),
          ),
        );
      },
    );
  }

  Widget _buildList(List<_Entry> entries, bool dark) {
    return Column(
      key: const ValueKey('res-list'),
      children: [
        for (var i = 0; i < entries.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _StaggerIn(
            index: i,
            child: _LibRow(
              key: _cardKeys.putIfAbsent(entries[i].id, GlobalKey.new),
              entry: entries[i],
              dark: dark,
              statusText: _statusText(entries[i]),
              dotColor: _dotColor(entries[i]),
              lifted: _liftedId == entries[i].id,
              onTap: () => _openEntry(entries[i]),
              onLongPress: () => _longPressEntry(entries[i]),
            ),
          ),
        ],
      ],
    );
  }
}

/// 资源库顶栏：大标题随滚动收小，背景从透明渐变为毛玻璃（玻璃开）/
/// 实色（玻璃关），右上四个双材质按钮常驻。
class _ResHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _ResHeaderDelegate({
    required this.dark,
    required this.gridLayout,
    required this.onToggleLayout,
    required this.onAdd,
    required this.onScan,
    required this.onMore,
  });

  final bool dark;
  final bool gridLayout;
  final VoidCallback onToggleLayout;
  final VoidCallback onAdd;
  final VoidCallback onScan;
  final VoidCallback onMore;

  @override
  double get maxExtent => 86;

  @override
  double get minExtent => 58;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final double t = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    final double titleSize = 34 - 13 * t;
    return LuGlassBuilder(
      builder: (context, glass) {
        final Widget bar = Container(
          decoration: BoxDecoration(
            color: (glass.enabled
                    ? (dark ? Colors.black : Colors.white)
                        .withValues(alpha: 0.42 * t)
                    : PvColors.page(context).withValues(alpha: 0.94 * t)),
            border: Border(
              bottom: BorderSide(
                color: (dark ? Colors.white : Colors.black)
                    .withValues(alpha: 0.07 * t),
                width: 0.5,
              ),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(20, 8, 14, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  '资源库',
                  style: TextStyle(
                    fontSize: titleSize,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.1 + 0.5 * t,
                    height: 1.1,
                    color: PvColors.ink(context),
                  ),
                ),
              ),
              PvIconBtn(
                icon: gridLayout
                    ? Icons.view_list_rounded
                    : Icons.grid_view_rounded,
                tooltip: gridLayout ? '列表视图' : '网格视图',
                onTap: onToggleLayout,
              ),
              const SizedBox(width: 4),
              PvIconBtn(
                icon: Icons.add_rounded,
                tooltip: '添加来源',
                onTap: onAdd,
              ),
              const SizedBox(width: 4),
              PvIconBtn(
                icon: Icons.qr_code_scanner_rounded,
                tooltip: '扫码添加',
                onTap: onScan,
              ),
              const SizedBox(width: 4),
              PvIconBtn(
                icon: Icons.more_horiz_rounded,
                circled: true,
                tooltip: '更多选项',
                onTap: onMore,
              ),
            ],
          ),
        );
        if (!glass.enabled || t == 0) return bar;
        return ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18 * t, sigmaY: 18 * t),
            child: bar,
          ),
        );
      },
    );
  }

  @override
  bool shouldRebuild(covariant _ResHeaderDelegate oldDelegate) =>
      oldDelegate.dark != dark ||
      oldDelegate.gridLayout != gridLayout ||
      oldDelegate.onToggleLayout != onToggleLayout ||
      oldDelegate.onAdd != onAdd ||
      oldDelegate.onScan != onScan ||
      oldDelegate.onMore != onMore;
}

/// 入场错峰：淡入 + 上滑 + 轻微缩放，按下标延迟。
class _StaggerIn extends StatelessWidget {
  const _StaggerIn({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final double start = (index * 0.055).clamp(0.0, 0.55);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 620),
      curve: Interval(start, 1, curve: const Cubic(0.22, 1.0, 0.36, 1.0)),
      builder: (context, value, child) => Opacity(
        opacity: value.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - value)),
          child: Transform.scale(
            scale: 0.96 + 0.04 * value,
            child: child,
          ),
        ),
      ),
      child: child,
    );
  }
}

class _Entry {
  const _Entry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.glyph,
    required this.tone,
    this.panelSubtitle,
    this.localKind,
    this.emby,
    this.vault,
    this.cloud,
    this.stats,
    this.footRight = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final String? panelSubtitle;
  final _Glyph glyph;
  final _Tone tone;
  final String? localKind;
  final EmbyServer? emby;
  final LuVaultServer? vault;
  final LuCloudAccount? cloud;

  /// (电影数, 集数)，只有 Emby 服务器卡有。
  final (String, String)? stats;
  final String footRight;
}

enum _Tone { amber, gold, sky, green }

const Map<_Tone, List<Color>> _toneLight = {
  _Tone.amber: [Color(0xFFFFFFFF), Color(0xFFFEF6E6), Color(0xFFFBE7BE)],
  _Tone.gold: [Color(0xFFFFFFFF), Color(0xFFFDF3DF), Color(0xFFF8E0B4)],
  _Tone.sky: [Color(0xFFFFFFFF), Color(0xFFEDF3FD), Color(0xFFD8E6F8)],
  _Tone.green: [Color(0xFFFFFFFF), Color(0xFFEAF8EE), Color(0xFFCDEEDA)],
};

const Map<_Tone, Color> _toneDark = {
  _Tone.amber: Color(0xFFFFB340),
  _Tone.gold: Color(0xFFFFD426),
  _Tone.sky: Color(0xFF64B5FF),
  _Tone.green: Color(0xFF34C759),
};

enum _Glyph { folder, folderLock, album, link, emby, server, cloud }

class _LibGlyph extends StatelessWidget {
  const _LibGlyph(this.kind);

  final _Glyph kind;

  @override
  Widget build(BuildContext context) {
    switch (kind) {
      case _Glyph.emby:
        return Container(
          width: 31,
          height: 31,
          decoration: BoxDecoration(
            color: const Color(0xFF2FBF5C),
            borderRadius: BorderRadius.circular(9),
          ),
          child: const Icon(Icons.play_arrow_rounded,
              color: Colors.white, size: 21),
        );
      case _Glyph.server:
        return Container(
          width: 31,
          height: 31,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF7FB2F0), Color(0xFF3E7BD6)],
            ),
            borderRadius: BorderRadius.circular(9),
          ),
          child: const Icon(Icons.dns_rounded, color: Colors.white, size: 18),
        );
      case _Glyph.cloud:
        return Container(
          width: 31,
          height: 31,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFFFC94D), Color(0xFFFF9500)],
            ),
            borderRadius: BorderRadius.circular(9),
          ),
          child:
              const Icon(Icons.cloud_rounded, color: Colors.white, size: 19),
        );
      case _Glyph.link:
        return Container(
          width: 31,
          height: 31,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF9CC6F5), Color(0xFF5E9BE8)],
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(Icons.link_rounded, color: Colors.white, size: 19),
        );
      case _Glyph.album:
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFD05E), Color(0xFFFFA514)],
          ).createShader(r),
          child: const Icon(Icons.photo_library_rounded,
              size: 33, color: Colors.white),
        );
      case _Glyph.folder:
      case _Glyph.folderLock:
        return SizedBox(
          width: 34,
          height: 34,
          child: Stack(
            alignment: Alignment.center,
            children: [
              ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (r) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFFFFC94D), Color(0xFFFFA514)],
                ).createShader(r),
                child: const Icon(Icons.folder_rounded,
                    size: 34, color: Colors.white),
              ),
              if (kind == _Glyph.folderLock)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Icon(Icons.lock_rounded, size: 12, color: Colors.white),
                ),
            ],
          ),
        );
    }
  }
}

BoxDecoration _cardDecoration(_Tone tone, bool dark, {bool lifted = false}) {
  final tint = _toneDark[tone]!;
  final colors = dark
      ? <Color>[
          const Color(0xFF26282F),
          const Color(0xFF24262C),
          Color.alphaBlend(tint.withValues(alpha: 0.18), const Color(0xFF23252B)),
        ]
      : _toneLight[tone]!;
  return BoxDecoration(
    borderRadius: BorderRadius.circular(18),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: colors,
      stops: const [0, 0.42, 1],
    ),
    border: Border.all(
      color: dark
          ? Colors.white.withValues(alpha: lifted ? 0.22 : 0.07)
          : Colors.white.withValues(alpha: 0.75),
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: lifted ? 0.28 : 0.07),
        blurRadius: lifted ? 30 : 14,
        offset: Offset(0, lifted ? 14 : 5),
      ),
    ],
  );
}

/// 网格卡：按压形变、长按浮起、状态点、语义标注。
class _LibCard extends StatelessWidget {
  const _LibCard({
    super.key,
    required this.entry,
    required this.dark,
    required this.statusText,
    required this.dotColor,
    required this.lifted,
    required this.onTap,
    required this.onLongPress,
  });

  final _Entry entry;
  final bool dark;
  final String statusText;
  final Color? dotColor;
  final bool lifted;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final ink = PvColors.ink(context);
    final ink3 =
        dark ? Colors.white.withValues(alpha: 0.42) : const Color(0xFF8A8A8E);
    final reduce = MediaQuery.disableAnimationsOf(context);

    return AnimatedScale(
      scale: lifted && !reduce ? 1.045 : 1,
      duration: Duration(milliseconds: reduce ? 0 : 260),
      curve: const Cubic(0.34, 1.42, 0.44, 1.0),
      child: LuPressScale(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 0.955,
        semanticLabel:
            '${entry.title}，${entry.subtitle}${statusText.isEmpty ? '' : '，$statusText'}',
        semanticHint: '长按打开更多操作',
        child: AnimatedContainer(
          duration: Duration(milliseconds: reduce ? 0 : 260),
          curve: Curves.easeOutCubic,
          decoration: _cardDecoration(entry.tone, dark, lifted: lifted),
          padding: const EdgeInsets.fromLTRB(14, 13, 13, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                              letterSpacing: -0.4,
                              color: ink,
                            ),
                          ),
                        ),
                        if (dotColor != null)
                          Container(
                            width: 7,
                            height: 7,
                            margin: const EdgeInsets.only(left: 4, top: 2),
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: dotColor!.withValues(alpha: 0.45),
                                  blurRadius: 5,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  _LibGlyph(entry.glyph),
                ],
              ),
              if (entry.stats != null)
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Row(
                    children: [
                      Icon(Icons.movie_creation_outlined,
                          size: 13,
                          color: dark
                              ? Colors.white.withValues(alpha: 0.5)
                              : const Color(0xFF5E5E64)),
                      const SizedBox(width: 4),
                      Text(entry.stats!.$1, style: _statStyle(dark)),
                      const SizedBox(width: 11),
                      Icon(Icons.videocam_outlined,
                          size: 13,
                          color: dark
                              ? Colors.white.withValues(alpha: 0.5)
                              : const Color(0xFF5E5E64)),
                      const SizedBox(width: 4),
                      Text(entry.stats!.$2, style: _statStyle(dark)),
                    ],
                  ),
                ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: ink3,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    statusText,
                    style: TextStyle(fontSize: 12, color: ink3),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static TextStyle _statStyle(bool dark) => TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color:
            dark ? Colors.white.withValues(alpha: 0.55) : const Color(0xFF5E5E64),
      );
}

/// 列表行：与网格卡同一套数据/动作，只是横向排布。
class _LibRow extends StatelessWidget {
  const _LibRow({
    super.key,
    required this.entry,
    required this.dark,
    required this.statusText,
    required this.dotColor,
    required this.lifted,
    required this.onTap,
    required this.onLongPress,
  });

  final _Entry entry;
  final bool dark;
  final String statusText;
  final Color? dotColor;
  final bool lifted;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final ink = PvColors.ink(context);
    final ink3 =
        dark ? Colors.white.withValues(alpha: 0.42) : const Color(0xFF8A8A8E);
    final reduce = MediaQuery.disableAnimationsOf(context);

    return AnimatedScale(
      scale: lifted && !reduce ? 1.03 : 1,
      duration: Duration(milliseconds: reduce ? 0 : 260),
      curve: const Cubic(0.34, 1.42, 0.44, 1.0),
      child: LuPressScale(
        onTap: onTap,
        onLongPress: onLongPress,
        scale: 0.98,
        semanticLabel:
            '${entry.title}，${entry.subtitle}${statusText.isEmpty ? '' : '，$statusText'}',
        semanticHint: '长按打开更多操作',
        child: AnimatedContainer(
          duration: Duration(milliseconds: reduce ? 0 : 260),
          curve: Curves.easeOutCubic,
          decoration: _cardDecoration(entry.tone, dark, lifted: lifted),
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              _LibGlyph(entry.glyph),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              color: ink,
                            ),
                          ),
                        ),
                        if (dotColor != null)
                          Container(
                            width: 7,
                            height: 7,
                            margin: const EdgeInsets.only(left: 5),
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: ink3),
                    ),
                  ],
                ),
              ),
              if (entry.stats != null) ...[
                Text(
                  '${entry.stats!.$1} 电影 · ${entry.stats!.$2} 集',
                  style: TextStyle(fontSize: 12, color: ink3),
                ),
                const SizedBox(width: 10),
              ],
              Text(statusText, style: TextStyle(fontSize: 12, color: ink3)),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: ink3,
              ),
            ],
          ),
        ),
      ),
    );
  }
}


// ---------------------------------------------------------------- 我的

/// Emby「我的」页签。
///
/// 按用户要求：删掉了「存储空间」和「观看记录」，「播放列表」接的是真实
/// 播放记录（在 Emby 播放器里播过的影片），「投屏」调系统自带投屏。
class EmbyMinePane extends StatefulWidget {
  const EmbyMinePane({super.key, this.libraryCount = 0});

  final int libraryCount;

  @override
  State<EmbyMinePane> createState() => _EmbyMinePaneState();
}

class _EmbyMinePaneState extends State<EmbyMinePane> {
  String _version = '';
  int _recordCount = 0;
  int _favoriteCount = 0;

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _loadRecords();
    _loadFavorites();
  }

  /// 收藏数量：拿不到就当 0，行上的数字只是参考，不影响点进去。
  Future<void> _loadFavorites() async {
    final server = EmbyService.instance.activeServer;
    if (server == null) return;
    try {
      // 只要数量：Limit=0 只拿 TotalRecordCount，不再把整表拉回来数。
      final page = await EmbyService.instance
          .clientFor(server)
          .fetchFavoritesPage(userId: server.userId, limit: 0);
      if (!mounted) return;
      setState(() => _favoriteCount = page.total < 0 ? 0 : page.total);
    } catch (_) {
      // 服务器没开收藏、或者这个账号没有权限，安静地留 0。
    }
  }

  Future<void> _loadVersion() async {
    final server = EmbyService.instance.activeServer;
    if (server == null) return;
    try {
      final version =
          await EmbyService.instance.clientFor(server).fetchServerVersion();
      if (!mounted) return;
      setState(() => _version = version);
    } catch (_) {
      // 版本拿不到就不显示。
    }
  }

  void _loadRecords() {
    setState(() => _recordCount = EmbyWatchLog.instance.records.length);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _openCast() async {
    if (!CastService.supported) {
      _toast('当前平台没有系统投屏可用');
      return;
    }
    try {
      final ok = await CastService.open();
      if (!ok && mounted) _toast('这台设备上找不到系统投屏入口');
    } on CastUnsupported catch (e) {
      _toast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = EmbyService.instance.activeServer;
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.only(bottom: pvSubDockClearance),
        children: [
          const PvPageHead(title: '我的'),
          const SizedBox(height: 14),
          PvGroup(
            children: [
              if (server != null)
                PvRow(
                  icon: Icons.play_arrow_rounded,
                  iconColor: PvColors.green,
                  title: server.name,
                  subtitle: _version.isEmpty ? '主线路' : '$_version · 主线路',
                  onTap: () => _toast('服务器：${server.name}'),
                )
              else
                PvRow(
                  icon: Icons.add_rounded,
                  iconColor: PvColors.green,
                  title: '添加服务器',
                  subtitle: '连接 Emby / Jellyfin',
                  onTap: () => context.pushNamed('/emby/servers'),
                ),
            ],
          ),
          const PvGroupLabel('资源模块'),
          PvGroup(
            children: [
              PvRow(
                icon: Icons.grid_view_rounded,
                iconColor: const Color(0xFFFF9F0A),
                title: '媒体库管理',
                value: '${widget.libraryCount} 个库',
                onTap: () => context.pushNamed('/emby/servers'),
              ),
              PvRow(
                icon: Icons.playlist_play_rounded,
                iconColor: const Color(0xFF5E5CE6),
                title: '播放列表',
                value: _recordCount == 0 ? '暂无' : '$_recordCount 部',
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const EmbyPlaylistPage(),
                  ));
                  if (mounted) _loadRecords();
                },
              ),
              PvRow(
                icon: Icons.favorite_rounded,
                iconColor: const Color(0xFFFF375F),
                title: '收藏',
                value: _favoriteCount == 0 ? null : '$_favoriteCount 部',
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const EmbyFavoritesPage(),
                  ));
                  if (mounted) _loadFavorites();
                },
              ),
              PvRow(
                icon: Icons.download_rounded,
                iconColor: const Color(0xFF64D2FF),
                title: '离线下载',
                onTap: () => context.pushNamed('/settings/download/'),
              ),
              PvRow(
                icon: Icons.swap_vert_rounded,
                iconColor: const Color(0xFF8E8E93),
                title: '转码与串流',
                value: EmbyStreamPrefs.mode == EmbyStreamMode.auto
                    ? null
                    : '${EmbyStreamPrefs.mode.label}${EmbyStreamPrefs.bitrateMbps > 0 ? ' · ${EmbyStreamPrefs.bitrateMbps}M' : ''}',
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const EmbyStreamSettingsPage(),
                  ));
                  if (mounted) setState(() {});
                },
                showDivider: false,
              ),
            ],
          ),
          const PvGroupLabel('播放器'),
          PvGroup(
            children: [
              PvRow(
                icon: Icons.monitor_rounded,
                iconColor: const Color(0xFF5856D6),
                title: '渲染后端',
                value: 'GPU · mpv',
                onTap: () => context.pushNamed('/settings/player'),
              ),
              PvRow(
                icon: Icons.memory_rounded,
                iconColor: const Color(0xFF34C759),
                title: '硬件解码',
                value: '自动',
                onTap: () => context.pushNamed('/settings/player'),
              ),
              PvRow(
                icon: Icons.timelapse_rounded,
                iconColor: const Color(0xFFFF9F0A),
                title: '播放缓存',
                value: '30 秒',
                onTap: () => context.pushNamed('/settings/player'),
              ),
              PvSwitchRow(
                icon: Icons.subtitles_rounded,
                iconColor: const Color(0xFF5E5CE6),
                title: '双字幕',
                prefKey: 'pv.doubleSubtitle',
                defaultValue: true,
              ),
              PvSwitchRow(
                icon: Icons.translate_rounded,
                iconColor: const Color(0xFFFF375F),
                title: '字幕翻译',
                prefKey: 'pv.subtitleTranslate',
                defaultValue: false,
              ),
              PvSwitchRow(
                icon: Icons.emoji_emotions_outlined,
                iconColor: const Color(0xFF30B0C7),
                title: '弹幕',
                prefKey: 'pv.danmaku',
                defaultValue: true,
              ),
              PvSwitchRow(
                icon: Icons.skip_next_rounded,
                iconColor: const Color(0xFF8E8E93),
                title: '片头片尾跳过',
                prefKey: 'pv.introOutroSkip',
                defaultValue: true,
              ),
              PvSwitchRow(
                icon: Icons.screen_lock_portrait_rounded,
                iconColor: const Color(0xFFFF9F0A),
                title: '上滑锁定屏幕',
                prefKey: 'pv.swipeLock',
                defaultValue: true,
              ),
              PvSwitchRow(
                icon: Icons.desktop_access_disabled_rounded,
                iconColor: const Color(0xFF34C759),
                title: '关屏后返回首页',
                prefKey: 'pv.backOnScreenOff',
                defaultValue: false,
              ),
              PvRow(
                icon: Icons.cast_rounded,
                iconColor: const Color(0xFF0A84FF),
                title: '投屏',
                value: CastService.supported ? '未连接' : '不支持',
                onTap: _openCast,
                showDivider: false,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 「我的」页签里的开关行：状态持久化到设置盒。
class PvSwitchRow extends StatefulWidget {
  const PvSwitchRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.prefKey,
    required this.defaultValue,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String prefKey;
  final bool defaultValue;

  @override
  State<PvSwitchRow> createState() => _PvSwitchRowState();
}

class _PvSwitchRowState extends State<PvSwitchRow> {
  bool? _value;

  @override
  void initState() {
    super.initState();
    _value = GStorage.getSetting(SettingKey<bool>(
      widget.prefKey,
      widget.defaultValue,
      group: SettingGroup.player,
    ));
  }

  Future<void> _toggle(bool next) async {
    setState(() => _value = next);
    await GStorage.putSetting(
      SettingKey<bool>(
        widget.prefKey,
        widget.defaultValue,
        group: SettingGroup.player,
      ),
      next,
    );
  }

  @override
  Widget build(BuildContext context) {
    final value = _value ?? widget.defaultValue;
    return PvRow(
      icon: widget.icon,
      iconColor: widget.iconColor,
      title: widget.title,
      trailing: PvRowTrailing.widget,
      trailingWidget: LuAdaptiveSwitch(value: value, onChanged: _toggle),
      showDivider: false,
    );
  }
}
