import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/pages/search/search_controller.dart';
import 'package:XL/v2/lu_v2_shell.dart';
import 'package:XL/v2/pages/lu_v2_search_page.dart';

/// v2 独立页面（不属于底部四个页签的那些）。
///
/// 搜索页单独做成路由，是因为 [SearchPageController] 需要两个仓库单例，
/// 只有挂在路由的 `provide` 上才拿得到作用域里的实例。
final luV2Module = createModule(
  path: '/v2',
  register: (c) {
    c
      // module 已经挂在 /v2 上，壳本身占根路径。
      ..route(
        '/',
        child: (context, state) => const LuV2Shell(),
        transition: TransitionType.none,
      )
      ..route(
        '/search',
        provide: (Scoped scoped) {
          scoped.add<SearchPageController>(SearchPageController.new);
        },
        child: (context, state) => LuV2SearchPage(
          controller: context.read<SearchPageController>(),
        ),
      );
  },
);
