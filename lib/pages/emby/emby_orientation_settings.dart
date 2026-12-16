import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:XL/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/services/emby/emby_orientation_prefs.dart';

/// 「屏幕方向」三设置项共用的选择面板。
///
/// 截图里是 iOS 原生下拉菜单；LU 这边用双材质弹层实现同一件事：
/// 液态玻璃开走 GlassModalSheet，关走优化实色，布局不变、无白卡。
/// 当前值打勾，点选即保存并关闭。
Future<T?> showEmbyOrientationPicker<T>({
  required BuildContext context,
  required String title,
  required List<T> options,
  required T current,
  required String Function(T option) labelOf,
}) {
  return showAdaptiveBottomSheet<T>(
    context: context,
    maxHeightFactor: 0.55,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LuSpace.page,
          2,
          LuSpace.page,
          LuSpace.page,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 12),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                  color: LuColors.ink(sheetContext),
                ),
              ),
            ),
            // LuGroup 双材质分组卡：玻璃开半透明、关优化实色，
            // 与设置页同一套，无白卡。
            LuGroup(
              margin: EdgeInsets.zero,
              children: [
                for (var i = 0; i < options.length; i++)
                  _PickerRow(
                    label: labelOf(options[i]),
                    selected: options[i] == current,
                    showDivider: i != options.length - 1,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Navigator.of(sheetContext).pop(options[i]);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.label,
    required this.selected,
    required this.showDivider,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool showDivider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      onTap: onTap,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: LuSpace.rowH,
          vertical: 10,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: LuSpace.rowMinHeight - 20,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: -0.15,
                    color: LuColors.ink(context),
                  ),
                ),
              ),
              if (selected)
                const Icon(Icons.check_rounded, size: 19, color: LuColors.blue),
            ],
          ),
        ),
      ),
    );
    if (!showDivider) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 0.8,
          margin: const EdgeInsets.only(left: LuSpace.rowH),
          color: LuColors.hair(context),
        ),
        row,
      ],
    );
  }
}

/// 三个设置项的标题与点选动作，两个设置面（Emby 页签「设置」与
/// 全局「Emby 设置」）共用，避免两边文案/选项长歪。
class EmbyOrientationSettingActions {
  EmbyOrientationSettingActions._();

  static Future<bool> pickEnterMode(BuildContext context) async {
    final picked = await showEmbyOrientationPicker<EmbyOrientationMode>(
      context: context,
      title: '进入播放器屏幕方向',
      options: EmbyOrientationMode.values,
      current: EmbyOrientationPrefs.enterMode,
      labelOf: (mode) => mode.label,
    );
    if (picked == null) return false;
    await EmbyOrientationPrefs.setEnterMode(picked);
    return true;
  }

  static Future<bool> pickSwitchMode(BuildContext context) async {
    final picked = await showEmbyOrientationPicker<EmbyOrientationMode>(
      context: context,
      title: '切换视频后屏幕方向',
      options: EmbyOrientationMode.values,
      current: EmbyOrientationPrefs.switchMode,
      labelOf: (mode) => mode.label,
    );
    if (picked == null) return false;
    await EmbyOrientationPrefs.setSwitchMode(picked);
    return true;
  }

  static Future<bool> pickLandscapeSide(BuildContext context) async {
    final picked = await showEmbyOrientationPicker<EmbyLandscapeSide>(
      context: context,
      title: '设备横屏方向',
      options: EmbyLandscapeSide.values,
      current: EmbyOrientationPrefs.landscapeSide,
      labelOf: (side) => side.label,
    );
    if (picked == null) return false;
    await EmbyOrientationPrefs.setLandscapeSide(picked);
    return true;
  }
}
