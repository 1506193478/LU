import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:XL/app_module.dart';
import 'package:XL/app_widget.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:XL/bean/settings/theme_provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:XL/services/deep_links/app_deep_links.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/services/theme/lu_background.dart';
import 'package:XL/services/download/download_directory_service.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:XL/services/network/metered_network_service.dart';
import 'package:XL/services/emby/emby_update_watcher.dart';
import 'package:XL/services/network/ech_http_licenses.dart';
import 'package:XL/services/network/proxy_manager.dart';
import 'package:XL/services/network/system_proxy_service.dart';
import 'package:XL/services/notification/lu_notification_center.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'package:XL/pages/error/storage_error_page.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:XL/utils/device.dart';
import 'package:XL/utils/window_corner.dart';
import 'package:XL/services/platform/desktop_window_config.dart';
import 'package:XL/services/platform/webview_feature_service.dart';
import 'package:XL/bean/dialog/dialog_helper.dart';
import 'package:XL/navigation.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 兜底错误处理：以前 Dart 层的异常只打到控制台，用户那边看到的就是
  // 「闪退 / 卡死但没提示」。现在统一写进日志文件，方便事后查。
  // 注意只兜 Dart 异常；原生崩溃（SIGSEGV 之类）还得靠平台侧修。
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    KazumiLogger().e(
      'FlutterError: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    KazumiLogger().e('Uncaught error', error: error, stackTrace: stack);
    return true;
  };

  AppDeepLinks().start();
  registerEchHttpLicenses();
  MediaKit.ensureInitialized();
  // 液态玻璃 shader 字节码预加载：必须在 runApp 之前完成，避免首帧白闪/卡顿。
  // 自适应画质：先按 standard 起，benchmark 通过后自动升 premium（Impeller）。
  // 与存储链互不依赖，先并行起跑，runApp 前 await 兜底。
  final glassInit = LiquidGlassWidgets.initialize();
  if (Platform.isAndroid || Platform.isIOS) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      statusBarColor: Colors.transparent,
    ));
  }

  // WebView 特性探测也和存储链并行（只影响 Android 首启速度）。
  final webViewInit = Platform.isAndroid
      ? WebViewFeatureService.initialize()
      : Future<void>.value();

  try {
    final hivePath = '${(await getApplicationSupportDirectory()).path}/hive';
    await Hive.initFlutter(hivePath);
    await GStorage.init();
    // 四个互相独立的初始化并行跑：通知欢迎语、后台播放迁移、底色迁移、
    // 原生崩溃日志收集。
    await Future.wait(<Future<void>>[
      LuNotificationCenter.instance.seedIfNeeded(429),
      _migrateBackgroundPlayback(),
      _migrateOilBackdrop(),
      _collectNativeCrashLog(),
    ]);
  } catch (e) {
    debugPrint('Storage initialization failed: $e');

    if (isDesktop()) {
      await windowManager.ensureInitialized();
      windowManager.waitUntilReadyToShow(null, () async {
        // window_manager controls desktop visibility to avoid startup flicker.
        await windowManager.show();
        await windowManager.focus();
      });
    }
    runApp(MaterialApp(
        title: '初始化失败',
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [
          Locale.fromSubtags(
              languageCode: 'zh', scriptCode: 'Hans', countryCode: "CN")
        ],
        locale: const Locale.fromSubtags(
            languageCode: 'zh', scriptCode: 'Hans', countryCode: "CN"),
        builder: (context, child) {
          return const StorageErrorPage();
        }));
    return;
  }
  // 存储就绪后：目录权限恢复与计费网络判定互不依赖，并行。
  // （两者都读 GStorage，必须在存储链完成之后。）
  await Future.wait(<Future<void>>[
    DownloadDirectoryService().restoreAccess(),
    MeteredNetworkService.refresh(),
  ]);
  // 追更提醒轮询：自带延迟首查 + 6 小时节拍，这里只点火，不阻塞启动。
  if (EmbyUpdateWatcher.enabled) {
    EmbyUpdateWatcher.instance.start();
  }
  // 兜底：无论存储链多快，runApp 前必须保证 shader 就绪。
  // 两个初始化互不依赖，并行收尾。
  await Future.wait(<Future<void>>[glassInit, webViewInit]);
  final showWindowButton = DesktopWindowConfig.showWindowButton;
  if (isDesktop()) {
    await windowManager.ensureInitialized();
    final lowResolution = await isLowResolution();
    final frameless = DesktopWindowConfig.frameless;
    final windowOptions = WindowOptions(
      size: lowResolution ? const Size(840, 600) : const Size(1280, 860),
      center: true,
      skipTaskbar: false,
      // 窗口背景**不要**设成透明。
      //
      // 透明是为了让外壳裁出来的四个圆角能透出桌面，代价有两个：
      // 1. 整窗每一帧都要和桌面做一次 alpha 合成，拖拽缩放时掉帧特别明显；
      // 2. Windows 11 的 DWM 会给透明窗口区域叠一层背景模糊，于是四周出现
      //    一圈"莫名其妙的玻璃"——用户看到的就是这个。
      // 改成实色之后圆角不再透桌面，但那圈也就彻底没了。
      backgroundColor: null,
      // macOS embeds native buttons in the Flutter view.
      titleBarStyle: frameless || Platform.isMacOS || !showWindowButton
          ? TitleBarStyle.hidden
          : TitleBarStyle.normal,
      windowButtonVisibility: frameless ? false : showWindowButton,
      title: 'LU',
    );
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      if (frameless) {
        // 只去系统边框，缩放交给 WindowShell 的八向热区；背景保持不透明。
        await windowManager.setAsFrameless();
        // frameless 之后 Win11 不再自动给窗口画圆角，四角露出直角的留白。
        // 让 DWM 按系统主题补回圆角（Win10 无此属性，静默保持直角）。
        applyWindowRoundCorner();
      }
      // window_manager controls desktop visibility to avoid startup flicker.
      await windowManager.show();
      await windowManager.focus();
    });
  }
  if (Platform.isWindows) {
    SystemProxyService.init();
  }
  ProxyManager.applyProxy();
  runApp(
    // 液态玻璃外壳：注入 iOS 26 GlassTheme + 自适应画质（standard→premium）。
    // brightnessResolver 走 Material 的 Theme，保证 App 内切主题时玻璃跟着变。
    LiquidGlassWidgets.wrap(
      adaptiveQuality: true,
      respectSystemAccessibility: true,
      brightnessResolver: Theme.maybeBrightnessOf,
      theme: const GlassThemeData.ios26(),
      child: ModularApp(
        module: appModule,
        navigatorKey: rootNavigatorKey,
        navigatorObservers: [KazumiDialog.observer, rootRouteObserver],
        defaultTransition: TransitionType.material,
        provide: (scoped) {
          scoped.addChangeNotifier<ThemeProvider>(ThemeProvider.new);
        },
        child: const AppWidget(),
      ),
    ),
  );
}

