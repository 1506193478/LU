import 'dart:io';

import 'package:flutter/material.dart';

import 'package:XL/services/storage/settings_keys.dart';
import 'package:XL/services/storage/storage.dart';

/// 背景里的一颗光球。
@immutable
class LuBgOrb {
  const LuBgOrb({
    required this.dx,
    required this.dy,
    required this.radius,
    required this.color,
    required this.strength,
  });

  /// 圆心（相对宽高的比例）。
  final double dx;
  final double dy;

  /// 半径（相对短边的比例）。
  final double radius;
  final Color color;

  /// 中心不透明度。
  final double strength;
}

/// 一套背景：四段底色渐变 + 若干光球。
@immutable
class LuBgPreset {
  const LuBgPreset({
    required this.id,
    required this.name,
    required this.dark,
    required this.colors,
    required this.orbs,
  });

  final String id;
  final String name;

  /// 这套是给深色模式用的，还是给浅色模式用的。
  final bool dark;

  /// 四段渐变（从左上到右下）。
  final List<Color> colors;
  final List<LuBgOrb> orbs;
}

/// 背景外观：预设 + 用户自定义图片。
///
/// 深浅模式**各记一套**：同一个用户白天用浅色、晚上用深色，两边想要的
/// 氛围通常不一样，共用一个 id 会让某一边永远差一点。
///
/// 自定义图片只存一份，深浅共用——图片本身不适合也跟着主题换，
/// 变化的是盖在上面的遮罩浓度。
abstract final class LuBackground {
  LuBackground._();

  /// 切换后台重建通知。[LuBackdrop] 挂在 MaterialApp.builder 上，
  /// 不会因为页面 setState 而重建，所以必须走 notifier。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  // 默认底色换成「油画」：玻璃的观感来自背景被折射，
  // 原来的 aurora/night 饱和度压在 0.3 左右，玻璃贴上去是灰板。
  static const SettingKey<String> _lightKey = SettingKey<String>(
    'lu.bg.light',
    'oil_light',
    group: SettingGroup.theme,
  );
  static const SettingKey<String> _darkKey = SettingKey<String>(
    'lu.bg.dark',
    'oil',
    group: SettingGroup.theme,
  );
  static const SettingKey<String> _imageKey = SettingKey<String>(
    'lu.bg.image',
    '',
    group: SettingGroup.theme,
  );

  // ---------------------------------------------------------------- 预设

