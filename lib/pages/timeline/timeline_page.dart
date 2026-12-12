import 'package:XL/bean/widget/snapshot_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';

import 'package:XL/bean/appbar/sys_app_bar.dart';
import 'package:XL/bean/card/bangumi_timeline_card.dart';
import 'package:XL/bean/card/network_img_layer.dart';
import 'package:XL/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:XL/bean/dialog/material_bottom_sheet.dart';
import 'package:XL/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:XL/bean/widget/content_section.dart';
import 'package:XL/bean/widget/empty_state_widget.dart';
import 'package:XL/bean/widget/pressable.dart';
import 'package:XL/bean/widget/skeleton_card.dart';
import 'package:XL/bean/widget/state_presentation.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/pages/timeline/timeline_controller.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/utils/anime_season.dart';
import 'package:XL/utils/immersive_theme.dart';
import 'package:XL/utils/scroll_behavior.dart';
import 'package:XL/bean/widget/clay_neu.dart';

part 'timeline_options.dart';
part 'timeline_week_board.dart';
part 'timeline_week_selector.dart';

class TimelinePage extends StatefulWidget {
  const TimelinePage({
    super.key,
    required this.controller,
  });

  final TimelineController controller;

  @override
  State<TimelinePage> createState() => _TimelinePageState();
}

class _TimelinePageState extends State<TimelinePage> {
  TimelineController get _controller => widget.controller;
  late final bool _showRating;

  @override
  void initState() {
    super.initState();
    _showRating = GStorage.getSetting(SettingsKeys.showRating);
    if (_controller.bangumiCalendar.isEmpty) {
      _controller.loadSeason(_controller.selectedDate);
    }
  }

  String _seasonLabel(DateTime date) {
    return '${date.year}年${getSeasonStringByMonth(date.month)}季';
  }

