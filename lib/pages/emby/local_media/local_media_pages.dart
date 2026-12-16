import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'package:XL/bean/dialog/lu_context_panel.dart';
import 'package:XL/pages/emby/emby_lu_play.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/services/emby/lu_media_vault.dart';

import 'local_media_grid.dart';
import 'local_media_native.dart';
import 'local_media_service.dart';

/// 本地文件 / 本地私密 / 相册视频三个入口页（封面网格版）。
///
/// 集成方式（协调者）：资源库卡片点击直接 push 对应页即可，替代旧
/// EmbyVaultBrowsePage 的 local/private/gallery 模式：
/// ```dart
/// Navigator.of(context).push(MaterialPageRoute(
///   builder: (_) => const LocalFilesPage(),   // 本地文件
///   // builder: (_) => const LocalPrivatePage(), // 本地私密（PIN 验证后）
///   // builder: (_) => const LocalGalleryPage(), // 相册视频
/// ));
/// ```
/// 条目数据仍走 LuMediaVault（kind: local/private/gallery），旧导入
/// 记录直接显示；播放复用 luPlay（Emby 播放器本地壳）。

void _toast(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}

PreferredSizeWidget _appBar(
  BuildContext context,
  String title, {
  List<Widget> actions = const [],
}) {
  return AppBar(
    backgroundColor: LuColors.page(context),
    surfaceTintColor: Colors.transparent,
    leading: IconButton(
      icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
      onPressed: () => Navigator.of(context).maybePop(),
    ),
    title: Text(
      title,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
    centerTitle: true,
    actions: actions,
  );
}

Widget _empty(BuildContext context, String text) => Center(
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 32),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 13.5, color: LuColors.ink3(context)),
    ),
  ),
);

/// 导入条目（local/private/gallery 共用）：网格 + 长按删除 + 点击播放
/// （带同列表播放队列，可上下集）。
class _EntryGrid extends StatelessWidget {
  const _EntryGrid({required this.kind, required this.onChanged});

  final String kind;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final entries = LuMediaVault.instance.entriesOf(kind);
    final items = entries
        .map((e) => LocalMediaItem(name: e.name, path: e.source, id: e.id))
        .toList();
    return LocalMediaGrid(
      items: items,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      onTap: (item, index) => luPlay(
        context,
        title: item.name,
        url: item.path,
        playlist: items.map((e) => (title: e.name, url: e.path)).toList(),
        index: index,
      ),
      onLongPress: (item, index) async {
        final ok = await showLuConfirmDialog(
          context: context,
          title: '移除「${item.name}」？',
          message: '只从 LU 列表移除，导入到 LU 沙盒的副本会一并删除，原文件不动。',
          confirmLabel: '移除',
        );
        if (!ok || !context.mounted) return;
        await LuMediaVault.instance.removeEntry(entries[index]);
        await LocalMediaMetaService.instance.deletePersistedImport(item.path);
        onChanged();
      },
    );
  }
}

/// 挂载文件夹区（local/private 共用，scope 隔离）：列表 + 挂载/卸载/
/// 失效重选。点开进 [LocalFolderPage]。
class _MountSection extends StatefulWidget {
  const _MountSection({required this.scope});

  final String scope;

  @override
  State<_MountSection> createState() => _MountSectionState();
}

