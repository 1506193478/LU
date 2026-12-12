import 'package:flutter/material.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/discover/tmdb_detail_page.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/request/clients/tmdb_client.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/services/discover/watchlist_store.dart';

/// TMDB 发现页：今日趋势 / 热门电影 / 热门剧集 / 为你推荐
/// 四个模块可排序、可隐藏；顶部筛选（地区/类型/年份/评分）
/// 一旦启用就切到筛选结果网格。库内已有的片子贴「已在库」。
///
/// 入口在「我的」与 Emby 设置枢纽，不动 Emby 首页
/// （首页另有同事在改，避免同文件冲突）。
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key});

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  TmdbDiscoverFilter _filter = const TmdbDiscoverFilter();
  List<TmdbGenre> _movieGenres = const [];
  List<TmdbGenre> _tvGenres = const [];

  final Map<String, Future<List<TmdbItem>>> _moduleFutures = {};
  Future<List<TmdbItem>>? _filterFuture;
  Future<List<TmdbItem>>? _searchFuture;
  int _refreshTick = 0;

  bool get _filtering => !_filter.isEmpty;
  bool get _searching => _query.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    DiscoverModulePrefs.revision.addListener(_onPrefsChanged);
    _bootstrap();
  }

  @override
  void dispose() {
    DiscoverModulePrefs.revision.removeListener(_onPrefsChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _bootstrap() async {
    // 库索引与类型表并行拉；失败都不挡浏览（徽标/筛选降级）。
    await LibraryMatcher.instance.ensureLoaded();
    if (mounted) setState(() {});
    if (!TmdbClient.instance.isConfigured) return;
    try {
      final results = await Future.wait([
        TmdbClient.instance.genres(TmdbMediaType.movie),
        TmdbClient.instance.genres(TmdbMediaType.tv),
      ]);
      if (!mounted) return;
      setState(() {
        _movieGenres = results[0];
        _tvGenres = results[1];
      });
    } catch (_) {
      // 类型表拉不到时筛选行只剩地区/年份/评分，照常可用。
    }
  }

  Future<List<TmdbItem>> _moduleFuture(String module) {
    return _moduleFutures.putIfAbsent(module, () {
      final client = TmdbClient.instance;
      final force = _refreshTick > 0;
      return switch (module) {
        'trending' => client.trending(forceRefresh: force),
        'popularMovie' =>
          client.popular(TmdbMediaType.movie, forceRefresh: force),
        'popularTv' => client.popular(TmdbMediaType.tv, forceRefresh: force),
        'forYou' => _forYou(force),
        _ => Future.value(const <TmdbItem>[]),
      };
    });
  }

  Future<List<TmdbItem>> _forYou(bool force) async {
    await LibraryMatcher.instance.ensureLoaded();
    final matcher = LibraryMatcher.instance;
    final movieIds = matcher.tmdbGenreIdsForLibrary(TmdbMediaType.movie);
    final tvIds = matcher.tmdbGenreIdsForLibrary(TmdbMediaType.tv);
    final results = await Future.wait([
      TmdbClient.instance.discoverByGenres(TmdbMediaType.movie, movieIds,
          forceRefresh: force),
      TmdbClient.instance
          .discoverByGenres(TmdbMediaType.tv, tvIds, forceRefresh: force),
    ]);
    // 库里已有的不算「推荐发现」，滤掉；两类交错排。
    final merged = <TmdbItem>[];
    final seen = <String>{};
    for (var i = 0; i < 20; i++) {
      for (final list in results) {
        if (i >= list.length) continue;
        final item = list[i];
        if (!seen.add(item.key)) continue;
        if (matcher.isInLibrary(item)) continue;
        merged.add(item);
      }
    }
    return merged;
  }

  void _applyFilter(TmdbDiscoverFilter filter) {
    setState(() {
      _filter = filter;
      _filterFuture = _filtering
          ? TmdbClient.instance.discover(filter)
          : null;
    });
  }

  void _runSearch(String value) {
    setState(() {
      _query = value;
      _searchFuture = _searching
          ? TmdbClient.instance.search(value)
          : null;
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _refreshTick++;
      _moduleFutures.clear();
      if (_filtering) {
        _filterFuture =
            TmdbClient.instance.discover(_filter, forceRefresh: true);
      }
    });
    await LibraryMatcher.instance.ensureLoaded(force: true);
    if (mounted) setState(() {});
  }

  void _openDetail(TmdbItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TmdbDetailPage(item: item)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final configured = TmdbClient.instance.isConfigured;
    return Scaffold(
      backgroundColor: PvColors.page(context),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PvPageHead(
              title: '发现',
              topPadding: 10,
              actions: [
                PvIconBtn(
                  icon: Icons.tune_rounded,
                  tooltip: '模块排序与显隐',
                  onTap: _showModuleEditor,
                ),
              ],
            ),
            if (!configured)
              Expanded(
                child: SingleChildScrollView(
                  child: TmdbSetupPrompt(
                    onConfigured: () {
                      setState(() {
                        _moduleFutures.clear();
                      });
                      _bootstrap();
                    },
                  ),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _runSearch,
                  onChanged: (value) {
                    if (value.trim().isEmpty && _searching) _runSearch('');
                  },
                  decoration: InputDecoration(
                    hintText: '搜索电影 / 剧集',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: _searching
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              _runSearch('');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: PvColors.searchFill(context),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                  ),
                ),
              ),
              if (!_searching) _filterBar(),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _refresh,
                  child: _searching
                      ? _grid(_searchFuture!, emptyText: '没有找到相关内容')
                      : _filtering
                          ? _grid(_filterFuture!, emptyText: '这个筛选下没有内容')
                          : _modules(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------- 筛选

  Widget _filterBar() {
    final genres =
        _filter.mediaType == TmdbMediaType.movie ? _movieGenres : _tvGenres;
    final years = [
      for (var y = DateTime.now().year; y >= DateTime.now().year - 9; y--) y,
    ];
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          // 横滑列表里分段控件必须给固定宽，否则内部 Expanded 无界。
          SizedBox(
            width: 148,
            child: LuAdaptiveSegmented(
              labels: const ['电影', '剧集'],
              selectedIndex:
                  _filter.mediaType == TmdbMediaType.movie ? 0 : 1,
              height: 34,
              onSelect: (index) => _applyFilter(_filter.copyWith(
                mediaType:
                    index == 0 ? TmdbMediaType.movie : TmdbMediaType.tv,
                clearGenreId: true,
              )),
            ),
          ),
          const SizedBox(width: 10),
          for (final (code, label) in const [
            ('CN', '内地'),
            ('HK', '香港'),
            ('TW', '台湾'),
            ('US', '美国'),
            ('JP', '日本'),
            ('KR', '韩国'),
            ('GB', '英国'),
          ]) ...[
            LuAdaptiveChip(
              label: label,
              selected: _filter.originCountry == code,
              onTap: () => _applyFilter(_filter.originCountry == code
                  ? _filter.copyWith(clearOriginCountry: true)
                  : _filter.copyWith(originCountry: code)),
            ),
            const SizedBox(width: 8),
          ],
          for (final genre in genres.take(12)) ...[
            LuAdaptiveChip(
              label: genre.name,
              selected: _filter.genreId == genre.id,
              onTap: () => _applyFilter(_filter.genreId == genre.id
                  ? _filter.copyWith(clearGenreId: true)
                  : _filter.copyWith(genreId: genre.id)),
            ),
            const SizedBox(width: 8),
          ],
          for (final year in years) ...[
            LuAdaptiveChip(
              label: '$year',
              selected: _filter.year == year,
              onTap: () => _applyFilter(_filter.year == year
                  ? _filter.copyWith(clearYear: true)
                  : _filter.copyWith(year: year)),
            ),
            const SizedBox(width: 8),
          ],
          for (final rating in const [7.0, 8.0, 8.5]) ...[
            LuAdaptiveChip(
              label: '$rating 分以上',
              selected: _filter.minRating == rating,
              onTap: () => _applyFilter(_filter.minRating == rating
                  ? _filter.copyWith(clearMinRating: true)
                  : _filter.copyWith(
                      minRating: rating,
                      sortBy: 'vote_average.desc',
                    )),
            ),
            const SizedBox(width: 8),
          ],
          if (_filtering)
            LuAdaptiveChip(
              label: '清除筛选',
              icon: Icons.close_rounded,
              onTap: () => _applyFilter(
                TmdbDiscoverFilter(mediaType: _filter.mediaType),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------- 模块

  Widget _modules() {
    final visible = DiscoverModulePrefs.visibleOrder;
    if (visible.isEmpty) {
      return ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                Text('所有模块都被隐藏了', style: PvText.section(context)),
                const SizedBox(height: 8),
                Text('点右上角的调节按钮，把想看的模块打开。',
                    style: PvText.rowSub(context)),
              ],
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        for (final module in visible) _moduleSection(module),
      ],
    );
  }

  Widget _moduleSection(String module) {
    final label = DiscoverModulePrefs.labels[module] ?? module;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Row(
            children: [
              Text(label, style: PvText.section(context)),
              if (module == 'forYou' &&
                  LibraryMatcher.instance.topLibraryGenres.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '按你库里的 ${LibraryMatcher.instance.topLibraryGenres.take(3).join(' / ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PvText.count(context),
                  ),
                ),
              ],
            ],
          ),
        ),
        FutureBuilder<List<TmdbItem>>(
          future: _moduleFuture(module),
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 196,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return DiscoverInlineError(
                message: '$label 加载失败：${snapshot.error}',
                onRetry: () => setState(() => _moduleFutures.remove(module)),
              );
            }
            final items = snapshot.data ?? const <TmdbItem>[];
            if (items.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text('暂时没有内容', style: PvText.rowSub(context)),
              );
            }
            return SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return TmdbPosterCard(
                    item: item,
                    inLibrary: LibraryMatcher.instance.isInLibrary(item),
                    onTap: () => _openDetail(item),
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _grid(Future<List<TmdbItem>> future, {required String emptyText}) {
    return FutureBuilder<List<TmdbItem>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return ListView(
            children: [
              const SizedBox(height: 24),
              DiscoverInlineError(
                message: '加载失败：${snapshot.error}',
                onRetry: () => setState(() {
                  if (_searching) {
                    _searchFuture =
                        TmdbClient.instance.search(_query, forceRefresh: true);
                  } else {
                    _filterFuture = TmdbClient.instance
                        .discover(_filter, forceRefresh: true);
                  }
                }),
              ),
            ],
          );
        }
        final items = snapshot.data ?? const <TmdbItem>[];
        if (items.isEmpty) {
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(32),
                child: Center(
                  child: Text(emptyText, style: PvText.rowSub(context)),
                ),
              ),
            ],
          );
        }
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 132,
            mainAxisSpacing: 18,
            crossAxisSpacing: 14,
            childAspectRatio: 104 / 196,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.topCenter,
              child: TmdbPosterCard(
                item: item,
                inLibrary: LibraryMatcher.instance.isInLibrary(item),
                onTap: () => _openDetail(item),
              ),
            );
          },
        );
      },
    );
  }

  // ---------------------------------------------------------- 模块编辑

  void _showModuleEditor() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final order = DiscoverModulePrefs.order;
            final hidden = DiscoverModulePrefs.hidden;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('发现页模块', style: PvText.section(context)),
                    const SizedBox(height: 4),
                    Text('上下移动调整顺序，开关控制显隐，立即生效。',
                        style: PvText.rowSub(context)),
                    const SizedBox(height: 12),
                    for (var i = 0; i < order.length; i++)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                            DiscoverModulePrefs.labels[order[i]] ?? order[i]),
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_upward_rounded),
                              tooltip: '上移',
                              onPressed: i == 0
                                  ? null
                                  : () async {
                                      final next = List.of(order);
                                      final moved = next.removeAt(i);
                                      next.insert(i - 1, moved);
                                      await DiscoverModulePrefs.saveOrder(next);
                                      setSheetState(() {});
                                    },
                            ),
                            IconButton(
                              icon:
                                  const Icon(Icons.arrow_downward_rounded),
                              tooltip: '下移',
                              onPressed: i == order.length - 1
                                  ? null
                                  : () async {
                                      final next = List.of(order);
                                      final moved = next.removeAt(i);
                                      next.insert(i + 1, moved);
                                      await DiscoverModulePrefs.saveOrder(next);
                                      setSheetState(() {});
                                    },
                            ),
                          ],
                        ),
                        trailing: LuAdaptiveSwitch(
                          value: !hidden.contains(order[i]),
                          onChanged: (value) async {
                            await DiscoverModulePrefs.setHidden(
                                order[i], !value);
                            setSheetState(() {});
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
