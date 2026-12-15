import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/pages/emby/emby_media_dedicated.dart';

EmbyLibrary lib(String type) =>
    EmbyLibrary(id: type, name: type, collectionType: type);

EmbyItem channel(String name, {List<String> genres = const []}) =>
    EmbyItem(id: name, name: name, type: 'TvChannel', genres: genres);

void main() {
  group('LuMediaAvailability', () {
    test('film/series only server shows no capsule entries', () {
      final availability = LuMediaAvailability.detect(
        libraries: [lib('movies'), lib('tvshows')],
        liveChannels: const [],
      );
      expect(availability.any, isFalse);
      expect(availability.kinds, isEmpty);
    });

    test('full resource server shows all entries', () {
      final availability = LuMediaAvailability.detect(
        libraries: [lib('movies'), lib('music'), lib('audiobooks')],
        liveChannels: [
          channel('CCTV1', genres: ['央视']),
          channel('CNR-1 中国之声', genres: ['新闻综合', '广播']),
        ],
      );
      expect(availability.kinds, LuMediaKind.values);
    });

    test('partial resources show only corresponding entries', () {
      final availability = LuMediaAvailability.detect(
        libraries: [lib('movies'), lib('music')],
        liveChannels: const [],
      );
      expect(availability.kinds, [LuMediaKind.music]);
    });

    test('content probe finds resources in mixed libraries', () {
      final availability = LuMediaAvailability.detect(
        libraries: [lib('movies'), lib('')],
        liveChannels: const [],
        probedLive: true,
        probedMusic: true,
        probedAudiobook: true,
      );
      expect(availability.live, isTrue);
      expect(availability.music, isTrue);
      expect(availability.audiobook, isTrue);
    });

    test('library kind variants and names are recognized', () {
      expect(
        EmbyLibrary.fromJson({
          'Id': '1',
          'Name': '有声书',
          'OriginalCollectionType': 'AudioBooks',
        }).isAudiobooks,
        isTrue,
      );
      expect(
        const EmbyLibrary(id: '2', name: '音乐', collectionType: '').isMusic,
        isTrue,
      );
      expect(
        const EmbyLibrary(
          id: '3',
          name: '直播',
          collectionType: 'mixed',
        ).isLiveTv,
        isTrue,
      );
    });

    test('radio-only channels do not create a live entry', () {
      final availability = LuMediaAvailability.detect(
        libraries: [lib('movies')],
        liveChannels: [
          channel('音乐之声', genres: ['广播']),
        ],
      );
      expect(availability.live, isFalse);
      expect(availability.radio, isTrue);
    });
  });

  group('luIsRadioChannel', () {
    test('detects radio by genre and name', () {
      expect(luIsRadioChannel(channel('某台', genres: ['电台'])), isTrue);
      expect(luIsRadioChannel(channel('AsiaFM 亚洲电台')), isTrue);
      expect(luIsRadioChannel(channel('CCTV5', genres: ['体育'])), isFalse);
      expect(
        luIsRadioChannel(
          const EmbyItem(
            id: 'a',
            name: '城市之声',
            type: 'LiveTvChannel',
            mediaType: 'Audio',
          ),
        ),
        isTrue,
      );
      expect(luIsRadioChannel(channel('101.7 城市频道')), isTrue);
    });
  });
  test('newer Emby audiobook album shape is recognized', () {
    final item = EmbyItem.fromJson({
      'Id': 'book1',
      'Name': '三体',
      'Type': 'MusicAlbum',
      'CollectionType': 'audiobooks',
      'MediaType': 'Audio',
    });
    expect(item.isAudioBook, isTrue);
  });
}
