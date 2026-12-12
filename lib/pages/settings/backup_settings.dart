import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/dialog/dialog_helper.dart';
import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:XL/bean/widget/clay.dart';
import 'package:XL/plugins/plugins_controller.dart';
import 'package:XL/services/backup/config_backup_service.dart';

/// 备份与迁移：导出/导入全量配置包（JSON 文件）。
///
/// 默认不含凭据；含凭据时强烈建议设口令加密。导入先预览再确认，
/// 可选合并（同 id 取新）或替换（以备份为准）。
class BackupSettingsPage extends StatefulWidget {
  const BackupSettingsPage({super.key});

  @override
  State<BackupSettingsPage> createState() => _BackupSettingsPageState();
}

class _BackupSettingsPageState extends State<BackupSettingsPage> {
  bool _busy = false;

  PluginsController get _plugins => inject<PluginsController>();

  void _toast(String message) =>
      KazumiDialog.showToast(context: context, message: message);

  Future<void> _export() async {
    if (_busy) return;
    final options = await KazumiDialog.show<({bool secrets, String password})>(
      context: context,
      builder: (_) => const _ExportOptionsDialog(),
    );
    if (options == null || !mounted) return;
    if (options.secrets && options.password.isEmpty) {
      final confirmed = await ClayDialog.confirm(
        context,
        title: '明文包含凭据？',
        message: '备份文件将明文包含服务器密码与登录令牌，拿到文件的人就能登录你的服务器。'
            '建议取消并设置口令加密。仍要继续吗？',
        icon: Icons.warning_amber_rounded,
        confirmLabel: '仍要导出',
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final bytes = await ConfigBackupService.export(
        pluginsController: _plugins,
        includeSecrets: options.secrets,
        password: options.password,
      );
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .substring(0, 19);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '保存 LU 备份',
        fileName: 'lu-backup-$stamp.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        bytes: bytes,
        lockParentWindow: true,
      );
      if (!mounted) return;
      _toast(path == null ? '已取消导出' : '备份已导出');
    } catch (e) {
      if (mounted) _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择 LU 备份文件',
      type: FileType.custom,
      allowedExtensions: const ['json'],
      withData: true,
      lockParentWindow: true,
    );
    final bytes = result?.files.single.bytes;
    if (bytes == null || !mounted) return;

    BackupPackage package;
    try {
      package = ConfigBackupService.parse(Uint8List.fromList(bytes));
    } on BackupException catch (e) {
      if (!e.needsPassword) {
        _toast(e.message);
        return;
      }
      final password = await KazumiDialog.show<String>(
        context: context,
        builder: (_) => const _PasswordDialog(),
      );
      if (password == null || password.isEmpty || !mounted) return;
      try {
        package = ConfigBackupService.parse(Uint8List.fromList(bytes),
            password: password);
      } on BackupException catch (e2) {
        _toast(e2.message);
        return;
      }
    }
    if (!mounted) return;

    final mode = await KazumiDialog.show<BackupImportMode>(
      context: context,
      builder: (_) => _ImportPreviewDialog(package: package),
    );
    if (mode == null || !mounted) return;
    if (mode == BackupImportMode.replace) {
      final confirmed = await ClayDialog.confirm(
        context,
        title: '替换现有数据？',
        message: '现有设置、追番、历史、服务器与规则源将被备份内容整表替换'
            '（下载与缓存不受影响）。此操作不可撤销，继续吗？',
        icon: Icons.warning_amber_rounded,
        confirmLabel: '替换导入',
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final summary = await ConfigBackupService.importPackage(
        package,
        mode: mode,
        pluginsController: _plugins,
      );
      if (mounted) _toast(summary);
    } catch (e) {
      if (mounted) _toast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: const Text('备份与迁移'),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: const Text('全量配置包'),
            bottomInfo: const Text(
              '包含全部设置、服务器与云盘账号（默认不含密码/令牌）、追番、'
              '播放历史、搜索历史、弹幕屏蔽词与规则源。换机或重装后导入即可恢复；'
              '不含凭据的包导入后服务器需要重新登录。',
            ),
            tiles: [
              SettingsTile(
                leading: Icons.upload_file_rounded,
                title: const Text('导出备份'),
                description: const Text('保存为 JSON 文件，可选含凭据与口令加密'),
                trailing: const Icon(Icons.chevron_right_rounded),
                enabled: !_busy,
                onPressed: (_) => _export(),
              ),
              SettingsTile(
                leading: Icons.download_rounded,
                title: const Text('导入备份'),
                description: const Text('先预览内容，再选合并或替换'),
                trailing: const Icon(Icons.chevron_right_rounded),
                enabled: !_busy,
                onPressed: (_) => _import(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ExportOptionsDialog extends StatefulWidget {
  const _ExportOptionsDialog();

  @override
  State<_ExportOptionsDialog> createState() => _ExportOptionsDialogState();
}

class _ExportOptionsDialogState extends State<_ExportOptionsDialog> {
  bool _secrets = false;
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      icon: Icons.upload_file_rounded,
      title: '导出备份',
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('包含凭据'),
            subtitle: const Text('服务器密码、登录令牌等，默认不包含'),
            value: _secrets,
            onChanged: (value) => setState(() => _secrets = value),
          ),
          if (_secrets) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '加密口令（强烈建议设置）',
                hintText: '导入时需要输入同一口令',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '设置口令后整包加密；不设口令则凭据以明文写进文件。',
              style: TextStyle(fontSize: 12.5),
            ),
          ],
        ],
      ),
      actions: [
        ClayButton(
          tone: ClayTone.subtle,
          height: 44,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ClayButton(
          tone: ClayTone.accent,
          height: 44,
          onPressed: () => Navigator.of(context)
              .pop((secrets: _secrets, password: _password.text)),
          child: const Text('导出'),
        ),
      ],
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      icon: Icons.lock_rounded,
      title: '备份已加密',
      content: TextField(
        controller: _password,
        obscureText: true,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: '口令',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        ClayButton(
          tone: ClayTone.subtle,
          height: 44,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ClayButton(
          tone: ClayTone.accent,
          height: 44,
          onPressed: () => Navigator.of(context).pop(_password.text),
          child: const Text('解密'),
        ),
      ],
    );
  }
}

class _ImportPreviewDialog extends StatelessWidget {
  const _ImportPreviewDialog({required this.package});

  final BackupPackage package;

  @override
  Widget build(BuildContext context) {
    final exported = package.exportedAt.isEmpty
        ? '未知时间'
        : package.exportedAt.replaceFirst('T', ' ').split('.').first;
    return ClayDialog(
      icon: Icons.download_rounded,
      title: '导入备份',
      scrollable: true,
      message: '导出于 $exported'
          '${package.appVersion.isEmpty ? '' : ' · LU ${package.appVersion}'}\n'
          '${package.summary}\n\n'
          '合并：与现有数据合并，同条目取较新的一份。\n'
          '替换：以备份为准整表替换（下载与缓存不受影响）。',
      actions: [
        ClayButton(
          tone: ClayTone.subtle,
          height: 44,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ClayButton(
          tone: ClayTone.subtle,
          height: 44,
          onPressed: () =>
              Navigator.of(context).pop(BackupImportMode.replace),
          child: const Text('替换'),
        ),
        ClayButton(
          tone: ClayTone.accent,
          height: 44,
          onPressed: () =>
              Navigator.of(context).pop(BackupImportMode.merge),
          child: const Text('合并导入'),
        ),
      ],
    );
  }
}
