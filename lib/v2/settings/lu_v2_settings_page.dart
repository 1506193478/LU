import 'package:flutter/material.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/v2/settings/lu_v2_setting_spec.dart';

/// 把 [LuSettingSection] 列表渲染成一页玻璃设置。
///
/// 所有子设置页共用这一个渲染器，所以行高、发丝线、按下反馈天然一致。
/// 需要新控件就加 [LuSettingItem] 的子类，不要在页面里破例手画。
class LuV2SettingLayout extends StatelessWidget {
  const LuV2SettingLayout({
    super.key,
    required this.title,
    required this.sections,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<LuSettingSection> sections;

  @override
  Widget build(BuildContext context) {
    final double top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                LuGlassTokens.pageH,
                top + LuGlassTokens.s4,
                LuGlassTokens.pageH,
                LuGlassTokens.s16,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  LuGlassKit.iconButton(
                    context: context,
                    icon: Icons.chevron_left_rounded,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: LuGlassTokens.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: LuGlassTokens.fLarge,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            height: 1.1,
                            color: LuGlassTokens.ink(context),
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: LuGlassTokens.s4),
                          Text(
                            subtitle!,
                            style: TextStyle(
                              fontSize: LuGlassTokens.fFoot,
                              height: 1.35,
                              color: LuGlassTokens.ink3(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
          for (final LuSettingSection section in sections)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  LuGlassTokens.pageH,
                  0,
                  LuGlassTokens.pageH,
                  LuGlassTokens.s16,
                ),
                child: _SectionView(section: section),
              ),
            ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: LuGlassTokens.pageBottom +
                  MediaQuery.paddingOf(context).bottom,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionView extends StatelessWidget {
  const _SectionView({required this.section});

  final LuSettingSection section;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LuGlassKit.group(
          context: context,
          header: section.header,
          children: [
            for (final LuSettingItem item in section.items) _ItemView(item: item),
          ],
        ),
        if (section.footer != null)
          Padding(
            padding: const EdgeInsets.only(
              left: LuGlassTokens.s6,
              right: LuGlassTokens.s6,
              top: LuGlassTokens.s8,
            ),
            child: Text(
              section.footer!,
              style: TextStyle(
                fontSize: LuGlassTokens.fCaption,
                height: 1.4,
                color: LuGlassTokens.ink3(context),
              ),
            ),
          ),
      ],
    );
  }
}

class _ItemView extends StatelessWidget {
  const _ItemView({required this.item});

  final LuSettingItem item;

  @override
  Widget build(BuildContext context) {
    return switch (item) {
      final LuSettingSwitch s => _SwitchRow(
          item: s,
          key_: s.key,
          invert: s.invert,
        ),
      final LuSettingChoice c => _ChoiceRow(item: c),
      final LuSettingSlider s => _SliderRow(item: s),
      final LuSettingAction a => _ActionRow(item: a),
      final LuSettingNav n => _NavRow(item: n),
      LuSettingNote(:final text) => Padding(
          padding: const EdgeInsets.fromLTRB(
            LuGlassTokens.s14,
            LuGlassTokens.s12,
            LuGlassTokens.s14,
            LuGlassTokens.s12,
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: LuGlassTokens.fFoot,
              height: 1.45,
              color: LuGlassTokens.ink2(context),
            ),
          ),
        ),
      LuSettingCustom(:final builder) => builder(context),
    };
  }
}

// ── 行实现 ───────────────────────────────────────────────────────────────

class _TitleBlock extends StatelessWidget {
  const _TitleBlock({required this.item});

  final LuSettingItem item;

  @override
  Widget build(BuildContext context) {
    final bool hasSub = item.subtitle != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: LuGlassTokens.fRow,
            height: 1.2,
            color: LuGlassTokens.ink(context),
          ),
        ),
        if (hasSub) ...[
          const SizedBox(height: 2),
          Text(
            item.subtitle!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: LuGlassTokens.fCaption,
              height: 1.3,
              color: LuGlassTokens.ink3(context),
            ),
          ),
        ],
      ],
    );
  }
}

class _RowShell extends StatelessWidget {
  const _RowShell({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: LuGlassTokens.rowHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: LuGlassTokens.s14,
            vertical: LuGlassTokens.s10,
          ),
          child: child,
        ),
      ),
    );
  }
}

class _SwitchRow extends StatefulWidget {
  const _SwitchRow({
    required this.item,
    required this.key_,
    required this.invert,
  });

  final LuSettingItem item;
  final SettingKey<bool> key_;
  final bool invert;

  @override
  State<_SwitchRow> createState() => _SwitchRowState();
}

class _SwitchRowState extends State<_SwitchRow> {
  late bool _on = _read();

