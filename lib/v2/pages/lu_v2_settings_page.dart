import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/v2/lu_v2_shell.dart';
import 'package:XL/v2/settings/lu_v2_settings_page.dart';
import 'package:XL/v2/settings/lu_v2_settings_specs.dart';

/// v2「设置」页。
///
/// 形态照 CapyPlayer 的 Settings：分组玻璃卡 + 每行一条设置，行内带彩色图标。
/// 内容全部来自 [luV2SettingDefs]，加一项设置只需要在规格文件里加一行，
/// 不用回来改这个文件。
class LuV2SettingsPage extends StatelessWidget {
  const LuV2SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LuV2PageScaffold(
      title: '设置',
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              LuGlassTokens.pageH,
              LuGlassTokens.s16,
              LuGlassTokens.pageH,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _accountCard(context),
                const SizedBox(height: LuGlassTokens.s20),
                ..._hubSections(context),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _hubSections(BuildContext context) {
    final List<Widget> out = <Widget>[];
    for (final LuV2HubGroup group in LuV2HubGroup.values) {
      final List<LuV2SettingDef> defs =
          luV2SettingDefs.where((LuV2SettingDef d) => d.hubGroup == group).toList();
      if (defs.isEmpty) continue;
      out.add(
        LuGlassKit.group(
          context: context,
          header: _groupTitle(group),
          children: [
            for (final LuV2SettingDef d in defs)
              LuGlassKit.row(
                context: context,
                icon: d.icon,
                iconColor: d.color,
                title: d.title,
                onTap: () =>
                    context.pushNamed('${LuV2SettingsRoot.path}${d.path}'),
              ),
          ],
        ),
      );
      out.add(const SizedBox(height: LuGlassTokens.s20));
    }

    // 老设置页里还有几块 v2 没重画（同步、插件、更新），
    // 直接挂在这，别让功能凭空消失。
    out.add(
      LuGlassKit.group(
        context: context,
        header: '更多',
        children: [
          LuGlassKit.row(
            context: context,
            icon: Icons.sync_rounded,
            iconColor: LuGlassTokens.green,
            title: '同步与备份',
            onTap: () => context.pushNamed('/settings/sync'),
          ),
          LuGlassKit.row(
            context: context,
            icon: Icons.cloud_upload_outlined,
            iconColor: LuGlassTokens.blue,
            title: 'WebDAV',
            onTap: () => context.pushNamed('/settings/webdav'),
          ),
          LuGlassKit.row(
            context: context,
            icon: Icons.extension_outlined,
            iconColor: LuGlassTokens.amber,
            title: '规则与插件',
            onTap: () => context.pushNamed('/settings/plugin'),
          ),
          LuGlassKit.row(
            context: context,
            icon: Icons.system_update_rounded,
            iconColor: LuGlassTokens.purple,
            title: '检查更新',
            onTap: () => context.pushNamed('/settings/update'),
          ),
          LuGlassKit.row(
            context: context,
            icon: Icons.auto_awesome_rounded,
            iconColor: LuGlassTokens.amber,
            title: 'AI 服务',
            subtitle: '字幕翻译与实时翻译',
            onTap: () => context.pushNamed('${LuV2SettingsRoot.path}/ai'),
          ),
        ],
      ),
    );
    return out;
  }

  String _groupTitle(LuV2HubGroup group) => switch (group) {
        LuV2HubGroup.playback => '播放与画面',
        LuV2HubGroup.media => '媒体与投送',
        LuV2HubGroup.system => '系统',
        LuV2HubGroup.about => '应用',
      };

  Widget _accountCard(BuildContext context) {
    return LuGlassKit.card(
      context: context,
      radius: LuGlassTokens.rCard,
      padding: const EdgeInsets.all(LuGlassTokens.s16),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [LuGlassTokens.purple, Color(0xFF35C2FF)],
              ),
            ),
            child: const Center(
              child: Text(
                'L',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(width: LuGlassTokens.s14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'LU',
                  style: TextStyle(
                    fontSize: LuGlassTokens.fSubtitle,
                    fontWeight: FontWeight.w600,
                    color: LuGlassTokens.ink(context),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '液态玻璃版',
                  style: TextStyle(
                    fontSize: LuGlassTokens.fFoot,
                    color: LuGlassTokens.ink3(context),
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: LuGlassTokens.ink3(context),
          ),
        ],
      ),
    );
  }
}

/// v2 设置路由根。
class LuV2SettingsRoot {
  static const String path = '/v2/settings';
}

/// 单个 v2 设置子页。规格由 [LuV2SettingDef] 提供，路由表里只写一行。
class LuV2SettingDetailPage extends StatelessWidget {
  const LuV2SettingDetailPage({super.key, required this.def});

  final LuV2SettingDef def;

  @override
  Widget build(BuildContext context) {
    return LuV2SettingLayout(
      title: def.title,
      subtitle: def.subtitle,
      sections: def.build(),
    );
  }
}
