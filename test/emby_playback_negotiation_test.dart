import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/services/emby/emby_stream_resolver.dart';

EmbyMediaSource source({
  bool directPlay = true,
  bool directStream = true,
  String? directUrl,
  String? transcodingUrl,
  int? bitrate,
}) => EmbyMediaSource(
  id: 'mediasource_1',
  container: 'mkv',
  bitrate: bitrate,
  supportsDirectPlay: directPlay,
  supportsDirectStream: directStream,
  directStreamUrl: directUrl,
  transcodingUrl: transcodingUrl,
  playSessionId: 'sess 1',
);

void main() {
  group('emby urls', () {
    test('hand direct carries container/device/session and encodes', () {
      final url = embyDirectStreamUrl(
        serverUrl: 'https://emby.example.com',
        itemId: '42',
        accessToken: 'tok/en',
        mediaSourceId: 'mediasource_1',
        container: 'MKV',
        deviceId: 'dev1',
        playSessionId: 'sess 1',
      );
      expect(url, contains('/Videos/42/stream.mkv?'));
      expect(url, contains('static=true'));
      expect(url, contains('MediaSourceId=mediasource_1'));
      expect(url, contains('DeviceId=dev1'));
      expect(url, contains('PlaySessionId=sess+1'));
      expect(url, contains('api_key=tok%2Fen'));
    });

    test('hls jellyfin uses main.m3u8, emby master.m3u8', () {
      final jf = embyHlsStreamUrl(
        serverUrl: 'https://h',
        itemId: '1',
        isJellyfin: true,
        playSessionId: 's',
        startTimeTicks: 100,
        audioStreamIndex: 2,
        subtitleStreamIndex: 3,
      );
      expect(jf, contains('/Videos/1/main.m3u8?'));
      expect(jf, contains('PlaySessionId=s'));
      expect(jf, contains('StartTimeTicks=100'));
      expect(jf, contains('AudioStreamIndex=2'));
      final emby = embyHlsStreamUrl(serverUrl: 'https://h', itemId: '1');
      expect(emby, contains('/Videos/1/master.m3u8?'));
    });

    test('server relative url gets base prefix once', () {
      final url = embyAbsoluteUrl(
        serverUrl: 'https://auto.example.org/ccemby.eu.org',
        relativeOrAbsolute: '/Videos/1/stream.mkv?static=true',
        accessToken: 't',
      );
      expect(
        url,
        'https://auto.example.org/ccemby.eu.org/Videos/1/stream.mkv'
        '?static=true&api_key=t',
      );
      final already = embyAbsoluteUrl(
        serverUrl: 'https://auto.example.org/ccemby.eu.org',
        relativeOrAbsolute: '/ccemby.eu.org/Videos/1/stream.mkv?api_key=x',
        accessToken: 't',
      );
      expect(already, contains('/ccemby.eu.org/Videos/1/'));
      expect('ccemby.eu.org'.allMatches(already).length, 1);
      expect(already, isNot(contains('api_key=t')));
    });

    test('absolute internal stream url rewritten to current line', () {
      final url = embyAbsoluteUrl(
        serverUrl: 'https://line2.example.com:8920/emby',
        relativeOrAbsolute:
            'http://192.168.1.9:8096/Videos/1/master.m3u8?PlaySessionId=s',
        accessToken: 't',
      );
      expect(url, startsWith('https://line2.example.com:8920/emby/Videos/1/'));
      expect(url, contains('PlaySessionId=s'));
      expect(url, contains('api_key=t'));
    });

    test('external absolute url kept, redact hides token', () {
      final url = embyAbsoluteUrl(
        serverUrl: 'https://h',
        relativeOrAbsolute: 'https://cdn.example.com/movie.mp4',
        accessToken: 'secret',
      );
      expect(url, startsWith('https://cdn.example.com/movie.mp4'));
      expect(embyRedactUrl(url), isNot(contains('secret')));
    });
  });

  group('attempt ordering', () {
    List<String> labels(List<EmbyStreamAttempt> a) => [
      for (final x in a) x.label,
    ];

    test('auto prefer direct: server direct first, transcode last', () {
      final attempts = EmbyStreamResolver.buildAttempts(
        serverUrl: 'https://h',
        itemId: '1',
        accessToken: 't',
        deviceId: 'd',
        source: source(
          directUrl: '/Videos/1/stream.mkv?static=true',
          transcodingUrl: '/Videos/1/master.m3u8?PlaySessionId=s',
        ),
        mode: EmbyStreamMode.auto,
      );
      expect(labels(attempts), [
        'server-direct',
        'hand-direct',
        'hand-direct-noid',
        'server-transcode',
        'hand-hls',
      ]);
    });

    test('server refuses direct: transcode first', () {
      final attempts = EmbyStreamResolver.buildAttempts(
        serverUrl: 'https://h',
        itemId: '1',
        source: source(
          directPlay: false,
          directStream: false,
          transcodingUrl: '/Videos/1/master.m3u8',
        ),
        mode: EmbyStreamMode.auto,
      );
      expect(attempts.first.label, 'server-transcode');
      expect(attempts.first.hls, isTrue);
    });

    test('over bitrate cap: transcode first', () {
      final attempts = EmbyStreamResolver.buildAttempts(
        serverUrl: 'https://h',
        itemId: '1',
        source: source(bitrate: 80000000),
        mode: EmbyStreamMode.auto,
        bitrateBps: 20000000,
      );
      expect(attempts.first.hls, isTrue);
    });

    test('direct mode never transcodes; transcode mode never direct', () {
      final direct = EmbyStreamResolver.buildAttempts(
        serverUrl: 'https://h',
        itemId: '1',
        source: source(transcodingUrl: '/Videos/1/master.m3u8'),
        mode: EmbyStreamMode.direct,
      );
      expect(direct.every((a) => !a.hls), isTrue);
      final trans = EmbyStreamResolver.buildAttempts(
        serverUrl: 'https://h',
        itemId: '1',
        source: source(directUrl: '/Videos/1/stream.mkv'),
        mode: EmbyStreamMode.transcode,
      );
      expect(trans.every((a) => a.hls), isTrue);
    });

    test('no source: hand-built only, deduped', () {
      final attempts = EmbyStreamResolver.buildAttempts(
        serverUrl: 'https://h',
        itemId: '1',
        mode: EmbyStreamMode.auto,
      );
      expect(labels(attempts), ['hand-direct', 'hand-hls']);
    });
  });
}