class _MountSectionState extends State<_MountSection> {
  List<LocalMount> _mounts = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (!LocalMediaNative.supported) return;
    try {
      final mounts = await LocalMediaNative.listMounts(scope: widget.scope);
      if (mounted) setState(() => _mounts = mounts);
    } catch (_) {
      // 原生通道异常时挂载区静默为空，导入网格照常可用。
    }
  }

  Future<void> _mount() async {
    if (!LocalMediaNative.supported) {
      _toast(context, '挂载文件夹目前只支持 iOS');
      return;
    }
    setState(() => _busy = true);
    try {
      final mount = await LocalMediaNative.pickFolder(scope: widget.scope);
      if (mount != null) await _reload();
    } on PlatformException catch (e) {
      if (mounted) _toast(context, '挂载失败：${e.message ?? e.code}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(LocalMount mount) async {
    if (mount.stale || !mount.accessible) {
      await _staleDialog(mount);
      return;
    }
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => LocalFolderPage(mount: mount)));
    await _reload();
  }

  Future<void> _staleDialog(LocalMount mount) async {
    final action = await showLuGlassDialog<String>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '「${mount.name}」已失效',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: LuColors.ink(context),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '文件夹可能被移动、改名，或访问权限已被收回。重新选择一次即可恢复。',
            style: TextStyle(fontSize: 14, color: LuColors.ink2(context)),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop('unmount'),
                  child: const Text('卸载'),
                ),
              ),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop('reselect'),
                  child: const Text('重新选择'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'unmount') {
      await LocalMediaNative.unmount(mount.id);
      await _reload();
    } else {
      // 先选新的，选成功了再卸旧的，取消不丢旧挂载记录。
      final fresh = await LocalMediaNative.pickFolder(scope: widget.scope);
      if (fresh != null && fresh.id != mount.id) {
        await LocalMediaNative.unmount(mount.id);
      }
      await _reload();
    }
  }

  Future<void> _unmount(LocalMount mount) async {
    final ok = await showLuConfirmDialog(
      context: context,
      title: '卸载「${mount.name}」？',
      message: '只解除挂载，不删除文件夹里的任何文件。',
      confirmLabel: '卸载',
    );
    if (!ok) return;
    await LocalMediaNative.unmount(mount.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Row(
            children: [
              Text(
                '挂载文件夹',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: LuColors.ink2(context),
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _busy ? null : _mount,
                icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                label: const Text('挂载文件夹'),
              ),
            ],
          ),
        ),
        for (final mount in _mounts)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            leading: Icon(
              Icons.folder_rounded,
              color: mount.stale || !mount.accessible
                  ? LuColors.ink3(context)
                  : const Color(0xFFF0B429),
            ),
            title: Text(
              mount.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: Text(
              mount.stale || !mount.accessible ? '已失效，点按重新选择' : mount.path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: LuColors.ink3(context)),
            ),
            trailing: IconButton(
              icon: const Icon(Icons.more_horiz_rounded, size: 20),
              onPressed: () => _unmount(mount),
            ),
            onTap: () => _open(mount),
            onLongPress: () => _unmount(mount),
          ),
        if (_mounts.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
            child: Text(
              '挂载「文件」App 里的文件夹（如下载目录、iCloud、U盘），里面的视频按子文件夹浏览播放，不用逐个导入。',
              style: TextStyle(fontSize: 12.5, color: LuColors.ink3(context)),
            ),
          ),
      ],
    );
  }
}

/// 本地文件页：挂载文件夹 + 已导入视频封面网格。
class LocalFilesPage extends StatefulWidget {
  const LocalFilesPage({super.key});

  @override
  State<LocalFilesPage> createState() => _LocalFilesPageState();
}

class _LocalFilesPageState extends State<LocalFilesPage> {
  bool _importing = false;

  Future<void> _import() async {
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: true,
      );
      final files = (result?.files ?? []).where((f) => f.path != null);
      final picked = <({String name, String source})>[];
      for (final f in files) {
        final persisted = await LocalMediaMetaService.instance.persistImport(
          f.path!,
          'local',
        );
        picked.add((name: f.name, source: persisted));
      }
      if (picked.isEmpty) return;
      await LuMediaVault.instance.addEntries('local', picked);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) _toast(context, '导入失败：${e.toString().split('\n').first}');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasEntries = LuMediaVault.instance.entriesOf('local').isNotEmpty;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      appBar: _appBar(
        context,
        '本地文件',
        actions: [
          IconButton(
            icon: const Icon(Icons.add_rounded, size: 22),
            tooltip: '导入视频文件',
            onPressed: _importing ? null : _import,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const _MountSection(scope: 'local'),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
            child: Text(
              '已导入',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: LuColors.ink2(context),
              ),
            ),
          ),
          if (hasEntries)
            _EntryGrid(kind: 'local', onChanged: () => setState(() {}))
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 18, 14, 8),
              child: Text(
                '还没有导入视频，点右上角 + 导入，或挂载上面的文件夹。',
                style: TextStyle(fontSize: 13, color: LuColors.ink3(context)),
              ),
            ),
        ],
      ),
    );
  }
}

/// 本地私密页：PIN 验证（首次设置）后同本地文件网格 + 私密挂载。
/// 离开页面即重新锁定。
class LocalPrivatePage extends StatefulWidget {
  const LocalPrivatePage({super.key});

  @override
  State<LocalPrivatePage> createState() => _LocalPrivatePageState();
}

class _LocalPrivatePageState extends State<LocalPrivatePage> {
  bool _importing = false;

  @override
  void dispose() {
    LocalPrivatePin.lock();
    super.dispose();
  }

