import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/emby/emby_page.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/discover/episode_calendar_page.dart';
import 'package:XL/pages/discover/watch_stats_page.dart';
import 'package:XL/pages/discover/watchlist_page.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/request/clients/tmdb_client.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/services/discover/watch_stats_service.dart';
import 'package:XL/services/discover/watchlist_store.dart';

/// 「重新认识 LU」：设置里随时可重看的功能导览（不挡首次启动流程，
/// 与既有 onboarding 的使用约定/镜像/规则步骤互不干扰）。
///
/// 六页：海报云 / 首页由你定义 / 想看票根 / 更新日历 /
/// 连接所有资源 / 观看统计。每页预览都尽量用真实数据
/// （TMDB 趋势海报、真实模块开关、真实统计），没数据时
/// 用渐变占位，不编造内容。
class RediscoverLuPage extends StatefulWidget {
  const RediscoverLuPage({super.key});

  @override
  State<RediscoverLuPage> createState() => _RediscoverLuPageState();
}

class _RediscoverLuPageState extends State<RediscoverLuPage>
    with SingleTickerProviderStateMixin {
  final PageController _pageController = PageController();
  late final AnimationController _floatController;
  int _page = 0;
  List<TmdbItem> _posters = const [];

  static const int _pageCount = 6;

  @override
  void initState() {
    super.initState();
    _floatController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat(reverse: true);
    _loadPosters();
  }

  @override
  void dispose() {
    _pageController.dispose();
    _floatController.dispose();
    super.dispose();
  }

  Future<void> _loadPosters() async {
    if (!TmdbClient.instance.isConfigured) return;
    try {
      final items = await TmdbClient.instance.trending();
      if (mounted) setState(() => _posters = items.take(9).toList());
    } catch (_) {
      // 海报云拉不到就用渐变占位，导览照常看。
    }
  }

  void _go(int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(page);
    } else {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _page == _pageCount - 1;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
              child: Row(
                children: [
                  Text(
                    '重新认识 LU',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: LuColors.ink(context),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: Text(isLast ? '完成' : '跳过'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageController,
                onPageChanged: (page) => setState(() => _page = page),
                children: [
                  _posterCloudPage(),
                  _homePage(),
                  _ticketPage(),
                  _calendarPage(),
                  _connectPage(),
                  _statsPage(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
              child: Row(
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < _pageCount; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 260),
                          margin: const EdgeInsets.only(right: 6),
                          width: i == _page ? 22 : 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: i == _page
                                ? const Color(0xFF3A5680)
                                : LuColors.capsule(context),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  if (_page > 0)
                    TextButton(
                      onPressed: () => _go(_page - 1),
                      child: const Text('上一步'),
                    ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: isLast
                        ? () => Navigator.of(context).maybePop()
                        : () => _go(_page + 1),
                    child: Text(isLast ? '开始使用' : '继续'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageShell({
    required String title,
    required String body,
    required Widget preview,
    Widget? action,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              height: 1.2,
              color: LuColors.ink(context),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            body,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.6,
              color: LuColors.ink2(context),
            ),
          ),
          const SizedBox(height: 22),
          preview,
          if (action != null) ...[
            const SizedBox(height: 20),
            action,
          ],
        ],
      ),
    );
  }

  // 1. 海报云
  Widget _posterCloudPage() {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return _pageShell(
      title: '想看的，正在来到眼前',
      body: '发现页把 TMDB 的趋势、热门和按你口味的推荐排成海报墙。'
          '已经在你 Emby 库里的片子会贴上「已在库」，点开就能播，'
          '不用再去库里翻找。',
      preview: SizedBox(
        height: 330,
        child: AnimatedBuilder(
          animation: _floatController,
          builder: (context, _) {
            final t = reduceMotion ? 0.5 : _floatController.value;
            return Stack(
              alignment: Alignment.center,
              children: [
                for (var i = 0; i < 9; i++) _cloudPoster(i, t),
              ],
            );
          },
        ),
      ),
      action: FilledButton.icon(
        // 发现只在 Emby 胶囊内：落到胶囊「发现」页签，不开独立页。
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const EmbyPage(initialPane: 1),
          ),
        ),
        icon: const Icon(Icons.explore_rounded, size: 18),
        label: const Text('在胶囊里打开发现'),
      ),
    );
  }

  Widget _cloudPoster(int index, double t) {
    // 三列错落排布，各自以不同相位上下漂浮，像海报在眼前浮动。
    final column = index % 3;
    final row = index ~/ 3;
    final phase = (index * 0.7) % (math.pi * 2);
    final dy = math.sin(t * math.pi * 2 + phase) * 7;
    final item = index < _posters.length ? _posters[index] : null;
    final width = column == 1 ? 104.0 : 88.0;
    return Positioned(
      left: 6 + column * 118.0 + (row.isOdd ? 16 : 0),
      top: row * 104.0 + dy + (column == 1 ? -8 : 8),
      child: Transform.rotate(
        angle: (column - 1) * 0.05,
        child: DiscoverPoster(
          url: item?.posterUrl,
          title: item?.title ?? 'LU',
          width: width,
          radius: 14,
        ),
      ),
    );
  }

  // 2. 首页由你定义
  Widget _homePage() {
    return _pageShell(
      title: '首页由你定义',
      body: '发现页的模块顺序和显隐都归你管：趋势、热门、为你推荐，'
          '想先看哪个排前面，不想看的直接关掉。这里的开关和发现页是同一份。',
      preview: LuGlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: StatefulBuilder(
          builder: (context, setLocalState) {
            final hidden = DiscoverModulePrefs.hidden;
            return Column(
              children: [
                for (final module in DiscoverModulePrefs.order)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.drag_indicator_rounded),
                    title: Text(
                        DiscoverModulePrefs.labels[module] ?? module),
                    trailing: LuAdaptiveSwitch(
                      value: !hidden.contains(module),
                      onChanged: (value) async {
                        await DiscoverModulePrefs.setHidden(module, !value);
                        setLocalState(() {});
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  // 3. 想看票根
  Widget _ticketPage() {
    final tickets = WatchlistStore.instance.tickets;
    return _pageShell(
      title: '一张票，收好想看的',
      body: '还没入库的片子先收一张想看票。等它进了你的 Emby 库，'
          '票面上会自动亮起「已在库」，点开票就能直接播放。',
      preview: tickets.isNotEmpty
          ? WatchlistTicketCard(ticket: tickets.first, preview: true)
          : const WatchlistTicketCard(
              ticket: WatchlistTicket(
                key: 'preview',
                title: '下一部想看的',
                source: 'tmdb',
                subtitle: '电影 · 2026',
              ),
              preview: true,
            ),
      action: OutlinedButton.icon(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const WatchlistPage()),
        ),
        icon: const Icon(Icons.confirmation_number_outlined, size: 18),
        label: const Text('看看我的票根'),
      ),
    );
  }

  // 4. 更新日历
  Widget _calendarPage() {
    final today = DateTime.now();
    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return _pageShell(
      title: '更新时间，一览无余',
      body: '库里在追的剧、追番的番剧，本周哪天更新、看到第几集，'
          '都汇总在一张周历里。今天更新的会特别标出来。',
      preview: LuGlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                for (var i = 1; i <= 7; i++)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        color: i == today.weekday
                            ? const Color(0xFF0A84FF)
                            : LuColors.capsule(context),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        names[i - 1],
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: i == today.weekday
                              ? Colors.white
                              : LuColors.ink2(context),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.calendar_month_outlined,
                    size: 18, color: LuColors.ink3(context)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    LibraryMatcher.instance.librarySeries.isEmpty
                        ? '连接 Emby 后，你在追的剧会出现在这里'
                        : '库里 ${LibraryMatcher.instance.librarySeries.length} 部剧的更新已汇总',
                    style: LuText.rowSub(context),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      action: OutlinedButton.icon(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
              builder: (_) => const EpisodeCalendarPage()),
        ),
        icon: const Icon(Icons.calendar_month_outlined, size: 18),
        label: const Text('打开更新日历'),
      ),
    );
  }

  // 5. 连接所有资源
  Widget _connectPage() {
    return _pageShell(
      title: '连接你的所有资源',
      body: 'Emby / Jellyfin 服务器、网盘、WebDAV、本地文件，'
          '都收进同一个资源库。发现页找到的片子，也会先去你的库里对一遍。',
      preview: Column(
        children: [
          _connectRow(
            icon: Icons.dns_rounded,
            title: 'Emby / Jellyfin 服务器',
            subtitle: '手动填服务器与账号登录',
            onTap: () => context.pushNamed('/emby/servers'),
          ),
          const SizedBox(height: 10),
          _connectRow(
            icon: Icons.cloud_outlined,
            title: '网盘与云服务',
            subtitle: '在资源库里点选，应用内打开官网授权',
            onTap: () => context.navigate('/tab/emby/'),
          ),
          const SizedBox(height: 10),
          _connectRow(
            icon: Icons.folder_outlined,
            title: '本地与 WebDAV',
            subtitle: '文件、相册视频与自建存储',
            onTap: () => context.navigate('/tab/emby/'),
          ),
        ],
      ),
    );
  }

  Widget _connectRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return LuGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      radius: 18,
      onTap: onTap,
      child: Row(
        children: [
          Icon(icon, size: 22, color: const Color(0xFF3A5680)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: LuColors.ink(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: LuText.rowSub(context)),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: LuColors.chev(context)),
        ],
      ),
    );
  }

  // 6. 观看统计
  Widget _statsPage() {
    final summary = WatchStatsService.summarize(WatchStatsRange.week);
    return _pageShell(
      title: '每一次观看，都有迹可循',
      body: '最近 7 天看了多少集、多少部、大约多少小时，'
          '统计页按天画给你看。时长是按播放位置估算的，口径写得明明白白。',
      preview: LuGlassCard(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            _miniStat(
              summary.estimatedHours >= 1
                  ? '${summary.estimatedHours.toStringAsFixed(1)}h'
                  : '${summary.estimatedMinutes}m',
              '近 7 天估算',
            ),
            _miniStat('${summary.episodes}', '集'),
            _miniStat('${summary.movies}', '部电影'),
            _miniStat('${summary.titles}', '部作品'),
          ],
        ),
      ),
      action: OutlinedButton.icon(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
              builder: (_) => const WatchStatsPage()),
        ),
        icon: const Icon(Icons.bar_chart_rounded, size: 18),
        label: const Text('打开观看统计'),
      ),
    );
  }

  Widget _miniStat(String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              color: LuColors.ink(context),
            ),
          ),
          const SizedBox(height: 3),
          Text(label, style: LuText.count(context)),
        ],
      ),
    );
  }
}
