import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/plugins/plugins_controller.dart';
import 'package:XL/services/search/aggregate_search_service.dart';

BangumiItem _bangumi(int id, String name) => BangumiItem(
      id: id,
      type: 2,
      name: name,
      nameCn: name,
      summary: '',
      airDate: '2026-01-01',
      airWeekday: 4,
      rank: 0,
      images: const {'common': 'https://example.com/a.jpg'},
      tags: const [],
      alias: const [],
      ratingScore: 8.0,
      votes: 10,
      votesCount: const [],
      info: '',
    );

EmbyServer _server(String id, String name) => EmbyServer(
      id: id,
      name: name,
      url: 'http://$id.example.com:8096',
      userId: 'u1',
      userName: 'clara',
      accessToken: 'token-$id',
    );

void main() {
  group('AggregateSearchService', () {
    test('groups bangumi + each emby server, partial failure isolated',
        () async {
      final service = AggregateSearchService(
        pluginsController: PluginsController(),
        bangumiFetcher: (_) async => [_bangumi(1, '孤独摇滚')],
        embyServers: () => [_server('nas', '家里NAS'), _server('vps', 'VPS')],
        embyFetcher: (server, _) async {
          if (server.id == 'vps') throw StateError('unreachable');
          return const [
            EmbyItem(id: 'e1', name: '孤独摇滚', type: 'Series'),
            EmbyItem(id: 'e2', name: '第1集', type: 'Episode'),
          ];
        },
      );

      final groups = <String, AggregateGroup>{};
      await service.search('孤独摇滚', onGroup: (g) => groups[g.key] = g);

      expect(groups['bangumi']?.hits.single.title, '孤独摇滚');
      expect(groups['bangumi']?.error, isNull);
      // 单集被过滤，只出剧。
      expect(groups['emby:nas']?.label, 'Emby · 家里NAS');
      expect(groups['emby:nas']?.hits.length, 1);
      expect(groups['emby:nas']?.hits.single.embyServer?.id, 'nas');
      // 一台服务器挂掉不影响其它组。
      expect(groups['emby:vps']?.error, isNotNull);
      expect(groups['emby:vps']?.hits, isEmpty);
    });

    test('bangumi failure does not block emby groups', () async {
      final service = AggregateSearchService(
        pluginsController: PluginsController(),
        bangumiFetcher: (_) async => throw StateError('offline'),
        embyServers: () => [_server('nas', 'NAS')],
        embyFetcher: (_, _) async =>
            const [EmbyItem(id: 'e1', name: '某电影', type: 'Movie')],
      );
      final groups = <String, AggregateGroup>{};
      await service.search('某电影', onGroup: (g) => groups[g.key] = g);
      expect(groups['bangumi']?.error, isNotNull);
      expect(groups['emby:nas']?.hits.single.title, '某电影');
    });
  });
}