  Future<void> _import() async {
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: true,
      );
      final files = (result?.files ?? []).where((f) => f.path != null);
      final picked = <({String name, String source})>[];
      for (final f in files) {
        final persisted = await LocalMediaMetaService.instance.persistImport(
          f.path!,
          'private',
        );
        picked.add((name: f.name, source: persisted));
      }
      if (picked.isEmpty) return;
      await LuMediaVault.instance.addEntries('private', picked);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) _toast(context, '导入失败：${e.toString().split('\n').first}');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _changePin() async {
    final pin = await _askPin(context, title: '设置新 PIN', confirm: true);
    if (pin == null || !mounted) return;
    await LocalPrivatePin.setPin(pin);
    if (mounted) _toast(context, 'PIN 已更新');
  }

  @override
  Widget build(BuildContext context) {
    if (!LocalPrivatePin.unlocked) {
      return _PrivateGate(onUnlocked: () => setState(() {}));
    }
    final hasEntries = LuMediaVault.instance.entriesOf('private').isNotEmpty;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      appBar: _appBar(
        context,
        '本地私密',
        actions: [
          IconButton(
            icon: const Icon(Icons.lock_outline_rounded, size: 20),
            tooltip: '修改 PIN',
            onPressed: _changePin,
          ),
          IconButton(
            icon: const Icon(Icons.add_rounded, size: 22),
            tooltip: '导入视频文件',
            onPressed: _importing ? null : _import,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const _MountSection(scope: 'private'),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
            child: Text(
              '已导入',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: LuColors.ink2(context),
              ),
            ),
          ),
          if (hasEntries)
            _EntryGrid(kind: 'private', onChanged: () => setState(() {}))
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 18, 14, 8),
              child: Text(
                '还没有导入视频，点右上角 + 导入，或挂载上面的文件夹。',
                style: TextStyle(fontSize: 13, color: LuColors.ink3(context)),
              ),
            ),
        ],
      ),
    );
  }
}

/// PIN 输入对话框：[confirm]=true 时输两遍。返回 PIN 或 null（取消）。
Future<String?> _askPin(
  BuildContext context, {
  required String title,
  bool confirm = false,
}) async {
  var first = '';
  while (true) {
    final controller = TextEditingController();
    final value = await showLuGlassDialog<String>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            first.isEmpty ? title : '再输一遍确认',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: LuColors.ink(context),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '4–6 位数字。忘记 PIN 无法找回，只能清除 App 数据。',
            style: TextStyle(fontSize: 12.5, color: LuColors.ink2(context)),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: controller,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(hintText: 'PIN', isDense: true),
            onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
          ),
          const SizedBox(height: 10),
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
                  child: const Text('确定'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (value == null || !context.mounted) return null;
    if (value.length < 4) {
      _toast(context, 'PIN 至少 4 位数字');
      first = '';
      continue;
    }
    if (!confirm) return value;
    if (first.isEmpty) {
      first = value;
      continue;
    }
    if (first != value) {
      _toast(context, '两遍不一致，重新设置');
      first = '';
      continue;
    }
    return value;
  }
}

class _PrivateGate extends StatefulWidget {
  const _PrivateGate({required this.onUnlocked});

  final VoidCallback onUnlocked;

  @override
  State<_PrivateGate> createState() => _PrivateGateState();
}

