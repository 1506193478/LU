import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';

/// 底部卡片式表单的共用零件。
///
/// 服务器表单、备用线路、线路编辑共用顶栏 / 分组卡 / 输入行 / 开关行，
/// 几何全部取 LuSpace 令牌：顶栏左右等宽标题居中、行高统一、
/// 左右内边距对称，不再各写一套。

/// 顶栏：左返回 / 居中标题 / 右侧「保存」。
///
/// 备用线路页的顶栏是「标题居中 + 右侧两颗图标」，布局不一样，所以它自己
/// 画（见 `emby_backup_lines.dart` 的 `_BarIcon`），没有往这里塞参数。
class SheetTopBar extends StatelessWidget {
  const SheetTopBar({
    super.key,
    required this.title,
    this.onClose,
    this.onSave,
    this.busy = false,
    this.saveLabel = '保存',
    this.trailingIcon,
    this.onTrailing,
    this.closeIcon,
  });

  final String title;
  final VoidCallback? onClose;
  final VoidCallback? onSave;
  final bool busy;
  final String saveLabel;
  final IconData? trailingIcon;
  final VoidCallback? onTrailing;
  final IconData? closeIcon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: LuSpace.sheetBarHeight,
      child: Row(
        children: [
          SizedBox(
            width: LuSpace.sheetBarSide,
            child: onClose == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: LuAdaptiveIconButton(
                        icon: closeIcon ?? Icons.arrow_back_ios_new_rounded,
                        iconSize: 16,
                        size: 34,
                        semanticLabel: '返回',
                        onTap: onClose,
                      ),
                    ),
                  ),
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: LuColors.ink(context),
              ),
            ),
          ),
          // 「保存」必须横着排。之前给 62 宽 + TextButton 自带的 16 内边距，
          // 系统字体放大到 1.3 倍以上时两个字的宽度就超了，直接竖着断成
          // 「保 / 存」。这里固定 76 宽、单行不换行、右对齐。
          SizedBox(
            width: LuSpace.sheetBarSide,
            child: trailingIcon != null
                ? Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: LuAdaptiveIconButton(
                        icon: trailingIcon!,
                        iconSize: 19,
                        size: 38,
                        semanticLabel: '从剪贴板识别',
                        onTap: onTrailing,
                      ),
                    ),
                  )
                : busy
                ? const Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: LuPressScale(
                        onTap: onSave,
                        scale: 0.94,
                        semanticLabel: saveLabel,
                        child: Container(
                          height: 34,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: onSave == null
                                ? LuColors.searchFill(context)
                                : LuColors.blue,
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: onSave == null
                                ? null
                                : [
                                    BoxShadow(
                                      color: LuColors.blue.withValues(
                                        alpha: 0.28,
                                      ),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            saveLabel,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: onSave == null
                                  ? LuColors.ink3(context)
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 分组上方的小灰字（`服务器地址` / `登录信息`）。
class SheetGroupLabel extends StatelessWidget {
  const SheetGroupLabel({super.key, required this.dark, required this.text});

  final bool dark;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        4,
        LuSpace.sectionGap,
        4,
        LuSpace.labelGap,
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 13,
            decoration: BoxDecoration(
              color: LuColors.blue,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: dark
                  ? Colors.white.withValues(alpha: 0.55)
                  : LuColors.ink2(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// 分组卡：LuRadius.group 圆角 + 发丝描边，行间细线左右对称收尾。
class SheetGroup extends StatelessWidget {
  const SheetGroup({super.key, required this.dark, required this.children});

  final bool dark;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, glass) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xFF242833), Color(0xFF1C1F26)]
                : [
                    LuSurfacePalette.lightGlassTop.withValues(
                      alpha: glass.enabled ? 0.82 : 0.94,
                    ),
                    LuSurfacePalette.lightCard.withValues(
                      alpha: glass.enabled ? 0.78 : 1,
                    ),
                  ],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: dark
                ? Colors.white.withValues(alpha: 0.09)
                : Colors.white.withValues(alpha: glass.enabled ? 0.36 : 0.22),
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(
                0xFF243A56,
              ).withValues(alpha: dark ? 0.26 : 0.10),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 0.7,
                  indent: LuSpace.rowH,
                  endIndent: LuSpace.rowH,
                  color: LuColors.hair(context),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 标签 + 右对齐输入框（34 高浅灰胶囊）。
class SheetFieldRow extends StatelessWidget {
  const SheetFieldRow({
    super.key,
    required this.dark,
    required this.label,
    required this.hint,
    required this.controller,
    this.obscure = false,
    this.keyboard,
    this.inputFormatters,
    this.suffix,
    this.onChanged,
  });

  final bool dark;
  final String label;
  final String hint;
  final TextEditingController controller;
  final bool obscure;
  final TextInputType? keyboard;
  final List<TextInputFormatter>? inputFormatters;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 62,
      child: Row(
        children: [
          const SizedBox(width: 18),
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: LuColors.ink(context),
              ),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    obscureText: obscure,
                    keyboardType: keyboard,
                    inputFormatters: inputFormatters,
                    onChanged: onChanged,
                    textAlign: TextAlign.right,
                    textAlignVertical: TextAlignVertical.center,
                    style: TextStyle(
                      fontSize: 15.5,
                      color: LuColors.ink(context),
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      hintText: hint,
                      hintStyle: TextStyle(
                        fontSize: 15.5,
                        color: dark
                            ? Colors.white38
                            : LuColors.ink3(context).withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                ),
                if (suffix != null) suffix!,
              ],
            ),
          ),
          const SizedBox(width: 18),
        ],
      ),
    );
  }
}

