import 'dart:async';

import 'package:mobx/mobx.dart';

import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/modules/search/plugin_search_module.dart';
import 'package:XL/plugins/plugins_controller.dart';
import 'package:XL/request/apis/bangumi_api.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/plugin/plugin_search_service.dart';

enum AggregateSourceKind { bangumi, emby, plugin }

/// 聚合搜索的一条命中。按来源只填对应的原始对象，UI 据此跳转。
class AggregateHit {
  const AggregateHit({
    required this.title,
    this.subtitle = '',
    this.imageUrl = '',
    this.imageHeaders = const {},
    this.bangumiItem,
    this.embyItem,
    this.embyServer,
    this.pluginName,
    this.searchItem,
  });

  final String title;
  final String subtitle;
  final String imageUrl;
  final Map<String, String> imageHeaders;
  final BangumiItem? bangumiItem;
  final EmbyItem? embyItem;
  final EmbyServer? embyServer;
  final String? pluginName;
  final SearchItem? searchItem;
}

/// 一组同来源结果。同一 [key] 会多次回调（加载中 → 完成/失败），
/// UI 按 key 覆盖即可；单组失败只影响该组，其它组照常出结果。
class AggregateGroup {
  const AggregateGroup({
    required this.key,
    required this.kind,
    required this.label,
    this.hits = const [],
    this.loading = false,
    this.error,
  });

  final String key;
  final AggregateSourceKind kind;

  /// 来源标签，如「Bangumi」「Emby · 家里NAS」「规则源 · 某站」。
  final String label;
  final List<AggregateHit> hits;
  final bool loading;

  /// 该组失败原因（已转成用户能看懂的话）；null 表示成功。
  final String? error;

  bool get hasHits => hits.isNotEmpty;
}

typedef AggregateBangumiFetcher = Future<List<BangumiItem>> Function(
    String keyword);
typedef AggregateEmbyFetcher = Future<List<EmbyItem>> Function(
    EmbyServer server, String keyword);

/// 全局聚合搜索：Bangumi + 全部已配置 Emby 服务器 + 全部规则源。
///
/// 并发上限：Emby 服务器同时最多 3 台在飞；规则源走
/// [PluginSearchService] 既有的限并发（5）与单源超时（25s）；
/// Bangumi 单请求。结果按组流式回调，谁先回来谁先上屏。
class AggregateSearchService {
  AggregateSearchService({
    required PluginsController pluginsController,
    AggregateBangumiFetcher? bangumiFetcher,
    AggregateEmbyFetcher? embyFetcher,
    List<EmbyServer> Function()? embyServers,
  })  : _pluginsController = pluginsController,
        _bangumiFetcher = bangumiFetcher ?? _defaultBangumi,
        _embyFetcher = embyFetcher ?? _defaultEmby,
        _embyServers = embyServers;

  final PluginsController _pluginsController;
  final AggregateBangumiFetcher _bangumiFetcher;
  final AggregateEmbyFetcher _embyFetcher;
  final List<EmbyServer> Function()? _embyServers;

  static const int maxEmbyConcurrency = 3;
  static const Duration bangumiTimeout = Duration(seconds: 15);
  static const Duration embyTimeout = Duration(seconds: 12);

  int _generation = 0;
  PluginSearchService? _pluginService;

  static Future<List<BangumiItem>> _defaultBangumi(String keyword) async {
    final page = await BangumiApi.bangumiSearch(keyword, limit: 20);
    if (page == null) throw StateError('bangumi search failed');
    return page.items;
  }