class _PrivateGateState extends State<_PrivateGate> {
  final _controller = TextEditingController();
  String _error = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!LocalPrivatePin.isSet) {
      final pin = await _askPin(context, title: '设置私密 PIN', confirm: true);
      if (pin == null || !mounted) return;
      await LocalPrivatePin.setPin(pin);
      widget.onUnlocked();
      return;
    }
    if (LocalPrivatePin.verify(_controller.text.trim())) {
      widget.onUnlocked();
    } else {
      setState(() {
        _error = 'PIN 不对，再试一次';
        _controller.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSet = LocalPrivatePin.isSet;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      appBar: _appBar(context, '本地私密'),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(36, 64, 36, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: 44,
              color: LuColors.ink2(context),
            ),
            const SizedBox(height: 16),
            Text(
              isSet ? '输入 PIN 查看私密视频' : '先设置一个 PIN，之后进私密页都要验证',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: LuColors.ink2(context)),
            ),
            if (isSet) ...[
              const SizedBox(height: 22),
              TextField(
                controller: _controller,
                autofocus: true,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                textAlign: TextAlign.center,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  hintText: 'PIN',
                  errorText: _error.isEmpty ? null : _error,
                ),
                onSubmitted: (_) => _submit(),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _submit,
              child: Text(isSet ? '解锁' : '设置 PIN'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 相册视频页：image_picker 多选导入（拷进沙盒持久化）+ 封面网格。
/// 不引 photo_manager：它能直接列整个相册，但新原生依赖有 CI
/// pub get / Pod 风险，且要全相册权限；多选导入够用且零新依赖。
/// 代价：相册里没导入的视频不会自动出现，导入是副本占一份空间。
class LocalGalleryPage extends StatefulWidget {
  const LocalGalleryPage({super.key});

  @override
  State<LocalGalleryPage> createState() => _LocalGalleryPageState();
}

class _LocalGalleryPageState extends State<LocalGalleryPage> {
  bool _importing = false;

  Future<void> _import() async {
    setState(() => _importing = true);
    try {
      final files = await ImagePicker().pickMultiVideo();
      final picked = <({String name, String source})>[];
      for (final f in files) {
        final persisted = await LocalMediaMetaService.instance.persistImport(
          f.path,
          'gallery',
        );
        picked.add((name: f.name, source: persisted));
      }
      if (picked.isEmpty) return;
      await LuMediaVault.instance.addEntries('gallery', picked);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        _toast(context, '读取相册失败：${e.toString().split('\n').first}');
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasEntries = LuMediaVault.instance.entriesOf('gallery').isNotEmpty;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      appBar: _appBar(
        context,
        '相册视频',
        actions: [
          IconButton(
            icon: const Icon(Icons.add_rounded, size: 22),
            tooltip: '从相册添加',
            onPressed: _importing ? null : _import,
          ),
        ],
      ),
      body: hasEntries
          ? ListView(
              padding: const EdgeInsets.only(bottom: 40),
              children: [
                _EntryGrid(kind: 'gallery', onChanged: () => setState(() {})),
              ],
            )
          : _empty(context, '还没有导入相册视频，点右上角 + 从相册多选添加'),
    );
  }
}

/// 挂载文件夹浏览：根页 startAccess 并递归扫描建树，子文件夹逐级
/// push（access 由根页持有，播放器在上层时 scope 一直有效，退出
/// 根页才 stopAccess）。当前层视频封面网格，点击带本层队列播放。
class LocalFolderPage extends StatefulWidget {
  const LocalFolderPage({super.key, required this.mount})
    : node = null,
      isRoot = true;

  const LocalFolderPage._child({required this.node})
    : mount = null,
      isRoot = false;

  final LocalMount? mount;
  final LocalFolderNode? node;
  final bool isRoot;

  @override
  State<LocalFolderPage> createState() => _LocalFolderPageState();
}

class _LocalFolderPageState extends State<LocalFolderPage> {
  LocalFolderNode? _node;
  bool _loading = true;
  String _error = '';

  /// access 只 start 一次（刷新只重扫），dispose 时配对 stop 一次。
  bool _accessHeld = false;
  String? _rootPath;

  String get _title => widget.mount?.name ?? widget.node?.name ?? '文件夹';

  @override
  void initState() {
    super.initState();
    if (widget.isRoot) {
      _loadRoot();
    } else {
      _node = widget.node;
      _loading = false;
    }
  }

  @override
  void dispose() {
    final mount = widget.mount;
    if (widget.isRoot &&
        _accessHeld &&
        mount != null &&
        LocalMediaNative.supported) {
      unawaited(LocalMediaNative.stopAccess(mount.id));
    }
    super.dispose();
  }

  Future<void> _loadRoot() async {
    final mount = widget.mount!;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      var path = _rootPath ?? mount.path;
      if (LocalMediaNative.supported && !_accessHeld) {
        final resolved = await LocalMediaNative.startAccess(mount.id);
        if (resolved.stale || !resolved.accessible) {
          // startAccess 失败也要配对 stop，引用计数不能漏。
          await LocalMediaNative.stopAccess(mount.id);
          if (!mounted) return;
          setState(() {
            _loading = false;
            _error = '这个文件夹已失效（被移动、改名或权限收回），回上一页重新选择。';
          });
          return;
        }
        _accessHeld = true;
        path = resolved.path;
        _rootPath = path;
      }
      final node = await LocalMediaMetaService.instance.scanFolder(
        path,
        rootName: mount.name,
      );
      if (!mounted) return;
      setState(() {
        _node = node;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取文件夹失败：${e.toString().split('\n').first}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final node = _node;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      appBar: _appBar(
        context,
        _title,
        actions: [
          if (widget.isRoot)
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 20),
              tooltip: '重新扫描',
              onPressed: _loading ? null : _loadRoot,
            ),
        ],
      ),
      body: _loading
          ? const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : _error.isNotEmpty
          ? _empty(context, _error)
          : node == null || node.totalVideos == 0
          ? _empty(context, '这个文件夹里没有视频文件')
          : ListView(
              padding: const EdgeInsets.only(bottom: 40),
              children: [
                for (final folder in node.folders)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    leading: const Icon(
                      Icons.folder_rounded,
                      color: Color(0xFFF0B429),
                    ),
                    title: Text(
                      folder.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      '${folder.totalVideos} 个视频',
                      style: TextStyle(
                        fontSize: 12,
                        color: LuColors.ink3(context),
                      ),
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: LuColors.chev(context),
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => LocalFolderPage._child(node: folder),
                      ),
                    ),
                  ),
                if (node.videos.isNotEmpty)
                  LocalMediaGrid(
                    items: node.videos,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    onTap: (item, index) => luPlay(
                      context,
                      title: item.name,
                      url: item.path,
                      playlist: node.videos
                          .map((e) => (title: e.name, url: e.path))
                          .toList(),
                      index: index,
                    ),
                  ),
              ],
            ),
    );
  }
}