  static const List<LuBgPreset> presets = <LuBgPreset>[
    // ------------------------------ 浅色
    LuBgPreset(
      id: 'aurora',
      name: '极光',
      dark: false,
      colors: <Color>[
        Color(0xFFD6E0FF),
        Color(0xFFE7DAF9),
        Color(0xFFFFDFE8),
        Color(0xFFD6EEF7),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.24, dy: 0.10, radius: 0.52, color: Color(0xFF688CFF), strength: 0.52),
        LuBgOrb(dx: 0.86, dy: 0.32, radius: 0.50, color: Color(0xFFC67CFF), strength: 0.44),
        LuBgOrb(dx: 0.10, dy: 0.66, radius: 0.54, color: Color(0xFFFF8CB6), strength: 0.38),
        LuBgOrb(dx: 0.90, dy: 0.84, radius: 0.52, color: Color(0xFF4AE0F6), strength: 0.34),
        LuBgOrb(dx: 0.52, dy: 0.44, radius: 0.46, color: Color(0xFFFFFFFF), strength: 0.26),
      ],
    ),
    LuBgPreset(
      id: 'sakura',
      name: '樱雾',
      dark: false,
      colors: <Color>[
        Color(0xFFFFE6EE),
        Color(0xFFFFDCE8),
        Color(0xFFF6E4FF),
        Color(0xFFEDE6FF),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.20, dy: 0.14, radius: 0.56, color: Color(0xFFFF9EC0), strength: 0.46),
        LuBgOrb(dx: 0.84, dy: 0.28, radius: 0.50, color: Color(0xFFD9A0FF), strength: 0.40),
        LuBgOrb(dx: 0.14, dy: 0.72, radius: 0.54, color: Color(0xFFFFC0D0), strength: 0.36),
        LuBgOrb(dx: 0.88, dy: 0.86, radius: 0.50, color: Color(0xFFB9C4FF), strength: 0.30),
        LuBgOrb(dx: 0.50, dy: 0.46, radius: 0.44, color: Color(0xFFFFFFFF), strength: 0.24),
      ],
    ),
    LuBgPreset(
      id: 'mint',
      name: '海盐',
      dark: false,
      colors: <Color>[
        Color(0xFFD8F1F8),
        Color(0xFFDAF3EC),
        Color(0xFFE7F0FF),
        Color(0xFFF0EAFF),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.22, dy: 0.12, radius: 0.54, color: Color(0xFF57D6E8), strength: 0.44),
        LuBgOrb(dx: 0.86, dy: 0.34, radius: 0.50, color: Color(0xFF5FD9A8), strength: 0.36),
        LuBgOrb(dx: 0.12, dy: 0.70, radius: 0.52, color: Color(0xFF7FA8FF), strength: 0.34),
        LuBgOrb(dx: 0.86, dy: 0.86, radius: 0.50, color: Color(0xFFC2A8FF), strength: 0.28),
        LuBgOrb(dx: 0.50, dy: 0.46, radius: 0.44, color: Color(0xFFFFFFFF), strength: 0.22),
      ],
    ),
    LuBgPreset(
      id: 'mist',
      name: '晨雾',
      dark: false,
      colors: <Color>[
        Color(0xFFE4EBFA),
        Color(0xFFDCE4FA),
        Color(0xFFE7E0F9),
        Color(0xFFE9ECF9),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.14, dy: 0.08, radius: 0.52, color: Color(0xFF6BB7FF), strength: 0.40),
        LuBgOrb(dx: 0.88, dy: 0.92, radius: 0.52, color: Color(0xFF8F7BFF), strength: 0.34),
        LuBgOrb(dx: 0.50, dy: 0.44, radius: 0.44, color: Color(0xFFFFFFFF), strength: 0.30),
      ],
    ),
    LuBgPreset(
      id: 'sky',
      name: '晴空',
      dark: false,
      colors: <Color>[
        Color(0xFFE2F0FA),
        Color(0xFFDFF2EA),
        Color(0xFFE4EDFB),
        Color(0xFFF7E4EF),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.10, dy: 0.12, radius: 0.50, color: Color(0xFF57D9B4), strength: 0.36),
        LuBgOrb(dx: 0.86, dy: 0.24, radius: 0.50, color: Color(0xFF6BB7FF), strength: 0.36),
        LuBgOrb(dx: 0.48, dy: 0.94, radius: 0.50, color: Color(0xFFFF96B4), strength: 0.30),
        LuBgOrb(dx: 0.50, dy: 0.44, radius: 0.44, color: Color(0xFFFFFFFF), strength: 0.28),
      ],
    ),
    LuBgPreset(
      id: 'dusk',
      name: '暮光',
      dark: false,
      colors: <Color>[
        Color(0xFFFFE7CE),
        Color(0xFFFFD8DC),
        Color(0xFFEBD8F7),
        Color(0xFFD8E2FF),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.18, dy: 0.16, radius: 0.54, color: Color(0xFFFFB067), strength: 0.46),
        LuBgOrb(dx: 0.84, dy: 0.26, radius: 0.50, color: Color(0xFFFF8FA8), strength: 0.40),
        LuBgOrb(dx: 0.14, dy: 0.74, radius: 0.52, color: Color(0xFFB98CFF), strength: 0.32),
        LuBgOrb(dx: 0.88, dy: 0.84, radius: 0.50, color: Color(0xFF6FA8FF), strength: 0.30),
        LuBgOrb(dx: 0.50, dy: 0.44, radius: 0.44, color: Color(0xFFFFFFFF), strength: 0.24),
      ],
    ),
    // ------------------------------ 深色
    LuBgPreset(
      id: 'night',
      name: '夜航',
      dark: true,
      colors: <Color>[
        Color(0xFF0D1017),
        Color(0xFF141824),
        Color(0xFF171523),
        Color(0xFF0A0D13),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.24, dy: 0.10, radius: 0.52, color: Color(0xFF566CA8), strength: 0.42),
        LuBgOrb(dx: 0.86, dy: 0.32, radius: 0.50, color: Color(0xFF685C96), strength: 0.35),
        LuBgOrb(dx: 0.10, dy: 0.66, radius: 0.54, color: Color(0xFF466E8C), strength: 0.32),
        LuBgOrb(dx: 0.90, dy: 0.84, radius: 0.52, color: Color(0xFF786084), strength: 0.28),
        LuBgOrb(dx: 0.52, dy: 0.44, radius: 0.46, color: Color(0xFFC8D2EB), strength: 0.10),
      ],
    ),
    LuBgPreset(
      id: 'polar',
      name: '极夜蓝',
      dark: true,
      colors: <Color>[
        Color(0xFF0A0E1A),
        Color(0xFF10182B),
        Color(0xFF161528),
        Color(0xFF0A0E1A),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.14, dy: 0.02, radius: 0.50, color: Color(0xFF6BB7FF), strength: 0.30),
        LuBgOrb(dx: 0.90, dy: 0.95, radius: 0.52, color: Color(0xFF8F7BFF), strength: 0.26),
        LuBgOrb(dx: 0.70, dy: 0.34, radius: 0.36, color: Color(0xFF57D9B4), strength: 0.10),
      ],
    ),
    LuBgPreset(
      id: 'aurora_night',
      name: '极光',
      dark: true,
      colors: <Color>[
        Color(0xFF0A0E1A),
        Color(0xFF0E2119),
        Color(0xFF121F30),
        Color(0xFF1C1230),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.10, dy: 0.14, radius: 0.50, color: Color(0xFF57D9B4), strength: 0.28),
        LuBgOrb(dx: 0.86, dy: 0.24, radius: 0.50, color: Color(0xFF6BB7FF), strength: 0.24),
        LuBgOrb(dx: 0.50, dy: 0.96, radius: 0.52, color: Color(0xFFFF7AA8), strength: 0.20),
      ],
    ),
    LuBgPreset(
      id: 'rose_night',
      name: '暗夜玫瑰',
      dark: true,
      colors: <Color>[
        Color(0xFF0D0A16),
        Color(0xFF1E1222),
        Color(0xFF171020),
        Color(0xFF0D0A16),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.18, dy: 0.04, radius: 0.52, color: Color(0xFFFF7AA8), strength: 0.26),
        LuBgOrb(dx: 0.85, dy: 0.90, radius: 0.52, color: Color(0xFF8F7BFF), strength: 0.26),
      ],
    ),
    LuBgPreset(
      id: 'ink',
      name: '墨紫',
      dark: true,
      colors: <Color>[
        Color(0xFF120E1C),
        Color(0xFF1A1226),
        Color(0xFF221428),
        Color(0xFF0E0B16),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.22, dy: 0.12, radius: 0.54, color: Color(0xFF6E4B9E), strength: 0.40),
        LuBgOrb(dx: 0.84, dy: 0.30, radius: 0.50, color: Color(0xFF9A5BA8), strength: 0.32),
        LuBgOrb(dx: 0.12, dy: 0.70, radius: 0.52, color: Color(0xFF4A3C82), strength: 0.30),
        LuBgOrb(dx: 0.88, dy: 0.86, radius: 0.50, color: Color(0xFF7A4E7E), strength: 0.26),
        LuBgOrb(dx: 0.50, dy: 0.44, radius: 0.44, color: Color(0xFFE0D2F0), strength: 0.08),
      ],
    ),
    LuBgPreset(
      id: 'ocean',
      name: '深海',
      dark: true,
      colors: <Color>[
        Color(0xFF08131F),
        Color(0xFF0C1C2C),
        Color(0xFF0A2230),
        Color(0xFF06101A),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.20, dy: 0.14, radius: 0.54, color: Color(0xFF2C6E9E), strength: 0.42),
        LuBgOrb(dx: 0.86, dy: 0.34, radius: 0.50, color: Color(0xFF227E8C), strength: 0.34),
        LuBgOrb(dx: 0.14, dy: 0.72, radius: 0.52, color: Color(0xFF2A4E86), strength: 0.32),
        LuBgOrb(dx: 0.86, dy: 0.88, radius: 0.50, color: Color(0xFF1E6A7A), strength: 0.26),
        LuBgOrb(dx: 0.50, dy: 0.44, radius: 0.44, color: Color(0xFFBEDDF0), strength: 0.08),
      ],
    ),
    LuBgPreset(
      id: 'forest',
      name: '森夜',
      dark: true,
      colors: <Color>[
        Color(0xFF0B1410),
        Color(0xFF12201A),
        Color(0xFF0F1C18),
        Color(0xFF08100C),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.22, dy: 0.12, radius: 0.54, color: Color(0xFF2E7A5A), strength: 0.38),
        LuBgOrb(dx: 0.86, dy: 0.32, radius: 0.50, color: Color(0xFF3E8A6E), strength: 0.32),
        LuBgOrb(dx: 0.12, dy: 0.72, radius: 0.52, color: Color(0xFF2A6E60), strength: 0.30),
        LuBgOrb(dx: 0.88, dy: 0.86, radius: 0.50, color: Color(0xFF4A7A50), strength: 0.24),
        LuBgOrb(dx: 0.50, dy: 0.44, radius: 0.44, color: Color(0xFFC8E8D4), strength: 0.07),
      ],
    ),
    // ── 油画 ──────────────────────────────────────────────────────────
    //
    // 这套是给液态玻璃用的，不是给普通页面用的。
    //
    // 上面所有预设的饱和度都压在 0.24~0.42 —— 那是「拟态/白卡」时代的
    // 安全值，浅色块压在内容后面不会抢戏。但玻璃的观感来自「背景被折射」，
    // 背景太平，玻璃就是灰板。
    //
    // 这套把三团主色拉到 0.62~0.72，并且刻意让它们**不均匀分布**
    // （左上紫、右侧青、左下橙），加上底色本身三段有明暗差，
    // 玻璃边缘才会出现真正的色散和镜面高光。
    //
    // 参照：CapyPlayer 的 onboarding 底图（手绘油画，同一种思路）。
    LuBgPreset(
      id: 'oil',
      name: '油画',
      dark: true,
      colors: <Color>[
        Color(0xFF1A1430),
        Color(0xFF0E1A2A),
        Color(0xFF221428),
        Color(0xFF0A0C14),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.16, dy: 0.08, radius: 0.58, color: Color(0xFF7B5BFF), strength: 0.70),
        LuBgOrb(dx: 0.88, dy: 0.30, radius: 0.54, color: Color(0xFF00C2B2), strength: 0.62),
        LuBgOrb(dx: 0.10, dy: 0.74, radius: 0.56, color: Color(0xFFFF7A3D), strength: 0.58),
        LuBgOrb(dx: 0.84, dy: 0.90, radius: 0.50, color: Color(0xFFE0489A), strength: 0.46),
        LuBgOrb(dx: 0.48, dy: 0.42, radius: 0.40, color: Color(0xFF6FD8FF), strength: 0.24),
      ],
    ),
    LuBgPreset(
      id: 'oil_light',
      name: '油画（浅）',
      dark: false,
      colors: <Color>[
        Color(0xFFEFE8FF),
        Color(0xFFE2F2FF),
        Color(0xFFFFE8DC),
        Color(0xFFF6E6F2),
      ],
      orbs: <LuBgOrb>[
        LuBgOrb(dx: 0.16, dy: 0.08, radius: 0.58, color: Color(0xFF8F76FF), strength: 0.52),
        LuBgOrb(dx: 0.88, dy: 0.30, radius: 0.54, color: Color(0xFF3ED8C8), strength: 0.46),
        LuBgOrb(dx: 0.10, dy: 0.74, radius: 0.56, color: Color(0xFFFF9A5C), strength: 0.44),
        LuBgOrb(dx: 0.84, dy: 0.90, radius: 0.50, color: Color(0xFFF26FAE), strength: 0.34),
        LuBgOrb(dx: 0.48, dy: 0.42, radius: 0.40, color: Color(0xFFFFFFFF), strength: 0.30),
      ],
    ),
  ];

  static List<LuBgPreset> presetsFor(bool dark) =>
      presets.where((LuBgPreset p) => p.dark == dark).toList();

  static LuBgPreset byId(String id) =>
      presets.firstWhere((LuBgPreset p) => p.id == id,
          orElse: () => presets.first);

  // ---------------------------------------------------------------- 读写

  static String presetIdFor(bool dark) {
    final String id = dark
        ? GStorage.getSetting(_darkKey)
        : GStorage.getSetting(_lightKey);
    // 存的是另一套主题的 id（手改设置或版本迁移），退回该主题的默认。
    final LuBgPreset p = byId(id);
    if (p.dark != dark) {
      return dark ? 'oil' : 'oil_light';
    }
    return p.id;
  }

  static LuBgPreset presetFor(bool dark) => byId(presetIdFor(dark));

  static String get imagePath => GStorage.getSetting(_imageKey);

  static bool get hasImage {
    final String p = imagePath;
    return p.isNotEmpty && File(p).existsSync();
  }

  /// 当前生效：有自定义图片就优先用图片。
  static bool get usingImage => hasImage;

  static Future<void> setPreset(bool dark, String id) async {
    await GStorage.putSetting(dark ? _darkKey : _lightKey, id);
    revision.value++;
  }

  static Future<void> setImage(String path) async {
    await GStorage.putSetting(_imageKey, path);
    revision.value++;
  }

  static Future<void> clearImage() async {
    final String old = imagePath;
    await GStorage.putSetting(_imageKey, '');
    if (old.isNotEmpty) {
      try {
        final File f = File(old);
        if (f.existsSync()) {
          await f.delete();
        }
      } catch (_) {
        // 删不掉就算了，下次导入会覆盖同一个路径。
      }
    }
    revision.value++;
  }
}
