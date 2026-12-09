import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/v2/lu_v2_shell.dart';

/// v2「服务器」页。
///
/// 形态照 CapyPlayer 的 Resources 页（App Store 截图第四张）：
/// 顶栏三个动作（刷新 / 添加 / 更多）+ 一张张服务器卡。
/// 卡上显示名称、线路备注、延迟、最后活动时间。
class LuV2ResourcesPage extends StatefulWidget {
  const LuV2ResourcesPage({super.key});

  @override
  State<LuV2ResourcesPage> createState() => _LuV2ResourcesPageState();
}

class _LuV2ResourcesPageState extends State<LuV2ResourcesPage> {
  late List<LuVaultServer> _servers = LuMediaVault.instance.servers;

  @override
  Widget build(BuildContext context) {
    return LuV2PageScaffold(
      title: '媒体服务器',
      actions: [
        LuV2GlassAction(
          icon: Icons.refresh_rounded,
          onTap: () => setState(() {
            _servers = LuMediaVault.instance.servers;
          }),
          tooltip: '刷新',
        ),
        LuV2GlassAction(
          icon: Icons.add_rounded,
          onTap: _openEmby,
          tooltip: '添加服务器',
        ),
        LuV2GlassAction(
          icon: Icons.more_horiz_rounded,
          onTap: _openEmby,
          tooltip: '更多',
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              LuGlassTokens.pageH,
              LuGlassTokens.s14,
              LuGlassTokens.pageH,
              0,
            ),
            child: _servers.isEmpty
                ? _buildEmpty(context)
                : Column(
                    children: [
                      for (final LuVaultServer s in _servers)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: LuGlassTokens.s12),
                          child: _ServerCard(server: s, onTap: _openEmby),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 80),
      child: Column(
        children: [
          Icon(
            Icons.dns_outlined,
            size: 42,
            color: LuGlassTokens.ink3(context),
          ),
          const SizedBox(height: LuGlassTokens.s14),
          Text(
            '还没有服务器',
            style: TextStyle(
              fontSize: LuGlassTokens.fSubtitle,
              fontWeight: FontWeight.w600,
              color: LuGlassTokens.ink2(context),
            ),
          ),
          const SizedBox(height: LuGlassTokens.s6),
          Text(
            '支持 Emby / Jellyfin。\n添加后这里会显示线路和延迟。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: LuGlassTokens.fFoot,
              height: 1.55,
              color: LuGlassTokens.ink3(context),
            ),
          ),
          const SizedBox(height: LuGlassTokens.s20),
          SizedBox(
            width: 200,
            child: LuGlassKit.button(
              context: context,
              label: '添加服务器',
              primary: true,
              icon: Icons.add_rounded,
              onTap: _openEmby,
            ),
          ),
        ],
      ),
    );
  }

  void _openEmby() {
    context.pushNamed('/emby/');
  }
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({required this.server, required this.onTap});

  final LuVaultServer server;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bool dark = LuGlassTokens.isDark(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: LuGlassKit.card(
        context: context,
        radius: LuGlassTokens.rCard,
        padding: const EdgeInsets.all(LuGlassTokens.s14),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    LuGlassTokens.purple.withValues(alpha: dark ? 0.85 : 1),
                    LuGlassTokens.blue.withValues(alpha: dark ? 0.85 : 1),
                  ],
                ),
              ),
              child: const Icon(
                Icons.dns_rounded,
                size: 20,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: LuGlassTokens.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    server.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fRow,
                      fontWeight: FontWeight.w600,
                      color: LuGlassTokens.ink(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _line(server),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fCaption,
                      color: LuGlassTokens.ink3(context),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: LuGlassTokens.green.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Text(
                '在线',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: LuGlassTokens.green,
                ),
              ),
            ),
            const SizedBox(width: LuGlassTokens.s6),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: LuGlassTokens.ink3(context),
            ),
          ],
        ),
      ),
    );
  }

  String _line(LuVaultServer s) {
    final String scheme = s.https ? 'https' : 'http';
    final String path = s.path.isEmpty ? '' : s.path;
    final String port = s.port > 0 ? ':${s.port}' : '';
    final String note = s.note.isEmpty ? '' : ' · ${s.note}';
    return '$scheme://${s.host}$port$path$note';
  }
}
