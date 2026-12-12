import 'package:flutter/material.dart';

/// LU 全局设计令牌：唯一间距 / 圆角 / 行高来源。
///
/// 历史问题是每个页面各写一套数字：设置页边距 16、Emby 分组 20、
/// 行内边距 15、分隔线 16、图标盒 28/30 混用，同一屏左右对不齐。
/// 现在所有设置行、Emby 弹层、分组卡都从这里取数，改一处全 app 跟随。
class LuSpace {
  LuSpace._();

  /// 页面左右边距（设置、Emby、我的、弹层内容统一）。
  static const double page = 16;

  /// 行内左右内边距，与 [page] 同值，行内容与卡片边缘视觉对齐。
  static const double rowH = 16;

  /// 设置行 / 弹层行最小高度（单行标题时）。
  static const double rowMinHeight = 54;

  /// 分组之间、分组与标签之间的纵向节奏。
  static const double sectionGap = 16;
  static const double labelGap = 7;

  /// 行首图标盒：全 app 唯一尺寸。
  static const double iconBox = 30;
  static const double iconRadius = 9;
  static const double iconGap = 12;

  /// 分隔线左缩进：与标题文字左边缘对齐（rowH + iconBox + iconGap）。
  static const double dividerInset = rowH + iconBox + iconGap;

  /// 弹层顶栏高度与左右操作区宽度（两侧等宽，标题才真正居中）。
  static const double sheetBarHeight = 54;
  static const double sheetBarSide = 76;

  /// 弹层底部安全留白（再叠加系统 safe area）。
  static const double sheetBottom = 20;
}

class LuRadius {
  LuRadius._();

  /// 分组卡（设置分组、Emby SheetGroup、LuGroup）。
  static const double group = 20;

  /// 独立卡片（资源库卡、统计卡）。
  static const double card = 18;

  /// 底部弹层顶圆角。
  static const double sheet = 28;

  /// 输入胶囊 / 搜索条。
  static const double field = 12;

  /// 小胶囊（数值标签、筛选 chip 的实色底）。
  static const double chip = 10;
}

/// 分组卡的统一表面：液态玻璃开 = 半透明材质面 + 高光描边；
/// 关 = 优化实色面 + 发丝描边 + 柔和投影。两种材质同圆角、同边距，
/// 只换材质，不回退任何旧界面。颜色由调用方按主题传入（见 LuColors）。
BoxDecoration luGroupDecoration(
  BuildContext context, {
  required Color card,
  required Color hair,
  required bool glassEnabled,
  required bool frostEnabled,
  double radius = LuRadius.group,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    color: glassEnabled
        ? card.withValues(alpha: frostEnabled ? 0.78 : 0.9)
        : card,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: glassEnabled
          ? (dark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.white.withValues(alpha: 0.55))
          : hair,
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.24 : 0.05),
        blurRadius: glassEnabled ? 18 : 14,
        offset: const Offset(0, 4),
      ),
    ],
  );
}
