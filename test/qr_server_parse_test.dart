import 'package:flutter_test/flutter_test.dart';
import 'package:XL/pages/emby/emby_qr_scan_page.dart';
import 'package:XL/services/storage/snapshot_cache.dart';

void main() {
  group('parseQrServerContent', () {
    test('plain http url with port and path', () {
      final d = parseQrServerContent('http://192.168.1.10:8096/emby');
      expect(d.type, 'emby');
      expect(d.host, '192.168.1.10');
      expect(d.port, 8096);
      expect(d.path, '/emby');
      expect(d.https, isFalse);
    });

    test('emby:// scheme with user/password query', () {
      final d = parseQrServerContent(
        'emby://nas.example.com:8096?user=clara&password=secret&name=家里的',
      );
      expect(d.host, 'nas.example.com');
      expect(d.port, 8096);
      expect(d.user, 'clara');
      expect(d.password, 'secret');
      expect(d.name, '家里的');
    });

    test('webdav:// defaults to https', () {
      final d = parseQrServerContent('webdav://dav.example.com:5006/files');
      expect(d.type, 'webdav');
      expect(d.https, isTrue);
      expect(d.path, '/files');
    });

    test('json payload', () {
      final d = parseQrServerContent(
        '{"server":"https://media.example.com:8920","username":"a","password":"b","name":"远程"}',
      );
      expect(d.host, 'media.example.com');
      expect(d.port, 8920);
      expect(d.https, isTrue);
      expect(d.user, 'a');
      expect(d.password, 'b');
      expect(d.name, '远程');
    });

    test('userinfo and web ui suffix stripped', () {
      final d = parseQrServerContent(
        'http://clara:pw@192.168.1.10:8096/web/index.html',
      );
      expect(d.host, '192.168.1.10');
      expect(d.path, '');
      expect(d.user, 'clara');
      expect(d.password, 'pw');
    });

    test('bare host:port', () {
      final d = parseQrServerContent('192.168.1.10:8096');
      expect(d.host, '192.168.1.10');
      expect(d.port, 8096);
    });
  });

  group('SnapshotCache.ageLabel', () {
    final now = DateTime(2026, 12, 12, 22, 0);
    test('labels', () {
      expect(SnapshotCache.ageLabel(now, now: now), '刚刚');
      expect(
        SnapshotCache.ageLabel(
          now.subtract(const Duration(minutes: 5)),
          now: now,
        ),
        '5 分钟前',
      );
      expect(
        SnapshotCache.ageLabel(
          now.subtract(const Duration(hours: 3)),
          now: now,
        ),
        '3 小时前',
      );
      expect(
        SnapshotCache.ageLabel(
          now.subtract(const Duration(days: 2)),
          now: now,
        ),
        '2 天前',
      );
    });
  });
}