  static Future<List<EmbyItem>> _defaultEmby(
      EmbyServer server, String keyword) async {
    final client = EmbyService.instance.clientFor(server);
    final items = await client.search(
      userId: server.userId,
      keyword: keyword,
      limit: 20,
      includeItemTypes:
          'Movie,Series,BoxSet,Video,TvChannel,MusicAlbum,MusicArtist,'
          'Audio,AudioBook,Playlist',
    );
    // Items 搜索常搜不到直播频道，单独拉频道表按名字补。没开直播回空。
    try {
      final channels = await client.fetchLiveChannels(userId: server.userId);
      final needle = keyword.trim().toLowerCase();
      final seen = {for (final item in items) item.id};
      return [
        ...items,
        for (final channel in channels)
          if (!seen.contains(channel.id) &&
              channel.name.toLowerCase().contains(needle))
            channel,
      ];
    } catch (_) {
      return items;
    }
  }

  static String _embyTypeLabel(EmbyItem item) => switch (item.type) {
        'Movie' => '电影',
        'Series' => '剧集',
        'BoxSet' => '合集',
        'TvChannel' => '直播频道',
        'MusicAlbum' => '专辑',
        'MusicArtist' => '歌手',
        'Audio' => '歌曲',
        'AudioBook' => '有声书',
        'Playlist' => '歌单',
        _ => item.type,
      };

  /// 取消进行中的规则源搜索（页面离开/新搜索时）。
  void cancel() {
    _generation++;
    _pluginService?.cancel();
    _pluginService = null;
  }

  Future<void> search(
    String keyword, {
    required void Function(AggregateGroup group) onGroup,
  }) async {
    final query = keyword.trim();
    if (query.isEmpty) return;
    final generation = ++_generation;
    _pluginService?.cancel();
    bool stale() => generation != _generation;
    void emit(AggregateGroup group) {
      if (!stale()) onGroup(group);
    }

    if (_embyServers == null) await EmbyService.instance.load();
    final servers = _embyServers?.call() ?? EmbyService.instance.servers;

    emit(const AggregateGroup(
      key: 'bangumi',
      kind: AggregateSourceKind.bangumi,
      label: 'Bangumi',
      loading: true,
    ));
    for (final server in servers) {
      emit(AggregateGroup(
        key: 'emby:${server.id}',
        kind: AggregateSourceKind.emby,
        label: 'Emby · ${server.name.isEmpty ? server.url : server.name}',
        loading: true,
      ));
    }
    if (_pluginsController.pluginList.isNotEmpty) {
      emit(const AggregateGroup(
        key: 'plugin:pending',
        kind: AggregateSourceKind.plugin,
        label: '规则源',
        loading: true,
      ));
    }

    await Future.wait([
      _searchBangumi(query, emit),
      _searchEmbyServers(query, servers, emit),
      _searchPlugins(query, emit, stale),
    ]);
  }

  Future<void> _searchBangumi(
      String query, void Function(AggregateGroup) emit) async {
    try {
      final items = await _bangumiFetcher(query).timeout(bangumiTimeout);
      emit(AggregateGroup(
        key: 'bangumi',
        kind: AggregateSourceKind.bangumi,
        label: 'Bangumi',
        hits: [
          for (final item in items)
            AggregateHit(
              title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
              subtitle: [
                if (item.airDate.isNotEmpty) item.airDate,
                if (item.ratingScore > 0) '评分 ${item.ratingScore}',
              ].join(' · '),
              imageUrl: item.images['common'] ?? item.images['large'] ?? '',
              bangumiItem: item,
            ),
        ],
      ));
    } catch (e) {
      KazumiLogger().w('AggregateSearch: bangumi failed', error: e);
      emit(const AggregateGroup(
        key: 'bangumi',
        kind: AggregateSourceKind.bangumi,
        label: 'Bangumi',
        error: 'Bangumi 搜索失败，请检查网络或加速设置',
      ));
    }
  }

