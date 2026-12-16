import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:XL/bean/dialog/lu_context_panel.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/bean/widget/window_drag.dart';

/// LU 设计令牌与基础组件（颜色 / 字号 / 分组 / 行）。
///
/// 不再使用旧 LU 分组卡：浅色是明确的蓝灰材质面（页面 #D8E1EE、
/// 卡面 #C4D2E4，不再是近白雾面），深色是石墨面；液态玻璃开时分组卡变半透明材质面，
/// 关时是优化实色面，布局、边距、圆角两种材质完全一致。
/// 间距/圆角/行高统一取 lu_tokens.dart 的 LuSpace / LuRadius。
/// 页面底部要给「二级导航胶囊」让出的高度。
///
/// 胶囊浮在 App 底栏上方 6dp、本体 32 高，再留一点呼吸空间。三个页签的
/// 滚动列表统一用它，否则最后一行会被胶囊压住（原来写死 120，胶囊落到
/// 底栏上沿之后正好差一截）。
const double luSubDockClearance = 168;

class LuColors {
  LuColors._();

  /// 页面底色：浅色蓝灰雾面 / 深色石墨。
  static Color page(BuildContext context) =>
      isDark(context) ? LuSurfacePalette.darkPage : LuSurfacePalette.lightPage;

  /// 卡面：浅色带调雾面（不是纯白），深色石墨面。
  static Color card(BuildContext context) =>
      isDark(context) ? LuSurfacePalette.darkCard : LuSurfacePalette.lightCard;

  /// 卡面之上的次级面（输入胶囊、选中底、嵌套块）。
  static Color cardRaised(BuildContext context) => isDark(context)
      ? LuSurfacePalette.darkRaised
      : LuSurfacePalette.lightRaised;

  /// `--ink` 主文字。
  static Color ink(BuildContext context) =>
      isDark(context) ? const Color(0xFFF2F2F5) : LuSurfacePalette.lightInk;

  /// `--ink2` 次级文字。
  static Color ink2(BuildContext context) =>
      isDark(context) ? const Color(0xFFA5A5AC) : LuSurfacePalette.lightInk2;

  /// `--ink3` 弱文字。
  static Color ink3(BuildContext context) =>
      isDark(context) ? const Color(0xFF74747C) : LuSurfacePalette.lightInk3;

  /// `--hair` 分隔线。
  static Color hair(BuildContext context) => isDark(context)
      ? Colors.white.withValues(alpha: 0.09)
      : LuSurfacePalette.lightHair;

  /// `--blue` #007AFF。
  static const blue = Color(0xFF007AFF);

  /// `--green` #2FBF5C。
  static const green = Color(0xFF2FBF5C);

  /// `--red` #FF3B30。
  static const red = Color(0xFFFF3B30);

  /// 琥珀强调色：置顶公告、置顶入口这类「提醒」语义，浅底深字 / 深底浅字。
  static Color amberInk(BuildContext context) =>
      isDark(context) ? const Color(0xFFF0C878) : const Color(0xFF854F0B);

  /// 琥珀底色，跟 [amberInk] 配对使用。
  static Color amberFill(BuildContext context) =>
      isDark(context) ? const Color(0xFF3A2E14) : const Color(0xFFE3C98F);

  /// `--dockink` 底栏选中文字 #3A5680。
  static Color dockInk(BuildContext context) =>
      isDark(context) ? const Color(0xFF9DB4D8) : const Color(0xFF3A5680);

  /// 底栏选中胶囊 `--capsule` rgba(56,84,128,.13)。
  static Color capsule(BuildContext context) => isDark(context)
      ? Colors.white.withValues(alpha: 0.12)
      : const Color(0x2E385480);

  /// 二级导航选中背景 rgba(56,84,128,.15)。
  static Color subCap(BuildContext context) => isDark(context)
      ? Colors.white.withValues(alpha: 0.14)
      : const Color(0x38385480);

  /// 二级导航选中文字 #2F4E7A。
  static Color subInk(BuildContext context) =>
      isDark(context) ? const Color(0xFFA9C0E4) : const Color(0xFF2F4E7A);

  /// 底栏未选中 #8E8E93。
  static const dockIdle = Color(0xFF8E8E93);

  /// 箭头 #C4C4C9。
  static Color chev(BuildContext context) =>
      isDark(context) ? const Color(0xFF55555C) : const Color(0xFF7D90A8);

  /// 搜索条底 #EFEFF3。
  static Color searchFill(BuildContext context) => isDark(context)
      ? Colors.white.withValues(alpha: 0.08)
      : LuSurfacePalette.lightSunken;

