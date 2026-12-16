import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/emby/emby_qr_scan_page.dart';
import 'package:XL/services/emby/emby_watch_log.dart';
import 'package:XL/services/emby/server_import_parser.dart';

void main() {
  group('embyAbsoluteUrl token host guard', () {
    test('external STRM url does not get api_key', () {
      final url = embyAbsoluteUrl(
        serverUrl: 'https://emby.example.com:8096',
        relativeOrAbsolute: 'https://cdn.other.com/movie.mkv',
        accessToken: 'secret-token',
      );
      expect(url, 'https://cdn.other.com/movie.mkv');
      expect(url, isNot(contains('secret-token')));
    });

    test('external m3u8 is not rewritten to server host', () {
      final url = embyAbsoluteUrl(
        serverUrl: 'https://emby.example.com',
        relativeOrAbsolute: 'https://live.other.com/channel.m3u8',
        accessToken: 'secret-token',
      );
      expect(url, 'https://live.other.com/channel.m3u8');
    });

    test('relative stream path still gets api_key', () {
      final url = embyAbsoluteUrl(
        serverUrl: 'https://emby.example.com',
        relativeOrAbsolute: '/Videos/abc/stream.mkv?static=true',
        accessToken: 'secret-token',
      );
      expect(url, contains('api_key=secret-token'));
      expect(url, startsWith('https://emby.example.com/Videos/'));
    });
  });

  group('embyWatchLogSanitize', () {
    test('strips webdav userinfo credentials', () {
      final clean = embyWatchLogSanitize(
        'https://clara:p%40ss@dav.example.com:5006/movies/a.mkv',
      );
      expect(clean, isNot(contains('clara')));
      expect(clean, isNot(contains('p%40ss')));
      expect(clean, contains('dav.example.com'));
    });

    test('strips sensitive query params, keeps others', () {
      final clean = embyWatchLogSanitize(
        'https://emby.example.com/Videos/1/stream?api_key=tok&static=true',
      );
      expect(clean, isNot(contains('tok')));
      expect(clean, contains('static=true'));
    });

    test('local path unchanged', () {
      expect(embyWatchLogSanitize('/var/mobile/a.mkv'), '/var/mobile/a.mkv');
    });
  });

  group('qr/import parser guards', () {
    test('json port as string', () {
      final d = parseQrServerContent(
        '{"server":"https://emby.example.com","port":"8920"}',
      );
      expect(d.port, 8920);
    });

    test('invalid percent in userinfo does not throw', () {
      final d = parseQrServerContent('http://user:100%@emby.example.com:8096');
      expect(d.host, 'emby.example.com');
      expect(d.user, 'user');
    });

    test('import parser invalid percent does not throw', () {
      final parsed = parseServerImportText(
        'https://user:100%@host.example.com:8096',
      );
      expect(parsed.host, 'host.example.com');
      expect(parsed.user, 'user');
    });
  });
}
