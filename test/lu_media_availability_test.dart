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
    });
  });
}
