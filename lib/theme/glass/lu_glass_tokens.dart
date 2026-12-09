import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// 液态玻璃设计令牌。
///
/// 这套数字不是审美偏好，是从两处实测反推出来的：
///   1. `liquid_glass_widgets` 里 `LiquidGlassSettings.ios26Light/Dark` 的
///      参数（它们是对着 iPhone 17 Pro / iOS 26.0 模拟器校准的）；
///   2. CapyPlayer 1.1.9 的 ipa 里那套玻璃的用量（同一个包，不同参数）。
///
/// 分三层，跟 Apple HIG 一致：
///   - **chrome**：导航层（底栏、顶栏、工具条）。近乎透明，强镜面边缘光。
///   - **overlay**：浮层（菜单、弹窗、HUD）。比导航厚，保证字压在任意背景上都能读。
///   - **content**：内容卡。**必须压得住字** —— 这是最容易翻车的一层，
///     做成全透的话，背后的海报会把房号、标题冲得看不见。
///
/// 改这套值之前先看 `LuGlassBackdrop`：玻璃要有东西可折射才成立，
/// 纯色底上的玻璃就是一块灰板。
class LuGlassTokens {
  LuGlassTokens._();

  // ── 圆角 ──────────────────────────────────────────────────────────────
  // iOS 26 的玻璃是「超椭圆」不是正圆角，但半径数值按正圆角给，
  // 由 LiquidRoundedSuperellipse 负责转形。
  static const double rChip = 8;
  static const double rField = 13;
  static const double rButton = 14;
  static const double rCard = 20;
  static const double rSheet = 26;
  static const double rNav = 31;

  // ── 间距 ──────────────────────────────────────────────────────────────
  static const double s2 = 2;
  static const double s4 = 4;
  static const double s6 = 6;
  static const double s8 = 8;
  static const double s10 = 10;
  static const double s12 = 12;
  static const double s14 = 14;
  static const double s16 = 16;
  static const double s20 = 20;
  static const double s24 = 24;

  /// 页面左右留白。跟 iOS 的大标题页对齐。
  static const double pageH = 16;

  /// 内容区底部留白：底栏 62 + 下边距 22 + 呼吸 12。
  static const double pageBottom = 108;

  // ── 字号 ──────────────────────────────────────────────────────────────
  static const double fMicro = 10;
  static const double fCaption = 11.5;
  static const double fFoot = 12.5;
  static const double fBody = 14;
  static const double fRow = 15;
  static const double fSubtitle = 17;
  static const double fTitle = 20;
  static const double fLarge = 27;
  static const double fHuge = 30;

  // ── 尺寸 ──────────────────────────────────────────────────────────────
  static const double navHeight = 62;
  static const double navRadius = 31;
  static const double navInset = 14;
  static const double navBottom = 22;

  static const double appBarHeight = 44;
  static const double largeTitleHeight = 52;

  static const double rowHeight = 50;
  static const double fieldHeight = 44;
  static const double buttonHeight = 46;
  static const double iconButton = 36;
  static const double tabHeight = 50;

  // ── 动效 ──────────────────────────────────────────────────────────────
  /// 按下反馈。快到感觉不到延迟，慢到能看见形变。
  static const Duration dPress = Duration(milliseconds: 140);

  /// 常规过渡（选中指示滑动、展开收起）。
  static const Duration dNormal = Duration(milliseconds: 260);

  /// 弹层进出。
  static const Duration dSheet = Duration(milliseconds: 340);

  /// iOS 的弹簧曲线：起步快、末端轻微过冲。
  static const Curve cSpring = Cubic(0.32, 1.32, 0.44, 1);

  /// 标准减速曲线，用于不需要过冲的位移。
  static const Curve cEase = Curves.easeOutCubic;

  // ── 颜色 ──────────────────────────────────────────────────────────────
  static bool isDark(BuildContext context) =>
      Theme.maybeBrightnessOf(context) == Brightness.dark;

  /// 页面底：玻璃下面那层。深色不是纯黑（纯黑上玻璃没有折射细节）。
  static Color page(BuildContext context) =>
      isDark(context) ? const Color(0xFF0C0D12) : const Color(0xFFF3F1F2);

  /// 内容卡的不透明底。**这一层是内容可读性的保证**，别为了"更玻璃"调低。
  static Color contentFloor(BuildContext context) => isDark(context)
      ? const Color(0x8F0D0F15) // 56% 深底
      : const Color(0xB8FFFFFF); // 72% 白底

  static Color ink(BuildContext context) =>
      isDark(context) ? const Color(0xFFF2F2F5) : const Color(0xFF0B0B0F);

  static Color ink2(BuildContext context) =>
      isDark(context) ? const Color(0xA6F2F2F5) : const Color(0x940B0B0F);

  static Color ink3(BuildContext context) =>
      isDark(context) ? const Color(0x6BF2F2F5) : const Color(0x5C0B0B0F);

  /// 发丝线。深色下不能比 8% 更重，否则满屏横线。
  static Color hair(BuildContext context) => isDark(context)
      ? const Color(0x14FFFFFF)
      : const Color(0x13000000);

  static const Color blue = Color(0xFF007AFF);
  static const Color green = Color(0xFF34C759);
  static const Color red = Color(0xFFFF3B30);
  static const Color amber = Color(0xFFFF9F0A);
  static const Color purple = Color(0xFF7B61FF);

  // ── 玻璃参数 ──────────────────────────────────────────────────────────

  /// 导航层：对齐 iOS 26 `glassEffect(.regular)`。
  static LiquidGlassSettings chrome(BuildContext context) =>
      isDark(context)
          ? LiquidGlassSettings.ios26Dark
          : LiquidGlassSettings.ios26Light;

  /// 浮层：在导航的基础上加厚，让文字在任何背景上都读得清。
  static LiquidGlassSettings overlay(BuildContext context) =>
      chrome(context).copyWith(thickness: 40, frostOpacity: 0.90);

  /// 内容卡：白高光 + 深底，两层叠。
  ///
  /// 只有白高光的话，背后的海报色块会整片透上来。这里把 frost 拉高、
  /// 玻璃色压深，等于在 shader 之上再垫一层底 —— 视觉上还是玻璃（边缘有
  /// 折射、有高光），但字压得住。
  static LiquidGlassSettings content(BuildContext context) {
    final bool dark = isDark(context);
    return chrome(context).copyWith(
      thickness: 26,
      frost: 26,
      frostOpacity: dark ? 0.88 : 0.80,
      frostClamp: dark ? -0.30 : 0.36,
      saturation: dark ? 1.35 : 1.9,
      glassColor: dark ? const Color(0x2EFFFFFF) : const Color(0xB8FFFFFF),
      lightIntensity: dark ? 0.16 : 0.06,
      rimLight: dark ? 0.26 : 0.9,
    );
  }

  /// 形状：玻璃一律走超椭圆。
  static LiquidShape shape(double radius) =>
      LiquidRoundedSuperellipse(borderRadius: radius);
}
