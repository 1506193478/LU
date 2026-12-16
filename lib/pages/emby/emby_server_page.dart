import 'package:flutter/material.dart';

import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/widget/clay.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_server_form_page.dart';
import 'package:XL/pages/emby/emby_widgets.dart';
import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/services/emby/emby_service.dart';

/// 服务器列表：切换、编辑、删除。
class EmbyServerPage extends StatelessWidget {
  const EmbyServerPage({super.key});

  @override
  Widget build(BuildContext context) {
    final service = EmbyService.instance;
    return SettingsDetailScaffold(
      title: const Text('Emby 服务器'),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Center(
            child: LuAdaptiveIconButton(
              icon: Icons.add_rounded,
              iconSize: 20,
              size: 36,
              semanticLabel: '添加服务器',
              onTap: () => _edit(context, null),
            ),
          ),
        ),
      ],
      body: ValueListenableBuilder<int>(
        valueListenable: service.revision,
        builder: (context, _, _) => _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final service = EmbyService.instance;
    final servers = service.servers;
    final active = service.activeServer;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ServerSummary(count: servers.length, activeName: active?.name),
                const SizedBox(height: 18),
                if (servers.isEmpty) ...[
                  const EmbyIntro(
                    icon: Icons.dns_rounded,
                    title: '还没有服务器',
                    description: '添加一个 Emby 或 Jellyfin 服务器，就能浏览上面的媒体库。',
                  ),
                  const SizedBox(height: 20),
                ] else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Row(
                      children: [
                        Text(
                          '已保存的服务器',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                            color: LuColors.ink2(context),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '点按编辑 · 菜单切换',
                          style: TextStyle(
                            fontSize: 12,
                            color: LuColors.ink3(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  LuGlassBuilder(
                    builder: (context, glass) => Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: luGroupDecoration(
                        context,
                        card: LuColors.card(context),
                        hair: LuColors.hair(context),
                        glassEnabled: glass.enabled,
                        frostEnabled: glass.frostEnabled,
                        radius: 24,
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < servers.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 1,
                                thickness: 0.7,
                                indent: 74,
                                endIndent: 16,
                                color: LuColors.hair(context),
                              ),
                            _ServerTile(
                              server: servers[i],
                              isActive: active?.id == servers[i].id,
                              onTap: () => _edit(context, servers[i]),
                              onActivate: () async {
                                await service.setActive(servers[i].id);
                                if (context.mounted) {
                                  Navigator.of(context).maybePop();
                                }
                              },
                              onDelete: () => _delete(context, servers[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                _AddServerButton(onTap: () => _edit(context, null)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, EmbyServer? server) async {
    // 新增和编辑都进入唯一的导入表单；不再保留整页「添加服务器」。
    if (server == null) {
      await showEmbyServerSheet(context, type: 'emby');
      return;
    }

    LuVaultServer? vault;
    for (final item in LuMediaVault.instance.servers) {
      if (item.id == server.id) {
        vault = item;
        break;
      }
    }
    final existing = vault ?? _vaultFromEmbyServer(server);
    await showEmbyServerSheet(
      context,
      type: existing.type,
      existing: existing,
      existingEmbyServer: server,
    );
  }

  LuVaultServer _vaultFromEmbyServer(EmbyServer server) {
    final uri = Uri.tryParse(server.url);
    final host = uri?.host ?? server.url;
    return LuVaultServer(
      id: server.id,
      type: 'emby',
      name: server.name,
      host: host.contains(':') ? '[$host]' : host,
      path: uri?.path ?? '',
      port: uri?.hasPort == true ? uri!.port : 0,
      https: uri?.scheme == 'https',
      user: server.userName,
      backupLines: [
        for (var i = 0; i < server.backupUrls.length; i++)
          _backupLineFromUrl(server.id, i, server.backupUrls[i]),
      ],
    );
  }

  LuBackupLine _backupLineFromUrl(String serverId, int index, String url) {
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? url;
    return LuBackupLine(
      id: '$serverId-backup-$index',
      host: host.contains(':') ? '[$host]' : host,
      path: uri?.path ?? '',
      port: uri?.hasPort == true ? uri!.port : 0,
      https: uri?.scheme == 'https',
    );
  }

  Future<void> _delete(BuildContext context, EmbyServer server) async {
    final confirmed = await ClayDialog.confirm(
      context,
      title: '删除这台服务器？',
      message: '只会删掉 LU 里保存的地址和登录凭据，不影响 Emby 服务端本身。',
      icon: Icons.delete_outline_rounded,
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    // 两处一致：EmbyService 与资源库 Vault 同 id 条目一起删，
    // 否则资源库里留一张打不开的幽灵卡（资源库删除本来就两边都删）。
    await EmbyService.instance.remove(server.id);
    await LuMediaVault.instance.removeServer(server.id);
  }
}

class _ServerSummary extends StatelessWidget {
  const _ServerSummary({required this.count, required this.activeName});

  final int count;
  final String? activeName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = LuColors.isDark(context);
    return LuGlassBuilder(
      builder: (context, glass) => Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xFF2A2D38), Color(0xFF1C1F26)]
                : const [
                    LuSurfacePalette.lightGlassTop,
                    LuSurfacePalette.lightRaised,
                  ],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: dark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.white.withValues(alpha: glass.enabled ? 0.38 : 0.24),
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(
                0xFF243A56,
              ).withValues(alpha: dark ? 0.28 : 0.12),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    theme.colorScheme.primary,
                    Color.lerp(theme.colorScheme.primary, LuColors.blue, 0.45)!,
                  ],
                ),
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Icon(
                Icons.dns_rounded,
                color: Colors.white,
                size: 23,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activeName == null ? '尚未连接服务器' : '当前：$activeName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: LuColors.ink(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    count == 0 ? '添加后可浏览媒体库' : '共 $count 台已保存服务器',
                    style: TextStyle(
                      fontSize: 13,
                      color: LuColors.ink2(context),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: LuColors.searchFill(context).withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: LuColors.hair(context)),
              ),
              child: Text(
                '$count 台',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: LuColors.ink2(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddServerButton extends StatelessWidget {
  const _AddServerButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LuPressScale(
      onTap: onTap,
      scale: 0.985,
      semanticLabel: '添加服务器',
      child: Container(
        height: 54,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              theme.colorScheme.primary,
              Color.lerp(theme.colorScheme.primary, LuColors.blue, 0.42)!,
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: theme.colorScheme.primary.withValues(alpha: 0.28),
              blurRadius: 18,
              offset: const Offset(0, 7),
            ),
          ],
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: Colors.white, size: 20),
            SizedBox(width: 7),
            Text(
              '添加服务器',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerTile extends StatelessWidget {
  const _ServerTile({
    required this.server,
    required this.isActive,
    required this.onTap,
    required this.onActivate,
    required this.onDelete,
  });

  final EmbyServer server;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onActivate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = LuColors.isDark(context);
    return Material(
      color: isActive
          ? theme.colorScheme.primary.withValues(alpha: dark ? 0.16 : 0.12)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: isActive
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            theme.colorScheme.primary,
                            Color.lerp(
                              theme.colorScheme.primary,
                              LuColors.blue,
                              0.45,
                            )!,
                          ],
                        )
                      : null,
                  color: isActive ? null : LuColors.searchFill(context),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isActive
                        ? Colors.white.withValues(alpha: 0.22)
                        : LuColors.hair(context),
                  ),
                ),
                child: Icon(
                  isActive ? Icons.check_rounded : Icons.dns_outlined,
                  size: 21,
                  color: isActive ? Colors.white : LuColors.ink2(context),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            server.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                              color: LuColors.ink(context),
                            ),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.16,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '当前',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      server.userName.isEmpty
                          ? server.url
                          : '${server.userName} · ${server.url}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.25,
                        color: LuColors.ink2(context),
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '更多',
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: LuColors.ink2(context),
                ),
                onSelected: (value) {
                  if (value == 'activate') onActivate();
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (context) => [
                  if (!isActive)
                    const PopupMenuItem(
                      value: 'activate',
                      child: Text('设为当前服务器'),
                    ),
                  const PopupMenuItem(value: 'delete', child: Text('删除')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
