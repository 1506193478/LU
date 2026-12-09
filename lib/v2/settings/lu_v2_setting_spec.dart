import 'package:flutter/material.dart';
import 'package:XL/services/storage/settings_keys.dart';

/// 声明式设置项。
///
/// CapyPlayer 的设置页几乎全部是「分组 + 行」的同一套骨架，只是每行的控件
/// 类型不同。手写 15 个页面必然出现行高、字重、发丝线各自漂移，所以这里
/// 把「一行长什么样」抽成数据，页面只负责给一份 [LuSettingSection] 列表。
///
/// 每个条目直接绑定项目已有的 [SettingKey]，读写都走 `GStorage`，所以 v2
/// 设置页和老设置页改的是同一份存储 —— 不会出现「v2 开了老页面没反应」。
sealed class LuSettingItem {
  const LuSettingItem({
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
  });

  final String title;

  /// 第二行灰字。开关类用来解释「开了会发生什么」，比标题下面挂一行
  /// 10 号字更耐读。
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
}

/// 布尔开关。
class LuSettingSwitch extends LuSettingItem {
  const LuSettingSwitch({
    required super.title,
    super.subtitle,
    super.icon,
    super.iconColor,
    required this.key,
    this.invert = false,
  });

  final SettingKey<bool> key;

  /// 存储值和 UI 语义相反时用（例如 `xxxDisabled`）。
  final bool invert;
}

/// 单选：点开后弹底部选择面板。
///
/// 故意不做成泛型：渲染器是在 `LuSettingItem` 上做模式匹配的，泛型会把
/// 类型变量丢成 `dynamic`，读写反而要到处强转。这里统一按 `dynamic` 走，
/// 底层 Hive 盒本来就是 dynamic，存进去的值类型不会被改掉。
class LuSettingChoice extends LuSettingItem {
  const LuSettingChoice({
    required super.title,
    super.subtitle,
    super.icon,
    super.iconColor,
    required this.key,
    required this.options,
    this.compact = false,
  });

  final SettingKey<dynamic> key;
  final List<LuChoice> options;

  /// true 时用分段控件直接铺在行里（选项 ≤3 且文案短），否则点开面板。
  final bool compact;
}

class LuChoice {
  const LuChoice(this.value, this.label, {this.detail});
  final dynamic value;
  final String label;
  final String? detail;
}

/// 连续数值。步进用 [divisions] 控制，null 表示连续。
class LuSettingSlider extends LuSettingItem {
  const LuSettingSlider({
    required super.title,
    super.subtitle,
    super.icon,
    super.iconColor,
    required this.key,
    required this.min,
    required this.max,
    this.divisions,
    this.format,
  });

  /// 用 `num` 而不是 `double`：项目里 skipTime 之类的键是 int，
  /// 强行要求 double 会在调用点爆炸。写入时按 defaultValue 的运行时类型
  /// 决定存 int 还是 double。
  final SettingKey<num> key;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double value)? format;
}

/// 点击执行动作（清理缓存、重置、导出…）。不占存储。
class LuSettingAction extends LuSettingItem {
  const LuSettingAction({
    required super.title,
    super.subtitle,
    super.icon,
    super.iconColor,
    required this.onTap,
    this.value,
    this.destructive = false,
    this.showChevron = true,
  });

  final Future<void> Function(BuildContext context) onTap;
  final String? value;
  final bool destructive;
  final bool showChevron;
}

/// 跳到别的路由。
class LuSettingNav extends LuSettingItem {
  const LuSettingNav({
    required super.title,
    super.subtitle,
    super.icon,
    super.iconColor,
    required this.route,
    this.value,
  });

  final String route;
  final String? value;
}

/// 纯说明文字，不可点。
class LuSettingNote extends LuSettingItem {
  const LuSettingNote({
    required this.text,
    super.title = '',
    super.icon,
    super.iconColor,
  });

  final String text;
}

/// 逃生口：上面几种都不合适时自己画一行。
class LuSettingCustom extends LuSettingItem {
  const LuSettingCustom({
    required super.title,
    super.subtitle,
    super.icon,
    super.iconColor,
    required this.builder,
  });

  final Widget Function(BuildContext context) builder;
}

/// 一张玻璃卡里的若干行 + 卡外的小标题/脚注。
class LuSettingSection {
  const LuSettingSection({
    this.header,
    this.footer,
    required this.items,
  });

  final String? header;
  final String? footer;
  final List<LuSettingItem> items;
}
