import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import 'package:XL/bean/card/network_img_layer.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/search/search_config.dart';
import 'package:XL/modules/search/search_history_module.dart';
import 'package:XL/pages/search/search_controller.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';

/// v2 搜索页。
///
/// 形态照 CapyPlayer 的 SearchScreen：一个玻璃搜索框贴在顶部，下面按
/// 「历史 → 热搜 → 结果」的顺序往下长。搜索逻辑直接复用
/// [SearchPageController]，不重写请求层 —— 换的只是皮。
class LuV2SearchPage extends StatefulWidget {
  const LuV2SearchPage({super.key, required this.controller});

  /// 由路由的 `provide` 注入。控制器要两个仓库，页面自己 new 会拿不到
  /// 作用域里的单例。
  final SearchPageController controller;

  @override
  State<LuV2SearchPage> createState() => _LuV2SearchPageState();
}

class _LuV2SearchPageState extends State<LuV2SearchPage> {
  SearchPageController get _controller => widget.controller;
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller.loadSearchHistories();
    _controller.loadHotRanking();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit(String raw) async {
    final String q = raw.trim();
    if (q.isEmpty) return;
    _focus.unfocus();
    await _controller.searchBangumi(q);
  }

  @override
  Widget build(BuildContext context) {
    final double top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Observer(
        builder: (_) {
          return CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    LuGlassTokens.pageH,
                    top + LuGlassTokens.s4,
                    LuGlassTokens.pageH,
                    LuGlassTokens.s16,
                  ),
                  child: Row(
                    children: [
                      LuGlassKit.iconButton(
                        context: context,
                        icon: Icons.chevron_left_rounded,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: LuGlassTokens.s10),
                      Expanded(child: _searchField(context)),
                    ],
                  ),
                ),
              ),
              if (_controller.bangumiList.isEmpty) ..._discoverySlivers(),
              if (_controller.bangumiList.isNotEmpty) ..._resultSlivers(),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: LuGlassTokens.pageBottom +
                      MediaQuery.paddingOf(context).bottom,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    return LuGlassKit.card(
      context: context,
      radius: LuGlassTokens.rField + 8,
      padding: const EdgeInsets.symmetric(horizontal: LuGlassTokens.s12),
      child: SizedBox(
        height: LuGlassTokens.fieldHeight,
        child: Row(
          children: [
            Icon(
              Icons.search_rounded,
              size: 19,
              color: LuGlassTokens.ink3(context),
            ),
            const SizedBox(width: LuGlassTokens.s8),
            Expanded(
              child: TextField(
                controller: _text,
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                onSubmitted: _submit,
                style: TextStyle(
                  fontSize: LuGlassTokens.fRow,
                  color: LuGlassTokens.ink(context),
                ),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: _controller.defaultKeyword.isEmpty
                      ? '搜索番剧'
                      : _controller.defaultKeyword,
                  hintStyle: TextStyle(
                    fontSize: LuGlassTokens.fRow,
                    color: LuGlassTokens.ink3(context),
                  ),
                ),
              ),
            ),
            if (_controller.isLoading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (_text.text.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _text.clear();
                  setState(() {});
                },
                child: Icon(
                  Icons.cancel_rounded,
                  size: 17,
                  color: LuGlassTokens.ink3(context),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ── 发现态 ───────────────────────────────────────────────────────────

  List<Widget> _discoverySlivers() {
    final List<Widget> out = <Widget>[];

    if (_controller.searchHistories.isNotEmpty) {
      out.add(
        _sliverSection(
          header: '最近搜索',
          child: Wrap(
            spacing: LuGlassTokens.s8,
            runSpacing: LuGlassTokens.s8,
            children: [
              for (final SearchHistory h in _controller.searchHistories)
                _HistoryChip(
                  label: h.keyword,
                  onTap: () {
                    _text.text = h.keyword;
                    _submit(h.keyword);
                  },
                ),
            ],
          ),
        ),
      );
    }

    if (_controller.hotSearchItems.isNotEmpty) {
      out.add(
        _sliverSection(
          header: '热门',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final HotSearchItem h in _controller.hotSearchItems)
                LuGlassKit.row(
                  context: context,
                  title: h.title,
                  value: '${h.rank}',
                  showChevron: false,
                  onTap: () {
                    _text.text = h.title;
                    _submit(h.title);
                  },
                ),
            ],
          ),
        ),
      );
    }

    if (_controller.recommendations.isNotEmpty) {
      out.add(
        _sliverSection(
          header: '为你推荐',
          child: _posterStrip(_controller.recommendations),
        ),
      );
    }

    if (_controller.latestAired.isNotEmpty) {
      out.add(
        _sliverSection(
          header: '最新上线',
          child: _posterStrip(_controller.latestAired),
        ),
      );
    }

    if (out.isEmpty && !_controller.isLoadingDiscovery) {
      out.add(
        _sliverSection(
          header: null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: LuGlassTokens.s24),
            child: Center(
              child: Text(
                '输入关键词开始搜索',
                style: TextStyle(
                  fontSize: LuGlassTokens.fFoot,
                  color: LuGlassTokens.ink3(context),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return out;
  }

  Widget _posterStrip(List<BangumiItem> items) {
    return SizedBox(
      height: 196,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        itemCount: items.length,
        separatorBuilder: (BuildContext _, int _) => const SizedBox(width: LuGlassTokens.s10),
        itemBuilder: (BuildContext context, int i) => _MiniPoster(
          item: items[i],
          onTap: () => _openInfo(items[i]),
        ),
      ),
    );
  }

  // ── 结果态 ───────────────────────────────────────────────────────────

  List<Widget> _resultSlivers() {
    final bool hideWatched =
        GStorage.getSetting<bool>(SettingsKeys.showRating);
    return <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            LuGlassTokens.pageH,
            0,
            LuGlassTokens.pageH,
            LuGlassTokens.s12,
          ),
          child: Row(
            children: [
              Text(
                '${_controller.bangumiList.length} 个结果',
                style: TextStyle(
                  fontSize: LuGlassTokens.fFoot,
                  fontWeight: FontWeight.w600,
                  color: LuGlassTokens.ink2(context),
                ),
              ),
              const Spacer(),
              if (hideWatched)
                Text(
                  '已过滤看过',
                  style: TextStyle(
                    fontSize: LuGlassTokens.fCaption,
                    color: LuGlassTokens.ink3(context),
                  ),
                ),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: LuGlassTokens.pageH),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: LuGlassTokens.s14,
            crossAxisSpacing: LuGlassTokens.s10,
            childAspectRatio: 0.58,
          ),
          delegate: SliverChildBuilderDelegate(
            (BuildContext context, int i) => _GridPoster(
              item: _controller.bangumiList[i],
              onTap: () => _openInfo(_controller.bangumiList[i]),
            ),
            childCount: _controller.bangumiList.length,
          ),
        ),
      ),
    ];
  }

  Widget _sliverSection({required String? header, required Widget child}) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LuGlassTokens.pageH,
          0,
          LuGlassTokens.pageH,
          LuGlassTokens.s20,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (header != null) ...[
              Text(
                header,
                style: TextStyle(
                  fontSize: LuGlassTokens.fFoot,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: LuGlassTokens.ink3(context),
                ),
              ),
              const SizedBox(height: LuGlassTokens.s8),
            ],
            child,
          ],
        ),
      ),
    );
  }

  void _openInfo(BangumiItem item) {
    context.pushNamed('/info/', arguments: item);
  }
}