  /// 搜索占位字 #8A8A8E。
  static Color searchHint(BuildContext context) =>
      isDark(context) ? const Color(0xFF77777E) : const Color(0xFF52657E);

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;
}

/// 预览稿字号 / 字重（px 直接用 HTML 里的数值）。
class LuText {
  LuText._();

  /// `.page-title` 34px w800 ls-1.1。
  static TextStyle pageTitle(BuildContext context) => TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w800,
    letterSpacing: -1.1,
    height: 1.1,
    color: LuColors.ink(context),
  );

  /// `.sect h3` 17px w700 ls-0.4。
  static TextStyle section(BuildContext context) => TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    color: LuColors.ink(context),
  );

  /// `.sect .cnt` 12.5 灰。
  static TextStyle count(BuildContext context) => TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    color: LuColors.ink3(context),
  );

  /// `.row .rt` 15px w500。
  static TextStyle rowTitle(BuildContext context) => TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w500,
    letterSpacing: -0.15,
    color: LuColors.ink(context),
  );

  /// `.row .rs` 13 灰。
  static TextStyle rowSub(BuildContext context) =>
      TextStyle(fontSize: 13, color: LuColors.ink3(context));

  /// `.glabel` 11.5 w600 灰。
  static TextStyle groupLabel(BuildContext context) => TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.3,
    color: LuColors.ink3(context),
  );

  /// `.statcard b` 21 w800 ls-0.6。
  static const statNum = TextStyle(
    fontSize: 21,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.6,
  );

  /// `.statcard span` 11.5 灰。
  static TextStyle statLabel(BuildContext context) => TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w500,
    color: LuColors.ink3(context),
  );

  /// `.libcard .nm` 16 w700 ls-0.4。
  static TextStyle libName(BuildContext context) => TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    height: 1.2,
    color: const Color(0xFF17171B),
  );

  /// `.libcard .stats` 12.5。
  static const libStat = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    color: Color(0xFF5E5E64),
  );

  /// `.libcard .foot` 12 灰。
  static const libFoot = TextStyle(fontSize: 12, color: Color(0xFF8A8A8E));
}

/// 设置/列表分组卡：双材质（玻璃开半透明、关优化实色），
/// 边距与圆角走 LuSpace.page / LuRadius.group，与设置页完全一致。
class LuGroup extends StatelessWidget {
  const LuGroup({super.key, required this.children, this.margin});

  final List<Widget> children;

  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) => Container(
        margin:
            margin ??
            const EdgeInsets.fromLTRB(
              LuSpace.page,
              0,
              LuSpace.page,
              LuSpace.sectionGap,
            ),
        decoration: luGroupDecoration(
          context,
          card: LuColors.card(context),
          hair: LuColors.hair(context),
          glassEnabled: state.enabled,
          frostEnabled: state.frostEnabled,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }
}

/// `.glabel` 分组上方的小标签。
class LuGroupLabel extends StatelessWidget {
  const LuGroupLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        LuSpace.page + 4,
        LuSpace.sectionGap,
        LuSpace.page + 4,
        LuSpace.labelGap,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(text, style: LuText.groupLabel(context)),
      ),
    );
  }
}

/// `.row` 右侧内容的形态。
enum LuRowTrailing { chevron, value, widget, none }

/// 设置行：最小高 LuSpace.rowMinHeight，左侧统一图标盒，标题 + 可选副文字。
class LuRow extends StatelessWidget {
  const LuRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing = LuRowTrailing.chevron,
    this.trailingWidget,
    this.onTap,
    this.showDivider = true,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final String? value;
  final LuRowTrailing trailing;
  final Widget? trailingWidget;
  final VoidCallback? onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: LuSpace.rowH),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: LuSpace.rowMinHeight),
        child: Row(
          children: [
            Container(
              width: LuSpace.iconBox,
              height: LuSpace.iconBox,
              decoration: BoxDecoration(
                color: iconColor,
                borderRadius: BorderRadius.circular(LuSpace.iconRadius),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 16, color: Colors.white),
            ),
            const SizedBox(width: LuSpace.iconGap),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LuText.rowTitle(context),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LuText.rowSub(context),
                    ),
                  ],
                ],
              ),
            ),
            if (value != null && value!.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(value!, style: LuText.rowSub(context)),
            ],
            if (trailing == LuRowTrailing.chevron) ...[
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 17,
                color: LuColors.chev(context),
              ),
            ],
            if (trailing == LuRowTrailing.widget && trailingWidget != null)
              trailingWidget!,
          ],
        ),
      ),
    );

    final body = onTap == null ? row : InkWell(onTap: onTap, child: row);

    if (!showDivider) return body;
    // 分隔线与标题文字左边缘对齐，右侧与行内边距对称收尾。
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 0.8,
          margin: const EdgeInsets.only(
            left: LuSpace.dividerInset,
            right: LuSpace.rowH,
          ),
          color: LuColors.hair(context),
        ),
        body,
      ],
    );
  }
}

