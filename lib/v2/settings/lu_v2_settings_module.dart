import 'package:flutter_modular/flutter_modular.dart';
import 'package:XL/v2/pages/lu_v2_ai_services_page.dart';
import 'package:XL/v2/pages/lu_v2_settings_page.dart';
import 'package:XL/v2/settings/lu_v2_settings_specs.dart';

/// v2 设置子页路由。
///
/// 做成独立 module 而不是塞进根模块的级联里：Dart 的 cascade 里放不了
/// `for` 循环，而 15 条路由手写一遍必然会漏。
///
/// 路径是 `/v2/settings/<path>`，平铺，没有父路由 —— 设置首页是 shell 的
/// 一个页签，不是路由，做成父子会在返回栈里压出两份设置列表。
final luV2SettingsModule = createModule(
  path: LuV2SettingsRoot.path,
  register: (c) {
    for (final LuV2SettingDef def in luV2SettingDefs) {
      c.route(
        def.path,
        child: (context, state) => LuV2SettingDetailPage(def: def),
      );
    }
    // AI 服务不走规格表：它要读服务商列表、跑连通性测试，
    // 是有状态的自定义页。
    c.route(
      '/ai',
      child: (context, state) => const LuV2AiServicesPage(),
    );
  },
);
