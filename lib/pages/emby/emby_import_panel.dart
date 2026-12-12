import 'package:flutter/material.dart';

import 'package:XL/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';

/// 导入服务器面板：恢复 Clara 设计的面板式导入 UI。
///
/// 之前重复入口清理把导入收敛成了上下文菜单，面板没了；现在恢复为
/// 底部面板：标题居中、来源等宽网格、左右对称边距，材质跟随
/// 液态玻璃总开关（玻璃开 GlassModalSheet，关优化实色）。
/// 返回选中的来源 type（'scan' = 扫码添加），取消返回 null。
Future<String?> showLuImportServerPanel(BuildContext context) {
  return showAdaptiveBottomSheet<String>(
    context: context,
    maxHeightFactor: 0.72,
    builder: (context) => const _ImportServerPanel(),
  );
}

const _entries = <(String, String, IconData, String)>[
  ('Emby', 'emby', Icons.play_circle_outline_rounded, '手动登录'),
  ('Jellyfin', 'jellyfin', Icons.play_circle_outline_rounded, 'Quick Connect'),
  ('Plex', 'plex', Icons.open_in_browser_rounded, '浏览器授权'),
  ('飞牛影视', 'feiniu', Icons.movie_outlined, '账号登录'),
  ('阿里网盘', 'aliyun', Icons.cloud_outlined, '浏览器授权'),
  ('百度网盘', 'baidu', Icons.cloud_outlined, '浏览器授权'),
  ('OneDrive', 'onedrive', Icons.cloud_outlined, '浏览器授权'),
  ('Dropbox', 'dropbox', Icons.cloud_outlined, '浏览器授权'),
  ('123云盘', '123', Icons.cloud_outlined, '账号密码'),
  ('115网盘', '115', Icons.cloud_outlined, '扫码登录'),
  ('WebDAV', 'webdav', Icons.cloud_outlined, '地址 + 账号'),
  ('SMB', 'smb', Icons.folder_shared_outlined, '局域网共享'),
  ('FTP', 'ftp', Icons.swap_vert_rounded, '地址 + 账号'),
  ('扫码添加', 'scan', Icons.qr_code_scanner_rounded, '扫码 / 粘贴'),
];

class _ImportServerPanel extends StatelessWidget {
  const _ImportServerPanel();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LuSpace.page,
          4,
          LuSpace.page,
          LuSpace.sheetBottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '导入服务器',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: LuColors.ink(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '选一种来源导入，导入后首页就是你的媒体库；没导入时首页先逛 TMDB。',
              textAlign: TextAlign.center,
              style: LuText.rowSub(context),
            ),
            const SizedBox(height: LuSpace.sectionGap),
            Flexible(
              child: GridView.builder(
                shrinkWrap: true,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.05,
                ),
                itemCount: _entries.length,
                itemBuilder: (context, index) {
                  final (label, type, icon, hint) = _entries[index];
                  return _ImportTile(
                    label: label,
                    icon: icon,
                    hint: hint,
                    onTap: () => Navigator.of(context).pop(type),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportTile extends StatelessWidget {
  const _ImportTile({
    required this.label,
    required this.icon,
    required this.hint,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) => LuPressScale(
        onTap: onTap,
        scale: 0.96,
        semanticLabel: '导入$label',
        child: Container(
          decoration: luGroupDecoration(
            context,
            card: LuColors.card(context),
            hair: LuColors.hair(context),
            glassEnabled: state.enabled,
            frostEnabled: state.frostEnabled,
            radius: LuRadius.card,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: LuSpace.iconBox + 8,
                height: LuSpace.iconBox + 8,
                decoration: BoxDecoration(
                  color: LuColors.searchFill(context),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 20, color: LuColors.blue),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: LuColors.ink(context),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: LuColors.ink3(context)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