/// `.switch`：iOS 开关。
class LuSwitch extends StatelessWidget {
  const LuSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 47,
      height: 29,
      child: FittedBox(
        child: CupertinoSwitch(
          value: value,
          activeTrackColor: const Color(0xFF34C759),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// `.searchbar`：高 38 圆角 11 灰底搜索条。
class LuSearchField extends StatelessWidget {
  const LuSearchField({
    super.key,
    this.hint = '搜索',
    this.onTap,
    this.controller,
    this.onChanged,
  });

  final String hint;
  final VoidCallback? onTap;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final body = Container(
      margin: const EdgeInsets.fromLTRB(
        LuSpace.page,
        14,
        LuSpace.page,
        LuSpace.sectionGap,
      ),
      height: 40,
      child: LuAdaptiveSurface(
        radius: LuRadius.field + 8,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              size: 17,
              color: LuColors.searchHint(context),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                style: TextStyle(fontSize: 15, color: LuColors.ink(context)),
                decoration: InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  fillColor: Colors.transparent,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: hint,
                  hintStyle: TextStyle(
                    fontSize: 15,
                    color: LuColors.searchHint(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return body;
    return Semantics(
      button: true,
      label: hint,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(onTap: onTap, child: body),
      ),
    );
  }
}

/// `.page-head` + `.page-title`：34px 大标题行，右侧可选操作按钮。
class LuPageHead extends StatelessWidget {
  const LuPageHead({
    super.key,
    required this.title,
    this.actions = const [],
    this.topPadding = 14,
  });

  final String title;
  final List<Widget> actions;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    // 页内大标题也是窗口的「标题栏」：无边框窗口下这块能拖着走，
    // 否则「我的」这类页面整页只有顶上 8px 能抓。
    return WindowDragRegion(
      child: Padding(
        padding: EdgeInsets.fromLTRB(LuSpace.page, topPadding, LuSpace.page, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(title, style: LuText.pageTitle(context))),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: actions),
              ),
          ],
        ),
      ),
    );
  }
}

/// `.iconbtn`：右上角操作按钮。双材质——玻璃开走液态玻璃图标按钮，
/// 关走优化实色圆；两种都是 36 的点击区（旧版 27/30 太小），
/// 带语义标签（tooltip 同时作无障碍名）。
class LuIconBtn extends StatelessWidget {
  const LuIconBtn({
    super.key,
    required this.icon,
    required this.onTap,
    this.circled = false,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;

  /// 旧预览稿的描边圆样式标记，现统一为双材质圆钮，保留参数兼容调用方。
  final bool circled;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final Widget btn = LuAdaptiveIconButton(
      icon: icon,
      onTap: onTap,
      size: 36,
      iconSize: 19,
      semanticLabel: tooltip,
    );
    if (tooltip == null) return btn;
    return Tooltip(message: tooltip!, child: btn);
  }
}

/// `.sect` 区块标题：17px 粗体 + 数量 + 右侧箭头。
class LuSectionHead extends StatelessWidget {
  const LuSectionHead(
    this.title, {
    super.key,
    this.count,
    this.onMore,
    this.topPadding = 22,
  });