/// 左侧标签 + 右侧 iOS 开关。
class SheetSwitchRow extends StatelessWidget {
  const SheetSwitchRow({
    super.key,
    required this.dark,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final bool dark;
  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: LuSpace.rowMinHeight,
      child: Row(
        children: [
          const SizedBox(width: LuSpace.rowH),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: LuColors.ink(context),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 12,
                      color: LuColors.ink3(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          LuAdaptiveSwitch(value: value, onChanged: onChanged),
          const SizedBox(width: LuSpace.rowH),
        ],
      ),
    );
  }
}

/// 可点的箭头行（备用线路 / 高级设置）。
class SheetArrowRow extends StatelessWidget {
  const SheetArrowRow({
    super.key,
    required this.dark,
    required this.label,
    this.value,
    this.subtitle,
    this.expanded,
    this.onTap,
  });

  final bool dark;
  final String label;
  final String? value;
  final String? subtitle;
  final bool? expanded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = SizedBox(
      height: LuSpace.rowMinHeight,
      child: Row(
        children: [
          const SizedBox(width: LuSpace.rowH),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: LuColors.ink(context),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: LuColors.ink3(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (value != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                value!,
                style: TextStyle(
                  fontSize: 15,
                  color: dark
                      ? Colors.white.withValues(alpha: 0.4)
                      : LuColors.ink3(context),
                ),
              ),
            ),
          if (expanded != null)
            Icon(
              expanded!
                  ? Icons.expand_more_rounded
                  : Icons.chevron_right_rounded,
              size: 20,
              color: const Color(0xFF007AFF),
            )
          else
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: LuColors.chev(context),
            ),
          const SizedBox(width: LuSpace.rowH),
        ],
      ),
    );
    if (onTap == null) return row;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: row,
    );
  }
}

/// 高级设置展开后嵌在卡里的那一行（标题 + 说明 + 开关）。
class SheetNestedSwitchRow extends StatelessWidget {
  const SheetNestedSwitchRow({
    super.key,
    required this.dark,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final bool dark;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(LuSpace.rowH, 8, LuSpace.rowH, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 15, color: LuColors.ink(context)),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: dark
                        ? Colors.white.withValues(alpha: 0.4)
                        : LuColors.ink3(context),
                  ),
                ),
              ],
            ),
          ),
          LuAdaptiveSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// 卡片下方的一行说明文字。
class SheetHint extends StatelessWidget {
  const SheetHint({super.key, required this.dark, required this.text});

  final bool dark;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: dark
              ? Colors.white.withValues(alpha: 0.35)
              : LuColors.ink3(context),
        ),
      ),
    );
  }
}
