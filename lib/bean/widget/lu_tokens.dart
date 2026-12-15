import 'package:flutter/material.dart';

/// LU 全局设计令牌：唯一间距 / 圆角 / 行高来源。
///
/// 历史问题是每个页面各写一套数字：设置页边距 16、Emby 分组 20、
/// 行内边距 15、分隔线 16、图标盒 28/30 混用，同一屏左右对不齐。
/// 现在所有设置行、Emby 弹层、分组卡都从这里取数，改一处全 app 跟随。
/// LU 表面色板：浅色也不使用白卡。
///
/// 旧版把浅色卡面做成 #F5F7FA、Material Card 甚至是纯白，
/// 在真机上仍然读作一整片白卡。这里把页面、卡面、抬升面和凹陷面
/// 全部压到有明确蓝灰色相的层级；玻璃模式只改变透明度与高光，
/// 实色模式使用同一组色，布局不随材质开关变化。
class LuSurfacePalette {
  LuSurfacePalette._();

  static const lightPage = Color(0xFFD8E1EE);
  static const lightCard = Color(0xFFC4D2E4);
  static const lightRaised = Color(0xFFB6C7DC);
  static const lightSunken = Color(0xFFA9BCD4);
  static const lightGlassTop = Color(0xFFD3DFEE);
  static const lightGlassBottom = Color(0xFFB4C6DB);
  static const lightInk = Color(0xFF101827);
  static const lightInk2 = Color(0xFF3F5068);
  static const lightInk3 = Color(0xFF53677F);
  static const lightHair = Color(0x2B243A56);
  static const lightOutline = Color(0xFF8FA3BC);
  static const lightOutlineVariant = Color(0xFFA9BAD0);

  static const darkPage = Color(0xFF101216);
  static const darkCard = Color(0xFF1C1F26);
  static const darkRaised = Color(0xFF262A33);
  static const darkSunken = Color(0xFF15171C);
}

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
  // B 版：与液态底栏同材质——半透蓝灰渐变、顶部高光、细描边、彩色光晕。
  // 玻璃关时同布局实色，只换材质。
  return BoxDecoration(
    color: glassEnabled ? null : card,
    gradient: glassEnabled
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? [
                    Colors.white.withValues(alpha: frostEnabled ? 0.18 : 0.13),
                    card.withValues(alpha: frostEnabled ? 0.72 : 0.58),
                  ]
                : [
                    LuSurfacePalette.lightGlassTop.withValues(
                      alpha: frostEnabled ? 0.78 : 0.62,
                    ),
                    LuSurfacePalette.lightGlassBottom.withValues(
                      alpha: frostEnabled ? 0.66 : 0.50,
                    ),
                  ],
          )
        : null,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: glassEnabled
          ? (dark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.white.withValues(alpha: 0.34))
          : hair,
    ),
    boxShadow: [
      BoxShadow(
        color: const Color(0xFF243A56).withValues(alpha: dark ? 0.24 : 0.12),
        blurRadius: glassEnabled ? 18 : 14,
        offset: const Offset(0, 4),
      ),
      if (glassEnabled)
        BoxShadow(
          color: const Color(0xFF5E9BFF).withValues(alpha: dark ? 0.14 : 0.10),
          blurRadius: 22,
          spreadRadius: -6,
          offset: const Offset(0, 6),
        ),
    ],
  );
}

/// 资源类型小色点：B 版资源卡不再整卡染色，只用色点标识类型。
class LuColorDot extends StatelessWidget {
  const LuColorDot({super.key, required this.color, this.size = 9});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      boxShadow: [
        BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 6),
      ],
    ),
  );
}
