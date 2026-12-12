import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/pages/menu/route_visibility.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/my/my_controller.dart';
import 'package:XL/pages/my/my_space_view.dart';
import 'package:XL/pages/my/watch_report_page.dart';

class MyPage extends StatefulWidget {
  const MyPage({super.key, required this.controller});

  final MyController controller;

  @override
  State<MyPage> createState() => _MyPageState();
}

class _MyPageState extends State<MyPage> {
  bool _attached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setAttached(!RouteVisibility.isCoveredOf(context));
  }

  @override
  void didUpdateWidget(covariant MyPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_attached && oldWidget.controller != widget.controller) {
      oldWidget.controller.detach();
      widget.controller.attach();
    }
  }

  @override
  void dispose() {
    _setAttached(false);
    super.dispose();
  }

  void _setAttached(bool value) {
    if (_attached == value) return;
    _attached = value;
    if (value) {
      widget.controller.attach();
    } else {
      widget.controller.detach();
    }
  }

  void _open(MyDestination destination) {
    if (destination == MyDestination.report) {
      // 年报不是设置页，直接推一个页面，不用往模块路由表里加东西。
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => WatchReportPage(
            histories: widget.controller.histories,
          ),
        ),
      );
      return;
    }
    // 设置类入口已收敛：统一进设置首页（番剧/Emby/全局三区），
    // 「我的」不再重复列外观/播放/弹幕/规则/同步/存储/关于/代理。
    context.pushNamed(switch (destination) {
        MyDestination.history => '/settings/history/',
        MyDestination.downloads => '/settings/download/',
        MyDestination.emby => '/tab/emby/',
        MyDestination.settings => '/settings/',
        MyDestination.timeline => '/tab/timeline/',
        MyDestination.discover => '/emby/discover',
        MyDestination.watchlist => '/emby/watchlist',
        MyDestination.calendar => '/emby/calendar',
        MyDestination.stats => '/emby/stats',
        // 上面已经提前 return，这里只是让 switch 穷尽。
        MyDestination.report => '/my/',
      });
  }

  @override
  Widget build(BuildContext context) {
    // 预览稿「我的」页是页内 34px 大标题（.page-title），不走 AppBar。
    return Scaffold(
      // 内容层早就是 LU 了，外壳还留着拟态底色，一页里两套材质最扎眼。
      backgroundColor: LuColors.page(context),
      body: SafeArea(
        top: true,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LuPageHead(
              title: '我的',
              actions: [
                LuIconBtn(
                  icon: Icons.settings_outlined,
                  tooltip: '设置',
                  onTap: () => context.pushNamed('/settings/'),
                ),
              ],
              topPadding: 10,
            ),
            Expanded(
              child: Observer(
                builder: (context) => MySpaceView(
                  stats: widget.controller.watchStats,
                  onOpen: _open,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
