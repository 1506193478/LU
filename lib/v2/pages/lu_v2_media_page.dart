import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/card/network_img_layer.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/collect/collect_module.dart';
import 'package:XL/pages/collect/collect_controller.dart';
import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/v2/lu_v2_shell.dart';

/// v2 媒体库页。
///
/// 形态照 CapyPlayer 的 Media 页（App Store 截图第三张）：
/// 三列海报网格 + 顶栏（标题 / 搜索 / 菜单）+ 玻璃下拉排序菜单。
///
/// 数据用的是 LU 自己的追番库（[CollectController]），不是 CapyPlayer 的
/// 媒体服务器列表 —— UI 照搬，内容还是 LU 的东西。
class LuV2MediaPage extends StatefulWidget {
  const LuV2MediaPage({super.key});

  @override
  State<LuV2MediaPage> createState() => _LuV2MediaPageState();
}

class _LuV2MediaPageState extends State<LuV2MediaPage> {
  /// 0 = 网格，1 = 列表
  int _displayMode = 0;

  /// 排序：0 最近加入，1 名称，2 评分
  int _sortBy = 0;

  /// 筛选：0 全部，1 在看，2 想看，3 看过
  int _filter = 0;

  @override
  Widget build(BuildContext context) {
    final CollectController controller = inject<CollectController>();
    return LuV2PageScaffold(
      title: '媒体库',
      actions: [
        LuV2GlassAction(
          icon: Icons.search_rounded,
          onTap: () => context.pushNamed('/v2/search'),
          tooltip: '搜索',
        ),
        LuV2GlassAction(
          icon: Icons.tune_rounded,
          onTap: () => _showSortMenu(context),
          tooltip: '排序与显示',
        ),
      ],
      header: LuGlassKit.segmented(
        context: context,
        segments: const ['全部', '在看', '想看', '看过'],
        selectedIndex: _filter,
        onSelected: (i) => setState(() => _filter = i),
      ),
      slivers: [
        SliverToBoxAdapter(
          child: Observer(
            builder: (context) {
              final List<CollectedBangumi> items = _visible(controller);
              if (items.isEmpty) {
                return const _V2EmptyState(
                  icon: Icons.movie_filter_outlined,
                  title: '还没有收藏',
                  hint: '在番剧详情页点「追番」，这里就会出现。',
                );
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(
                  LuGlassTokens.pageH,
                  LuGlassTokens.s14,
                  LuGlassTokens.pageH,
                  0,
                ),
                child: _displayMode == 0
                    ? _buildGrid(items)
                    : _buildList(items),
              );
            },
          ),
        ),
      ],
    );
  }

  List<CollectedBangumi> _visible(CollectController c) {
    final List<CollectedBangumi> all = c.collectibles.toList();
    final List<CollectedBangumi> filtered = _filter == 0
        ? all
        : all.where((CollectedBangumi e) => e.type == _filter).toList();
    switch (_sortBy) {
      case 1:
        filtered.sort(
          (a, b) => _title(a.bangumiItem).compareTo(_title(b.bangumiItem)),
        );
      case 2:
        filtered.sort((a, b) {
          final double ra = a.bangumiItem.ratingScore;
          final double rb = b.bangumiItem.ratingScore;
          return rb.compareTo(ra);
        });
      default:
        filtered.sort((a, b) => b.time.compareTo(a.time));
    }
    return filtered;
  }