  Future<void> _searchEmbyServers(
    String query,
    List<EmbyServer> servers,
    void Function(AggregateGroup) emit,
  ) async {
    var nextIndex = 0;
    Future<void> worker() async {
      while (nextIndex < servers.length) {
        final server = servers[nextIndex++];
        final label =
            'Emby · ${server.name.isEmpty ? server.url : server.name}';
        try {
          final items =
              await _embyFetcher(server, query).timeout(embyTimeout);
          emit(AggregateGroup(
            key: 'emby:${server.id}',
            kind: AggregateSourceKind.emby,
            label: label,
            hits: [
              for (final item in items.where((i) => !i.isEpisode).take(20))
                AggregateHit(
                  title: item.name,
                  subtitle: [
                    _embyTypeLabel(item),
                    if (item.cardSubtitle.isNotEmpty &&
                        (item.isLiveChannel ||
                            item.isAudioPlayable ||
                            item.isMusicAlbum))
                      item.cardSubtitle,
                    if (item.productionYear != null) '${item.productionYear}',
                  ].join(' · '),
                  imageUrl: embyImageUrl(
                    serverUrl: server.url,
                    itemId: item.id,
                    accessToken: server.accessToken,
                    maxHeight: 400,
                    tag: item.primaryImageTag,
                  ),
                  imageHeaders: server.accessToken.isEmpty
                      ? const {}
                      : {'X-Emby-Token': server.accessToken},
                  embyItem: item,
                  embyServer: server,
                ),
            ],
          ));
        } catch (e) {
          KazumiLogger()
              .w('AggregateSearch: emby ${server.id} failed', error: e);
          emit(AggregateGroup(
            key: 'emby:${server.id}',
            kind: AggregateSourceKind.emby,
            label: label,
            error: '这台服务器连不上或搜索超时',
          ));
        }
      }
    }

    final workerCount =
        servers.length < maxEmbyConcurrency ? servers.length : maxEmbyConcurrency;
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
  }

  Future<void> _searchPlugins(
    String query,
    void Function(AggregateGroup) emit,
    bool Function() stale,
  ) async {
    if (_pluginsController.pluginList.isEmpty) return;
    final status = ObservableMap<String, PluginSearchStatus>();
    final responses = ObservableList<PluginSearchResponse>();
    final service = PluginSearchService(
      searchStatus: status,
      searchResponseList: responses,
      pluginsController: _pluginsController,
    );
    _pluginService = service;

    void emitResponse(PluginSearchResponse response) {
      if (response.data.isEmpty) return;
      emit(AggregateGroup(
        key: 'plugin:${response.pluginName}',
        kind: AggregateSourceKind.plugin,
        label: '规则源 · ${response.pluginName}',
        hits: [
          for (final item in response.data.take(20))
            AggregateHit(
              title: item.name,
              subtitle: response.pluginName,
              pluginName: response.pluginName,
              searchItem: item,
            ),
        ],
      ));
    }

    // 结果流式写回：谁先回来谁先成组上屏，不等全部规则源跑完。
    final dispose = responses.observe((change) {
      for (final range in change.rangeChanges ?? const []) {
        for (final response in range.newValues ??
            const <PluginSearchResponse>[]) {
          emitResponse(response);
        }
      }
      for (final element in change.elementChanges ?? const []) {
        final response = element.newValue;
        if (response != null) emitResponse(response);
      }
    });
    try {
      await service.queryAllSource(query);
    } finally {
      dispose();
    }
    if (stale()) return;
    // 失败的源汇总成一组提示，不逐个刷屏；有命中就不打扰。
    final failed = [
      for (final entry in status.entries)
        if (entry.value == PluginSearchStatus.error ||
            entry.value == PluginSearchStatus.captcha)
          entry.key,
    ];
    final anyHits = responses.any((r) => r.data.isNotEmpty);
    emit(AggregateGroup(
      key: 'plugin:pending',
      kind: AggregateSourceKind.plugin,
      label: '规则源',
      error: failed.isEmpty
          ? (anyHits ? null : '规则源没有找到相关结果')
          : '${failed.length} 个规则源搜索失败（${failed.take(3).join('、')}${failed.length > 3 ? ' 等' : ''}）',
    ));
  }
}