// ── 小组件 ───────────────────────────────────────────────────────────────

class _HistoryChip extends StatelessWidget {
  const _HistoryChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: LuGlassKit.card(
        context: context,
        radius: LuGlassTokens.rChip + 6,
        padding: const EdgeInsets.symmetric(
          horizontal: LuGlassTokens.s12,
          vertical: LuGlassTokens.s6,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: LuGlassTokens.fFoot,
            color: LuGlassTokens.ink2(context),
          ),
        ),
      ),
    );
  }
}

class _MiniPoster extends StatelessWidget {
  const _MiniPoster({required this.item, required this.onTap});

  final BangumiItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 104,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(LuGlassTokens.rCard - 4),
              child: SizedBox(
                width: 104,
                height: 146,
                child: _cover(item),
              ),
            ),
            const SizedBox(height: LuGlassTokens.s6),
            Text(
              _title(item),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LuGlassTokens.fCaption,
                height: 1.25,
                color: LuGlassTokens.ink(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridPoster extends StatelessWidget {
  const _GridPoster({required this.item, required this.onTap});

  final BangumiItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(LuGlassTokens.rCard - 4),
                    child: _cover(item),
                  ),
                ),
                if (item.ratingScore > 0)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        borderRadius:
                            BorderRadius.circular(LuGlassTokens.rChip - 2),
                        color: Colors.black.withValues(alpha: 0.55),
                      ),
                      child: Text(
                        item.ratingScore.toStringAsFixed(1),
                        style: const TextStyle(
                          fontSize: LuGlassTokens.fMicro,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFFFD54A),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: LuGlassTokens.s6),
          Text(
            _title(item),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: LuGlassTokens.fFoot,
              fontWeight: FontWeight.w600,
              height: 1.2,
              color: LuGlassTokens.ink(context),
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