  void _showSeasonBottomSheet(BuildContext context) {
    final now = DateTime.now();
    final years = List.generate(20, (i) => now.year - i);
    showAdaptiveBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      maxHeightFactor: .86,
      builder: (context) => Column(
        children: [
          MaterialBottomSheetHeader(
            title: '放送季度',
            description: '正在查看 ${_seasonLabel(_controller.selectedDate)}',
            onClose: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: ListView.separated(
              padding: materialBottomSheetContentPadding,
              itemCount: years.length,
              separatorBuilder: (_, __) => const SizedBox(height: 24),
              itemBuilder: (context, index) {
                final year = years[index];
                return ContentSection(
                  title: '$year',
                  padding: const EdgeInsets.all(8),
                  child: LayoutBuilder(builder: (context, constraints) {
                    final columns =
                        MediaQuery.textScalerOf(context).scale(14) > 21 ? 2 : 4;
                    return Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final month in [1, 4, 7, 10])
                          SizedBox(
                            width: (constraints.maxWidth - 4 * (columns - 1)) /
                                columns,
                            child: _seasonButton(
                                context, DateTime(year, month), now),
                          ),
                      ],
                    );
                  }),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _seasonButton(BuildContext context, DateTime date, DateTime now) {
    final selected = isSameSeason(_controller.selectedDate, date);
    final colors = Theme.of(context).colorScheme;
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        backgroundColor:
            selected ? colors.secondaryContainer : Colors.transparent,
        foregroundColor:
            selected ? colors.onSecondaryContainer : colors.onSurface,
      ),
      onPressed: !date.isAfter(now)
          ? () {
              Navigator.of(context).pop();
              _controller.loadSeason(date);
            }
          : null,
      child: Text('${getSeasonStringByMonth(date.month)}季'),
    );
  }

  void _showOptions() {
    showAdaptiveBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      maxHeightFactor: .8,
      compactLandscapeMaxHeightFactor: 1,
      builder: (_) => _TimelineOptionsSheet(controller: _controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 7,
      initialIndex: DateTime.now().weekday - 1,
      animationDuration:
          MediaQuery.disableAnimationsOf(context) ? Duration.zero : null,
      child: _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      final narrowPortrait = constraints.maxWidth < 600 &&
          constraints.maxHeight > constraints.maxWidth;
      final sidePadding = constraints.maxWidth < 600 ? 16.0 : 24.0;
      final contentWidth =
          (constraints.maxWidth - sidePadding * 2).clamp(0.0, 1280.0);
      final inset = (constraints.maxWidth - contentWidth) / 2;
      // 桌面端卡片可以窄一点，一排塞得下更多番剧。
      final bool desktop = isDesktopWideLayout(context);
      final minCardWidth = desktop
          ? 300.0
          : (scaler.scale(16) > 24 ? 440.0 : 340.0);
      final columns = ((contentWidth + 12) / (minCardWidth + 12))
          .floor()
          .clamp(1, desktop ? 4 : 3);
      // 一周七列要求每列至少 ~150 宽（缩略图 40 + 文字 90 + 内边距），
      // 加六道 12 的间隔，1170 以下挤成一条条竖线，还不如原来的一天一页。
      final bool boardMode = desktop && contentWidth >= 1180;
      return Observer(builder: (context) {
        final loading = _controller.isLoading;
        final failed = _controller.isTimeOut;
        final watchingIds = _controller.loadWatchingBangumiIds();
        final calendar = _controller.filterCalendar(watchingIds);
        final today = DateTime.now();
        final currentSeason = isSameSeason(_controller.selectedDate, today);
        final seasonHeader = narrowPortrait
            ? null
            : _buildSeasonHeader(context,
                loading: loading, compact: constraints.maxHeight < 500);
        final weekHeight = _TimelineWeekSelector.heightFor(scaler) + 16;
        final weekSelector = Padding(
          padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
          child: _TimelineWeekSelector(
            counts: calendar.map((day) => day.length).toList(),
            todayIndex: currentSeason ? today.weekday - 1 : null,
            isLoading: loading || failed,
          ),
        );
        final appBar = SysAppBar(
          needTopOffset: false,
          toolbarHeight: 72,
          title: narrowPortrait
              ? _buildSeasonPicker(context, loading: loading, inAppBar: true)
              : Text(
                  '时间表',
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: _TimelineOptionsButton(
                availableWidth: constraints.maxWidth,
                sort: _controller.sort,
                filterCount: _controller.activeFilterCount,
                onPressed: _showOptions,
              ),
            ),
          ],
        );
        return Scaffold(
          backgroundColor: LuColors.page(context),
          appBar: appBar,
          body: RefreshIndicator(
            onRefresh: () => _controller.loadSeason(_controller.selectedDate),
            child: SafeArea(
            top: false,
            child: Column(
              children: [
                if (_controller.calendarStale &&
                    _controller.calendarSnapshotAt != null)
                  SnapshotBanner(
                    savedAt: _controller.calendarSnapshotAt!,
                    refreshing: loading,
                    onRetry: () =>
                        _controller.loadSeason(_controller.selectedDate),
                  ),
                Expanded(
                  child: boardMode
                ? _TimelineWeekBoard(
                    calendar: calendar,
                    watchingIds: watchingIds,
                    showRating: _showRating,
                    loading: loading && calendar.every((day) => day.isEmpty),
                    failed: failed,
                    inset: inset,
                    compact: constraints.maxHeight < 620,
                    header: seasonHeader,
                    todayIndex: currentSeason ? today.weekday - 1 : null,
                    onRetry: () =>
                        _controller.loadSeason(_controller.selectedDate),
                  )
                : LayoutBuilder(
                builder: (context, viewport) => NestedScrollView(
                      // Keep the outer viewport clamped and unstretched so tabs stay fixed.
                      physics: kazumiScrollPhysics,
                      scrollBehavior: ScrollConfiguration.of(context).copyWith(
                        overscroll: false,
                        scrollbars: false,
                      ),
                      headerSliverBuilder: (context, innerBoxIsScrolled) => [
                        if (seasonHeader != null)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(inset, 8, inset, 20),
                              child: seasonHeader,
                            ),
                          ),
                        SliverOverlapAbsorber(
                          handle:
                              NestedScrollView.sliverOverlapAbsorberHandleFor(
                                  context),
                          sliver: SliverPersistentHeader(
                            pinned: true,
                            delegate: _WeekHeaderDelegate(
                              height: weekHeight,
                              // 必须和页面 Scaffold 用同一个底色，否则钉住
                              // 的头部会横切出一条色带，把周选择器的圆角糊掉。
                              color: LuColors.page(context),
                              child: weekSelector,
                            ),
                          ),
                        ),
                      ],
                      body: loading && calendar.every((day) => day.isEmpty)
                          ? _buildLoading(
                              viewport.maxHeight,
                              weekHeight,
                              columns: columns,
                              inset: inset,
                              compact: narrowPortrait,
                            )
                          : failed
                              ? _TimelineScrollView(
                                  slivers: [
                                    SliverPadding(
                                      padding: const EdgeInsets.all(24),
                                      sliver: SliverToBoxAdapter(
                                        child: BangumiMirrorErrorWidget(
                                          onRetry: () => _controller.loadSeason(
                                              _controller.selectedDate),
                                          onSettingsReturned: () {
                                            if (mounted) setState(() {});
                                          },
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : TabBarView(
                                  children: [
                                    for (var day = 0; day < 7; day++)
                                      _buildDay(
                                        context,
                                        day: day,
                                        items: calendar[day],
                                        watchingIds: watchingIds,
                                        columns: columns,
                                        inset: inset,
                                        compact: narrowPortrait,
                                      ),
                                  ],
                                ),
                    )),
                ),
              ],
            ),
            ),
          ),
        );
      });
    });
  }

  Widget _buildLoading(
    double viewportHeight,
    double overlapHeight, {
    required int columns,
    required double inset,
    required bool compact,
  }) {
    final cardHeight = BangumiTimelineCard.heightFor(
      MediaQuery.textScalerOf(context),
      compact: compact,
    );
    // 骨架铺满首屏：加载完就原地换成真卡片，网格不会重排。
    return _TimelineScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: cardHeight,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) =>
                  BangumiRowSkeleton(compact: compact),
              childCount: columns * 3,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSeasonPicker(BuildContext context,
      {required bool loading, bool compact = false, bool inAppBar = false}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = _seasonLabel(_controller.selectedDate);
    final style = inAppBar
        ? theme.textTheme.titleMedium
        : compact || MediaQuery.textScalerOf(context).scale(16) > 24
            ? theme.textTheme.titleLarge
            : theme.textTheme.headlineMedium;
    return Semantics(
      label: '切换放送季度，$label',
      button: true,
      enabled: !loading,
      onTap: loading ? null : () => _showSeasonBottomSheet(context),
      excludeSemantics: true,
      child: Tooltip(
        message: '切换放送季度',
        child: InkWell(
          onTap: loading ? null : () => _showSeasonBottomSheet(context),
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(label,
                      maxLines: inAppBar ? 1 : null,
                      overflow: inAppBar ? TextOverflow.ellipsis : null,
                      style: style?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w700)),
                ),
                SizedBox(width: inAppBar ? 4 : 12),
                if (inAppBar)
                  const Icon(Icons.expand_more_rounded, size: 20)
                else
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: colors.secondaryContainer,
                    foregroundColor: colors.onSecondaryContainer,
                    child: const Icon(Icons.expand_more_rounded, size: 24),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSeasonHeader(BuildContext context,
      {required bool loading, required bool compact}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final date = _controller.selectedDate;
    final startMonth = ((date.month - 1) ~/ 3) * 3 + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSeasonPicker(context, loading: loading, compact: compact),
        if (!compact)
          Text(
            loading ? '正在加载放送时间表…' : '$startMonth — ${startMonth + 2} 月 · 每周放送',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
      ],
    );
  }

  Widget _buildDay(
    BuildContext context, {
    required int day,
    required List<BangumiItem> items,
    required Set<int> watchingIds,
    required int columns,
    required double inset,
    required bool compact,
  }) {
    final cardHeight = BangumiTimelineCard.heightFor(
        MediaQuery.textScalerOf(context),
        compact: compact);
    final rawCalendar = _controller.bangumiCalendar;
    final filteredOut = day < rawCalendar.length && rawCalendar[day].isNotEmpty;
    return _TimelineScrollView(
      key: PageStorageKey('timeline-day-$day'),
      slivers: [
        if (items.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: GeneralEmptyState(
                icon: filteredOut
                    ? Icons.filter_alt_off_rounded
                    : Icons.event_available_rounded,
                title: filteredOut ? '没有符合筛选的番剧' : '这一天暂无放送',
                actions: [
                  if (filteredOut)
                    StateActionButton.tonal(
                      onPressed: _controller.clearFilters,
                      text: '清除筛选',
                    ),
                ],
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                mainAxisExtent: cardHeight,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final item = items[index];
                  return BangumiTimelineCard(
                    key: ValueKey(item.id),
                    bangumiItem: item,
                    compact: compact,
                    showRating: _showRating,
                    isWatching: watchingIds.contains(item.id),
                    onTap: () => context.pushNamed('/info/', arguments: item),
                  );
                },
                childCount: items.length,
              ),
            ),
          ),
      ],
    );
  }
}

class _TimelineScrollView extends StatelessWidget {
  const _TimelineScrollView({super.key, required this.slivers});

  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverOverlapInjector(
          handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
        ),
        ...slivers,
        SliverToBoxAdapter(
          child: SizedBox(height: immersiveTabBarInset(context)),
        ),
      ],
    );
  }
}

class _WeekHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _WeekHeaderDelegate({
    required this.height,
    required this.color,
    required this.child,
  });

  final double height;
  final Color color;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
          BuildContext context, double shrinkOffset, bool overlapsContent) =>
      ColoredBox(color: color, child: child);

  @override
  bool shouldRebuild(covariant _WeekHeaderDelegate oldDelegate) =>
      oldDelegate.height != height ||
      oldDelegate.color != color ||
      oldDelegate.child != child;
}
