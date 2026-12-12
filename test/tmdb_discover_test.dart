import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/services/discover/watch_stats_service.dart';
import 'package:XL/services/discover/watchlist_store.dart';

void main() {
  group('TmdbItem.fromJson', () {
    test('movie fields', () {
      final item = TmdbItem.fromJson({
        'id': 603,
        'media_type': 'movie',
        'title': '黑客帝国',
        'original_title': 'The Matrix',
        'release_date': '1999-03-31',
        'poster_path': '/poster.jpg',
        'vote_average': 8.2,
        'genre_ids': [28, 878],
      });
      expect(item.title, '黑客帝国');
      expect(item.year, 1999);
      expect(item.posterUrl, 'https://images.tmdb.org/t/p/w342/poster.jpg');
      expect(item.key, 'movie:603');
    });

    test('tv fields with fallback type', () {
      final item = TmdbItem.fromJson(
        {
          'id': 1399,
          'name': '权力的游戏',
          'first_air_date': '2011-04-17',
          'origin_country': ['US'],
        },
        fallbackType: TmdbMediaType.tv,
      );
      expect(item.mediaType, TmdbMediaType.tv);
      expect(item.title, '权力的游戏');
      expect(item.originCountries, ['US']);
    });
  });

  group('TmdbDetail.fromJson', () {
    test('logo prefers zh, trailer picked, next episode parsed', () {
      final detail = TmdbDetail.fromJson(
        {
          'id': 1,
          'name': '测试剧',
          'first_air_date': '2024-01-01',
          'number_of_episodes': 12,
          'genres': [
            {'id': 18, 'name': '剧情'},
          ],
          'credits': {
            'cast': [
              {'id': 9, 'name': '演员甲', 'character': '主角'},
            ],
          },
          'videos': {
            'results': [
              {'key': 'abc', 'site': 'YouTube', 'type': 'Trailer'},
            ],
          },
          'images': {
            'logos': [
              {'file_path': '/en.png', 'iso_639_1': 'en'},
              {'file_path': '/zh.png', 'iso_639_1': 'zh'},
            ],
          },
          'next_episode_to_air': {
            'episode_number': 5,
            'season_number': 1,
            'name': '第五集',
            'air_date': '2026-12-14',
          },
          'seasons': [
            {'season_number': 1, 'name': '第 1 季', 'episode_count': 12},
          ],
        },
        mediaType: TmdbMediaType.tv,
      );
      expect(detail.logoPath, '/zh.png');
      expect(detail.trailer?.watchUrl, 'https://www.youtube.com/watch?v=abc');
      expect(detail.nextEpisode?.code, 'S01E05');
      expect(detail.cast.single.name, '演员甲');
      expect(detail.seasons.single.episodeCount, 12);
    });
  });

  group('TmdbDiscoverFilter', () {
    test('movie query uses primary_release_year', () {
      const filter = TmdbDiscoverFilter(
        originCountry: 'CN',
        genreId: 28,
        year: 2025,
        minRating: 8.0,
        sortBy: 'vote_average.desc',
      );
      final query = filter.toQuery();
      expect(query['with_origin_country'], 'CN');
      expect(query['with_genres'], '28');
      expect(query['primary_release_year'], '2025');
      expect(query['vote_average.gte'], '8.0');
      expect(query['vote_count.gte'], '100');
    });

    test('tv query uses first_air_date_year; rating sort adds vote floor',
        () {
      const filter = TmdbDiscoverFilter(
        mediaType: TmdbMediaType.tv,
        year: 2024,
        sortBy: 'vote_average.desc',
      );
      final query = filter.toQuery();
      expect(query['first_air_date_year'], '2024');
      expect(query['vote_count.gte'], '200');
      expect(filter.isEmpty, isFalse);
      expect(const TmdbDiscoverFilter().isEmpty, isTrue);
    });
  });

  group('WatchlistTicket', () {
    test('json round trip and stable ticket number', () {
      const ticket = WatchlistTicket(
        key: 'tmdb:movie:603',
        title: '黑客帝国',
        source: 'tmdb',
        tmdbId: 603,
        mediaType: 'movie',
        year: 1999,
      );
      final restored = WatchlistTicket.fromJson(ticket.toJson());
      expect(restored.key, ticket.key);
      expect(restored.tmdbId, 603);
      expect(restored.ticketNo, ticket.ticketNo);
      expect(restored.ticketNo, startsWith('LU-'));
    });
  });

  group('WatchStatsRange', () {
    test('thisWeek starts on Monday', () {
      expect(WatchStatsRange.thisWeek.start.weekday, DateTime.monday);
      expect(WatchStatsRange.today.dayCount, 1);
      expect(WatchStatsRange.week.dayCount, 7);
    });
  });
}
