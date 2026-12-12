import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:XL/bean/card/palette_card.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/bean/dialog/dialog_helper.dart';
import 'package:XL/bean/settings/theme_provider.dart';
import 'package:XL/bean/settings/color_type.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_dropdown_tile.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:window_manager/window_manager.dart';
import 'package:XL/utils/device.dart';
import 'package:XL/utils/immersive_theme.dart';
import 'package:XL/utils/theme.dart';
import 'package:XL/bean/widget/clay.dart';

class ThemeSettingsPage extends StatefulWidget {
  const ThemeSettingsPage({super.key});

  @override
  State<ThemeSettingsPage> createState() => _ThemeSettingsPageState();
}

class _ThemeSettingsPageState extends State<ThemeSettingsPage> {
  late dynamic defaultThemeMode;
  late dynamic defaultThemeColor;
  late bool oledEnhance;
  late bool useDynamicColor;
  late bool showWindowButton;
  late bool framelessWindow;
  late bool useSystemFont;
  late bool liquidGlassEnabled;
  late bool frostEnabled;
  late bool frostedCarousel;
  late final ThemeProvider themeProvider;

  @override
  void initState() {
    super.initState();
    defaultThemeMode = GStorage.getSetting(SettingsKeys.themeMode);
    defaultThemeColor = GStorage.getSetting(SettingsKeys.themeColor);
    oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);
    useDynamicColor = GStorage.getSetting(SettingsKeys.useDynamicColor);
    showWindowButton = GStorage.getSetting(SettingsKeys.showWindowButton);
    framelessWindow = GStorage.getSetting(SettingsKeys.framelessWindow);
    useSystemFont = GStorage.getSetting(SettingsKeys.useSystemFont);
    liquidGlassEnabled = LuLiquidGlass.state.value.enabled;
    frostEnabled = LuLiquidGlass.state.value.frostEnabled;
    frostedCarousel = LuLiquidGlass.state.value.frostedCarousel;
    themeProvider = context.read<ThemeProvider>();
  }

  void setTheme(Color? color) {
    var defaultDarkTheme = buildImmersiveTheme(
      brightness: Brightness.dark,
      color: color,
      fontFamily: themeProvider.currentFontFamily,
    );
    var oledTheme = oledDarkTheme(defaultDarkTheme);
    themeProvider.setTheme(
      buildImmersiveTheme(
        brightness: Brightness.light,
        color: color,
        fontFamily: themeProvider.currentFontFamily,
      ),
      oledEnhance ? oledTheme : defaultDarkTheme,
    );
    defaultThemeColor = color?.toARGB32().toRadixString(16) ?? 'default';
    GStorage.putSetting(SettingsKeys.themeColor, defaultThemeColor);
  }

  void resetTheme() {
    var defaultDarkTheme = buildImmersiveTheme(
      brightness: Brightness.dark,
      color: kDefaultAccent,
      fontFamily: themeProvider.currentFontFamily,
    );
    var oledTheme = oledDarkTheme(defaultDarkTheme);
    themeProvider.setTheme(
      buildImmersiveTheme(
        brightness: Brightness.light,
        color: kDefaultAccent,
        fontFamily: themeProvider.currentFontFamily,
      ),
      oledEnhance ? oledTheme : defaultDarkTheme,
    );
    defaultThemeColor = 'default';
    GStorage.putSetting(SettingsKeys.themeColor, 'default');
  }

  void updateTheme(String theme) async {
    if (theme == 'dark') {
      themeProvider.setThemeMode(ThemeMode.dark);
    }
    if (theme == 'light') {
      themeProvider.setThemeMode(ThemeMode.light);
    }
    if (theme == 'system') {
      themeProvider.setThemeMode(ThemeMode.system);
    }
    await GStorage.putSetting(SettingsKeys.themeMode, theme);
    setState(() {
      defaultThemeMode = theme;
    });

    // Update Windows title bar theme
    if (Platform.isWindows) {
      await windowManager.setBrightness(
          themeProvider.isEffectiveDark() ? Brightness.dark : Brightness.light);
    }
  }

  void updateOledEnhance() {
    dynamic color;
    oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);
    if (defaultThemeColor == 'default') {
      color = kDefaultAccent;
    } else {
      color = Color(int.parse(defaultThemeColor, radix: 16));
    }
    setTheme(color);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: const Text('外观设置'),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: Text('外观'),
            tiles: [
              SettingsDropdownTile<String>(
                leading: Icons.dark_mode_rounded,
                title: const Text('深色模式'),
                value: defaultThemeMode,
                fallbackLabel: '跟随系统',
                options: const {'system': '跟随系统', 'light': '浅色', 'dark': '深色'},
                onChanged: updateTheme,
              ),
              SettingsTile(
                leading: Icons.palette_rounded,
                enabled: !useDynamicColor,
                onPressed: (_) async {
                  KazumiDialog.show(builder: (context) {
                    return ClayDialog(
                      title: '配色方案',
                      maxWidth: 460,
                      content: StatefulBuilder(builder:
                          (BuildContext context, StateSetter setState) {
                        final List<Map<String, dynamic>> colorThemes =
                            colorThemeTypes;
                        return Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: isDesktop() ? 8 : 0,
                          children: [
                            ...colorThemes.map(
                              (e) {
                                final index = colorThemes.indexOf(e);
                                return GestureDetector(
                                  onTap: () {
                                    index == 0
                                        ? resetTheme()
                                        : setTheme(e['color']);
                                    KazumiDialog.dismiss();
                                  },
                                  child: Column(
                                    children: [
                                      PaletteCard(
                                        color: e['color'],
                                        selected: (e['color']
                                                    .value
                                                    .toRadixString(16) ==
                                                defaultThemeColor ||
                                            (defaultThemeColor == 'default' &&
                                                index == 0)),
                                      ),
                                      Text(e['label']),
                                    ],
                                  ),
                                );
                              },
                            )
                          ],
                        );
                      }),
                    );
                  });
                },
                title: Text('配色方案'),
              ),
              SettingsTile.switchTile(
                leading: Icons.colorize_rounded,
                enabled: !Platform.isIOS,
                onToggle: (value) async {
                  useDynamicColor = value ?? !useDynamicColor;
                  await GStorage.putSetting(
                      SettingsKeys.useDynamicColor, useDynamicColor);
                  themeProvider.setDynamic(useDynamicColor);
                  setState(() {});
                },
                title: Text('动态配色'),
                initialValue: useDynamicColor,
              ),
              SettingsTile.switchTile(
                leading: Icons.font_download_rounded,
                onToggle: (value) async {
                  useSystemFont = value ?? !useSystemFont;
                  await GStorage.putSetting(
                      SettingsKeys.useSystemFont, useSystemFont);
                  themeProvider.setFontFamily(useSystemFont);
                  dynamic color;
                  if (defaultThemeColor == 'default') {
                    color = kDefaultAccent;
                  } else {
                    color = Color(int.parse(defaultThemeColor, radix: 16));
                  }
                  setTheme(color);
                  setState(() {});
                },
                title: Text('使用系统字体'),
                description: Text('关闭后使用 MI Sans 字体'),
                initialValue: useSystemFont,
              ),
            ],
            bottomInfo: Text('动态配色仅支持安卓12及以上和桌面平台'),
          ),
          SettingsSection(
            title: Text('液态玻璃'),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.blur_on_rounded,
                onToggle: (value) async {
                  liquidGlassEnabled = value ?? !liquidGlassEnabled;
                  await LuLiquidGlass.setEnabled(liquidGlassEnabled);
                  setState(() {});
                },
                title: Text('液态玻璃'),
                description: Text('关闭后使用优化实色材质，布局不变'),
                initialValue: liquidGlassEnabled,
              ),
              SettingsTile.switchTile(
                leading: Icons.grain_rounded,
                enabled: liquidGlassEnabled,
                onToggle: (value) async {
                  frostEnabled = value ?? !frostEnabled;
                  await LuLiquidGlass.setFrostEnabled(frostEnabled);
                  setState(() {});
                },
                title: Text('毛玻璃'),
                description: Text('增强玻璃的雾面与模糊'),
                initialValue: frostEnabled,
              ),
              SettingsTile.switchTile(
                leading: Icons.image_rounded,
                onToggle: (value) async {
                  frostedCarousel = value ?? !frostedCarousel;
                  await LuLiquidGlass.setFrostedCarousel(frostedCarousel);
                  setState(() {});
                },
                title: Text('毛玻璃轮播背景'),
                description: Text('取当前页图片作毛玻璃背景，无图页跟随首页轮播'),
                initialValue: frostedCarousel,
              ),
            ],
            bottomInfo: Text('低系统版本自动降级为当前最优玻璃效果'),
          ),
          SettingsSection(
            title: Text('显示'),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.contrast_rounded,
                onToggle: (value) async {
                  oledEnhance = value ?? !oledEnhance;
                  await GStorage.putSetting(
                      SettingsKeys.oledEnhance, oledEnhance);
                  updateOledEnhance();
                  setState(() {});
                },
                title: Text('OLED优化'),
                description: Text('深色模式下使用纯黑背景'),
                initialValue: oledEnhance,
              ),
            ],
          ),
          if (isDesktop())
            SettingsSection(
              title: Text('窗口'),
              tiles: [
                if (Platform.isWindows)
                  SettingsTile.switchTile(
                    leading: Icons.rounded_corner_rounded,
                    onToggle: (value) async {
                      framelessWindow = value ?? !framelessWindow;
                      await GStorage.putSetting(
                          SettingsKeys.framelessWindow, framelessWindow);
                      setState(() {});
                    },
                    title: Text('无边框窗口'),
                    description: Text('去掉系统标题栏，自绘缩放热区，重启应用生效'),
                    initialValue: framelessWindow,
                  ),
                if (!framelessWindow)
                  SettingsTile.switchTile(
                    leading: Icons.web_asset_rounded,
                    onToggle: (value) async {
                      showWindowButton = value ?? !showWindowButton;
                      await GStorage.putSetting(
                          SettingsKeys.showWindowButton, showWindowButton);
                      setState(() {});
                    },
                    title: Text('使用系统标题栏'),
                    description: Text('重启应用生效'),
                    initialValue: showWindowButton,
                  ),
              ],
            ),
          if (Platform.isAndroid)
            SettingsSection(
              title: Text('屏幕'),
              tiles: [
                SettingsTile(
                  leading: Icons.sixty_fps_rounded,
                  onPressed: (_) async {
                    context.pushNamed('/settings/theme/display');
                  },
                  title: Text('屏幕帧率'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