  Widget _buildGrid(List<CollectedBangumi> items) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 12,
        mainAxisSpacing: 16,
        childAspectRatio: 0.56,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => _V2PosterTile(item: items[i]),
    );
  }

  Widget _buildList(List<CollectedBangumi> items) {
    return Column(
      children: [
        for (final CollectedBangumi item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: LuGlassTokens.s10),
            child: LuGlassKit.card(
              context: context,
              radius: LuGlassTokens.rButton,
              padding: const EdgeInsets.all(LuGlassTokens.s8),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SizedBox(
                      width: 46,
                      height: 62,
                      child: _cover(item.bangumiItem),
                    ),
                  ),
                  const SizedBox(width: LuGlassTokens.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _title(item.bangumiItem),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: LuGlassTokens.fRow,
                            fontWeight: FontWeight.w600,
                            color: LuGlassTokens.ink(context),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${_typeLabel(item.type)} · ${_dateLabel(item.time)}',
                          style: TextStyle(
                            fontSize: LuGlassTokens.fCaption,
                            color: LuGlassTokens.ink3(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showSortMenu(BuildContext context) async {
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    final OverlayState overlay = Overlay.of(context);
    final RenderBox overlayBox =
        overlay.context.findRenderObject() as RenderBox;
    final Offset origin = box == null
        ? Offset(overlayBox.size.width - 240, 100)
        : box.localToGlobal(Offset.zero, ancestor: overlayBox);

    await showMenu<int>(
      context: context,
      position: RelativeRect.fromLTRB(
        origin.dx - 180,
        origin.dy + 8,
        overlayBox.size.width - origin.dx - 40,
        0,
      ),
      color: Colors.transparent,
      elevation: 0,
      items: [
        PopupMenuItem<int>(
          enabled: false,
          padding: EdgeInsets.zero,
          child: _SortPanel(
            sortBy: _sortBy,
            displayMode: _displayMode,
            onSort: (v) => setState(() => _sortBy = v),
            onDisplay: (v) => setState(() => _displayMode = v),
          ),
        ),
      ],
    );
  }
}

/// 玻璃下拉面板：排序 + 显示模式。
///
/// 形态照 CapyPlayer 那张（第三张截图右侧）：分组小标题 + 每行右侧一个勾。
class _SortPanel extends StatelessWidget {
  const _SortPanel({
    required this.sortBy,
    required this.displayMode,
    required this.onSort,
    required this.onDisplay,
  });

  final int sortBy;
  final int displayMode;
  final ValueChanged<int> onSort;
  final ValueChanged<int> onDisplay;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: LuGlassKit.card(
        context: context,
        radius: LuGlassTokens.rButton,
        padding: const EdgeInsets.symmetric(vertical: LuGlassTokens.s6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _label(context, '排序'),
            _item(context, '最近加入', 0, sortBy, onSort),
            _item(context, '名称', 1, sortBy, onSort),
            _item(context, '评分', 2, sortBy, onSort),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: LuGlassTokens.s6),
              child: Divider(
                height: 0.5,
                thickness: 0.5,
                color: LuGlassTokens.hair(context),
              ),
            ),
            _label(context, '显示'),
            _item(
              context,
              '网格',
              0,
              displayMode,
              onDisplay,
              icon: Icons.grid_view_rounded,
            ),
            _item(
              context,
              '列表',
              1,
              displayMode,
              onDisplay,
              icon: Icons.view_list_rounded,
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(
          LuGlassTokens.s14,
          LuGlassTokens.s6,
          LuGlassTokens.s14,
          LuGlassTokens.s4,
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: LuGlassTokens.fCaption,
            fontWeight: FontWeight.w600,
            color: LuGlassTokens.ink3(context),
          ),
        ),
      );

  Widget _item(
    BuildContext context,
    String text,
    int value,
    int current,
    ValueChanged<int> onTap, {
    IconData? icon,
  }) {
    final bool on = value == current;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(value),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: LuGlassTokens.s14),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: LuGlassTokens.ink2(context)),
              const SizedBox(width: LuGlassTokens.s8),
            ],
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: LuGlassTokens.fFoot,
                  color: LuGlassTokens.ink(context),
                ),
              ),
            ),
            if (on)
              const Icon(
                Icons.check_rounded,
                size: 16,
                color: LuGlassTokens.blue,
              ),
          ],
        ),
      ),
    );
  }
}

/// 网格里的一个海报位。
class _V2PosterTile extends StatelessWidget {
  const _V2PosterTile({required this.item});

  final CollectedBangumi item;

  @override
  Widget build(BuildContext context) {
    final String title = _title(item.bangumiItem);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.pushNamed(
        '/info/',
        arguments: item.bangumiItem,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(LuGlassTokens.rButton),
                  child: _cover(item.bangumiItem),
                ),
                // 顶部一层极淡的玻璃压边：让海报和玻璃底有个过渡，
                // 不然纯图块贴在玻璃背景上会显得"浮"。
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius:
                            BorderRadius.circular(LuGlassTokens.rButton),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 0.6,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: LuGlassTokens.s6),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: LuGlassTokens.fFoot,
              fontWeight: FontWeight.w600,
              color: LuGlassTokens.ink(context),
            ),
          ),
          const SizedBox(height: 1),
          Text(
            _typeLabel(item.type),
            maxLines: 1,
            style: TextStyle(
              fontSize: LuGlassTokens.fMicro + 0.5,
              color: LuGlassTokens.ink3(context),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _cover(BangumiItem item) {
  final String? url = item.images['large'] ?? item.images['common'];
  if (url == null || url.isEmpty) {
    return const ColoredBox(
      color: Color(0xFF2A2A32),
      child: Icon(Icons.broken_image_outlined, size: 20, color: Colors.white24),
    );
  }
  return NetworkImgLayer(
    src: url,
    width: double.infinity,
    height: double.infinity,
  );
}

String _title(BangumiItem item) =>
    item.nameCn.isNotEmpty ? item.nameCn : item.name;

String _typeLabel(int type) {
  switch (type) {
    case 1:
      return '在看';
    case 2:
      return '想看';
    case 3:
      return '搁置';
    case 4:
      return '看过';
    case 5:
      return '抛弃';
    default:
      return '未分类';
  }
}

String _dateLabel(DateTime time) {
  final Duration diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (diff.inDays < 1) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')}';
}

class _V2EmptyState extends StatelessWidget {
  const _V2EmptyState({
    required this.icon,
    required this.title,
    required this.hint,
  });

  final IconData icon;
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: LuGlassTokens.pageH,
        vertical: 80,
      ),
      child: Column(
        children: [
          Icon(icon, size: 40, color: LuGlassTokens.ink3(context)),
          const SizedBox(height: LuGlassTokens.s14),
          Text(
            title,
            style: TextStyle(
              fontSize: LuGlassTokens.fSubtitle,
              fontWeight: FontWeight.w600,
              color: LuGlassTokens.ink2(context),
            ),
          ),
          const SizedBox(height: LuGlassTokens.s6),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: LuGlassTokens.fFoot,
              height: 1.5,
              color: LuGlassTokens.ink3(context),
            ),
          ),
        ],
      ),
    );
  }
}