/// 一次性迁移：4.2.4 起「后台播放」默认开启。
///
/// 老版本默认是关的，用户哪怕没动过设置也可能在某个流程里被写成 false；
/// 用户明确要求「切到别的 App 还能继续播」，这里强制打开一次，
/// 之后仍然可以在「播放设置 → 后台播放」里关掉。
Future<void> _migrateBackgroundPlayback() async {
  try {
    if (GStorage.getSetting(SettingsKeys.backgroundPlaybackMigrated)) return;
    await GStorage.putSetting(SettingsKeys.backgroundPlayback, true);
    await GStorage.putSetting(SettingsKeys.backgroundPlaybackMigrated, true);
  } catch (_) {
    // 迁移失败不影响启动。
  }
}

/// 收走原生侧上一次崩溃的记录（原生 C++ 崩溃只会闪退，
/// 不落盘就完全查不动）。读走即删，并入应用日志。
Future<void> _collectNativeCrashLog() async {
  if (isDesktop()) return;
  try {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/lu_crash.txt');
    if (!await file.exists()) return;
    final text = await file.readAsString();
    await file.delete();
    if (text.trim().isEmpty) return;
    KazumiLogger().e('native.crash: ${text.length > 1500 ? text.substring(0, 1500) : text}');
  } catch (_) {
    // 收集失败不影响启动。
  }
}

/// 一次性迁移：把默认底色换成「油画」。
///
/// 背景从「拟态安全色」（饱和度 0.3 左右的浅色块）换成高饱和色斑，
/// 是为了让液态玻璃有东西可折射 —— 旧底色上玻璃就是一块灰板。
///
/// 只覆盖**用户从没主动改过**的情况（存的值还是旧默认值），
/// 用户自己选过的预设不动。老用户可以在「外观 → 背景」里改回去。
Future<void> _migrateOilBackdrop() async {
  try {
    if (GStorage.getSetting(_oilBackdropMigrated)) return;
    const Set<String> legacyDefaults = <String>{'aurora', 'night'};
    if (legacyDefaults.contains(LuBackground.presetIdFor(true))) {
      await LuBackground.setPreset(true, 'oil');
    }
    if (legacyDefaults.contains(LuBackground.presetIdFor(false))) {
      await LuBackground.setPreset(false, 'oil_light');
    }
    await GStorage.putSetting(_oilBackdropMigrated, true);
  } catch (_) {
    // 迁移失败不影响启动，下次启动重试。
  }
}

/// 迁移标记。放在这里而不是 SettingsKeys：它只服务一次性迁移，
/// 没有设置页会读它。
const SettingKey<bool> _oilBackdropMigrated = SettingKey<bool>(
  'lu.bg.oilMigrated',
  false,
  group: SettingGroup.theme,
);