  final String title;
  final String? count;
  final VoidCallback? onMore;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(LuSpace.page, topPadding, LuSpace.page, 10),
      child: Row(
        children: [
          Text(title, style: LuText.section(context)),
          if (count != null && count!.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(count!, style: LuText.count(context)),
          ],
          if (onMore != null) ...[
            const Spacer(),
            LuPressScale(
              onTap: onMore,
              scale: 0.88,
              semanticLabel: '查看全部$title',
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 19,
                  color: Color(0xFFB0B0B6),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 资源库卡片底色：统一低饱和蓝灰，只带一丝类型色倾向。
/// 类型识别靠小图标颜色，不靠整卡染色；无白卡、无高饱和整卡。
class LuLibTone {
  LuLibTone._();

  static const amber = <Color>[
    Color(0xFFD3D8DC),
    Color(0xFFC6D0DA),
    Color(0xFFB4C3D2),
  ];
  static const gold = <Color>[
    Color(0xFFD2D7DA),
    Color(0xFFC4CED8),
    Color(0xFFB1C1D1),
  ];
  static const sky = <Color>[
    Color(0xFFCBD9EA),
    Color(0xFFBCCBDD),
    Color(0xFFABC0D6),
  ];
  static const green = <Color>[
    Color(0xFFC8D6D8),
    Color(0xFFB9CBD2),
    Color(0xFFA9BFC9),
  ];
}

/// `.libcard`：高 120 圆角 18 的资源库卡。
class LuLibCard extends StatelessWidget {
  const LuLibCard({
    super.key,
    required this.name,
    required this.tone,
    required this.icon,
    required this.iconColor,
    this.online = false,
    this.stats = const <(String, IconData)>[],
    this.foot,
    this.onTap,
    this.onLongPress,
  });

  final String name;
  final List<Color> tone;
  final IconData icon;
  final Color iconColor;
  final bool online;
  final List<(String, IconData)> stats;
  final List<String>? foot;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    final List<Color> colors = dark
        ? tone
              .map((c) => Color.lerp(c, const Color(0xFF232227), 0.82)!)
              .toList()
        : tone;

    return LuPressScale(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: 0.965,
      semanticLabel: name,
      semanticHint: onLongPress == null ? null : '长按打开更多操作',
      child: Container(
        height: 120,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
          borderRadius: BorderRadius.circular(LuRadius.card),
          border: Border.all(color: LuColors.hair(context)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      height: 1.2,
                      color: dark
                          ? const Color(0xFFEDEDEF)
                          : const Color(0xFF17171B),
                    ),
                  ),
                ),
                if (online) ...[
                  const SizedBox(width: 3),
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(top: 6),
                    decoration: const BoxDecoration(
                      color: LuColors.green,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Icon(icon, size: 34, color: iconColor),
              ],
            ),
            if (stats.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var i = 0; i < stats.length; i++) ...[
                    if (i > 0) const SizedBox(width: 11),
                    Icon(stats[i].$2, size: 13, color: const Color(0xFF5E5E64)),
                    const SizedBox(width: 4),
                    Text(
                      stats[i].$1,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: dark
                            ? const Color(0xFFB9B9C0)
                            : const Color(0xFF5E5E64),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const Spacer(),
            if (foot != null && foot!.length == 2)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      foot![0],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: dark
                            ? const Color(0xFF8A8A92)
                            : const Color(0xFF8A8A8E),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    foot![1],
                    style: TextStyle(
                      fontSize: 12,
                      color: dark
                          ? const Color(0xFF8A8A92)
                          : const Color(0xFF8A8A8E),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 弹出菜单（预览稿 `.popmenu`）：双材质上下文面板实现。
///
/// 以前是系统 [showMenu]：材质不跟液态玻璃总开关、出现是瞬间蹦的。
/// 现在走 [showLuContextPanel]——玻璃开是液态玻璃面板，关是优化实色，
/// 从锚点形变展开、条目错峰、关闭反向收缩；API 与旧版一致，
/// 调用方不用改。锚点由 [position] 的左上角决定。
Future<T?> showLuMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<LuMenuItem> items,
  double minWidth = 200,
}) async {
  final visible = items.where((item) => !item.isDivider).toList();
  if (visible.isEmpty) return null;
  final index = await showLuContextPanel(
    context: context,
    anchor: Rect.fromLTWH(position.left, position.top, 120, 36),
    actions: [
      for (final item in visible)
        LuContextAction(
          label: item.label,
          icon: item.checked
              ? Icons.check_rounded
              : (item.icon ?? Icons.circle_outlined),
          subtitle: item.checked ? '当前' : null,
          destructive: item.destructive,
        ),
    ],
  );
  if (index == null || index >= visible.length) return null;
  final item = visible[index];
  item.onTap?.call();
  return item.value is T ? item.value as T : null;
}

/// [showLuMenu] 的条目。
class LuMenuItem {
  const LuMenuItem(
    this.label, {
    this.icon,
    this.onTap,
    this.value,
    this.checked = false,
    this.isDivider = false,
    this.destructive = false,
  });

  const LuMenuItem.divider()
    : label = '',
      icon = null,
      onTap = null,
      value = null,
      checked = false,
      isDivider = true,
      destructive = false;

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Object? value;
  final bool checked;
  final bool isDivider;
  final bool destructive;
}