  bool _read() {
    final bool raw = GStorage.getSetting<bool>(widget.key_);
    return widget.invert ? !raw : raw;
  }

  @override
  Widget build(BuildContext context) {
    return _RowShell(
      onTap: () {
        final bool next = !_on;
        setState(() => _on = next);
        GStorage.putSetting<bool>(widget.key_, widget.invert ? !next : next);
      },
      child: Row(
        children: [
          if (widget.item.icon != null) ...[
            Icon(
              widget.item.icon,
              size: 19,
              color: widget.item.iconColor ?? LuGlassTokens.blue,
            ),
            const SizedBox(width: LuGlassTokens.s10),
          ],
          Expanded(child: _TitleBlock(item: widget.item)),
          const SizedBox(width: LuGlassTokens.s12),
          _GlassSwitch(value: _on),
        ],
      ),
    );
  }
}

/// 开关本体。
///
/// 用 Material 的 Switch 会带来一套和玻璃完全不搭的阴影，这里自己画：
/// 轨道是一层半透明底，滑块是白色圆片 + 一点投影，开时轨道铺主题蓝。
class _GlassSwitch extends StatelessWidget {
  const _GlassSwitch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    final bool dark = LuGlassTokens.isDark(context);
    return AnimatedContainer(
      duration: LuGlassTokens.dNormal,
      curve: LuGlassTokens.cSpring,
      width: 50,
      height: 30,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: value
            ? LuGlassTokens.blue
            : (dark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.black.withValues(alpha: 0.10)),
        border: Border.all(
          width: 0.5,
          color: dark
              ? Colors.white.withValues(alpha: 0.16)
              : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: AnimatedAlign(
        duration: LuGlassTokens.dNormal,
        curve: LuGlassTokens.cSpring,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.all(2.5),
          child: Container(
            width: 25,
            height: 25,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({required this.item});

  final LuSettingChoice item;

  String _labelOf(Object? value) {
    for (final LuChoice c in item.options) {
      if (c.value == value) return c.label;
    }
    return item.options.isEmpty ? '' : item.options.first.label;
  }

  @override
  Widget build(BuildContext context) {
    final Object? current = GStorage.getSetting<Object?>(item.key);
    return _RowShell(
      onTap: item.compact ? null : () => _openSheet(context, current),
      child: Row(
        children: [
          if (item.icon != null) ...[
            Icon(
              item.icon,
              size: 19,
              color: item.iconColor ?? LuGlassTokens.blue,
            ),
            const SizedBox(width: LuGlassTokens.s10),
          ],
          Expanded(child: _TitleBlock(item: item)),
          const SizedBox(width: LuGlassTokens.s12),
          if (item.compact)
            _InlineSegmented(
              options: item.options,
              value: current,
              onChanged: (v) => GStorage.putSetting<Object?>(item.key, v),
            )
          else ...[
            Text(
              _labelOf(current),
              style: TextStyle(
                fontSize: LuGlassTokens.fFoot,
                color: LuGlassTokens.ink3(context),
              ),
            ),
            const SizedBox(width: LuGlassTokens.s4),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: LuGlassTokens.ink3(context),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openSheet(BuildContext context, Object? current) async {
    final Object? picked = await showModalBottomSheet<Object?>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext ctx) {
        return LuGlassKit.sheet(
          context: ctx,
          title: item.title,
          subtitle: item.subtitle,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final LuChoice c in item.options)
                  _SheetOption(
                    choice: c,
                    selected: c.value == current,
                    onTap: () => Navigator.of(ctx).pop(c.value),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) {
      await GStorage.putSetting<Object?>(item.key, picked);
    }
  }
}

class _SheetOption extends StatelessWidget {
  const _SheetOption({
    required this.choice,
    required this.selected,
    required this.onTap,
  });

  final LuChoice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: LuGlassTokens.rowHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: LuGlassTokens.s4,
          vertical: LuGlassTokens.s10,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    choice.label,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fRow,
                      color: LuGlassTokens.ink(context),
                    ),
                  ),
                  if (choice.detail != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      choice.detail!,
                      style: TextStyle(
                        fontSize: LuGlassTokens.fCaption,
                        height: 1.3,
                        color: LuGlassTokens.ink3(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (selected)
              const Icon(
                Icons.check_rounded,
                size: 20,
                color: LuGlassTokens.blue,
              ),
          ],
        ),
      ),
    );
  }
}

class _InlineSegmented extends StatelessWidget {
  const _InlineSegmented({
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<LuChoice> options;
  final Object? value;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) {
    final bool dark = LuGlassTokens.isDark(context);
    final int index = options.indexWhere((LuChoice c) => c.value == value);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(LuGlassTokens.rChip),
        color: dark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.black.withValues(alpha: 0.06),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < options.length; i++)
            GestureDetector(
              onTap: () => onChanged(options[i].value),
              child: AnimatedContainer(
                duration: LuGlassTokens.dPress,
                padding: const EdgeInsets.symmetric(
                  horizontal: LuGlassTokens.s10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(LuGlassTokens.rChip - 2),
                  color: i == index
                      ? (dark ? const Color(0xFF3A3A44) : Colors.white)
                      : Colors.transparent,
                ),
                child: Text(
                  options[i].label,
                  style: TextStyle(
                    fontSize: LuGlassTokens.fCaption,
                    fontWeight:
                        i == index ? FontWeight.w600 : FontWeight.w400,
                    color: i == index
                        ? LuGlassTokens.ink(context)
                        : LuGlassTokens.ink3(context),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatefulWidget {
  const _SliderRow({required this.item});

  final LuSettingSlider item;

  @override
  State<_SliderRow> createState() => _SliderRowState();
}

class _SliderRowState extends State<_SliderRow> {
  late double _value =
      GStorage.getSetting<num>(widget.item.key).toDouble();

  String get _text {
    final String Function(double)? f = widget.item.format;
    if (f != null) return f(_value);
    return _value.toStringAsFixed(
      widget.item.divisions != null ? 0 : 1,
    );
  }

  /// 键的默认值是 int 就存 int，否则存 double。
  /// Hive 盒是 dynamic 的，存错类型不会报错，但下次 `storedValue is T`
  /// 判断会失配、静默退回默认值 —— 表现就是「设了没用」。
  void _commit(double v) {
    if (widget.item.key.defaultValue is int) {
      GStorage.putSetting<num>(widget.item.key, v.round());
    } else {
      GStorage.putSetting<num>(widget.item.key, v);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        LuGlassTokens.s14,
        LuGlassTokens.s12,
        LuGlassTokens.s14,
        LuGlassTokens.s6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (widget.item.icon != null) ...[
                Icon(
                  widget.item.icon,
                  size: 19,
                  color: widget.item.iconColor ?? LuGlassTokens.blue,
                ),
                const SizedBox(width: LuGlassTokens.s10),
              ],
              Expanded(child: _TitleBlock(item: widget.item)),
              const SizedBox(width: LuGlassTokens.s12),
              Text(
                _text,
                style: TextStyle(
                  fontSize: LuGlassTokens.fFoot,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: LuGlassTokens.ink3(context),
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: LuGlassTokens.blue,
              inactiveTrackColor: LuGlassTokens.isDark(context)
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.black.withValues(alpha: 0.08),
              thumbColor: Colors.white,
              overlayColor: LuGlassTokens.blue.withValues(alpha: 0.14),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
            ),
            child: Slider(
              value: _value.clamp(widget.item.min, widget.item.max),
              min: widget.item.min,
              max: widget.item.max,
              divisions: widget.item.divisions,
              onChanged: (double v) => setState(() => _value = v),
              onChangeEnd: (double v) => _commit(v),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.item});

  final LuSettingAction item;

  @override
  Widget build(BuildContext context) {
    return _RowShell(
      onTap: () => item.onTap(context),
      child: Row(
        children: [
          if (item.icon != null) ...[
            Icon(
              item.icon,
              size: 19,
              color: item.destructive
                  ? LuGlassTokens.red
                  : (item.iconColor ?? LuGlassTokens.blue),
            ),
            const SizedBox(width: LuGlassTokens.s10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    fontSize: LuGlassTokens.fRow,
                    color: item.destructive
                        ? LuGlassTokens.red
                        : LuGlassTokens.ink(context),
                  ),
                ),
                if (item.subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    item.subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fCaption,
                      height: 1.3,
                      color: LuGlassTokens.ink3(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (item.value != null)
            Text(
              item.value!,
              style: TextStyle(
                fontSize: LuGlassTokens.fFoot,
                color: LuGlassTokens.ink3(context),
              ),
            ),
          if (item.showChevron) ...[
            const SizedBox(width: LuGlassTokens.s6),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: LuGlassTokens.ink3(context),
            ),
          ],
        ],
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({required this.item});

  final LuSettingNav item;

  @override
  Widget build(BuildContext context) {
    return _RowShell(
      onTap: () => Navigator.of(context).pushNamed(item.route),
      child: Row(
        children: [
          if (item.icon != null) ...[
            Icon(
              item.icon,
              size: 19,
              color: item.iconColor ?? LuGlassTokens.blue,
            ),
            const SizedBox(width: LuGlassTokens.s10),
          ],
          Expanded(child: _TitleBlock(item: item)),
          if (item.value != null)
            Text(
              item.value!,
              style: TextStyle(
                fontSize: LuGlassTokens.fFoot,
                color: LuGlassTokens.ink3(context),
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
    );
  }
}
