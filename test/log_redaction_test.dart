import 'package:flutter_test/flutter_test.dart';
import 'package:XL/services/logging/logger.dart';

void main() {
  group('redactSecrets', () {
    test('redacts Emby api_key in URL query', () {
      final out = redactSecrets(
          'GET https://emby.local:8096/Items?api_key=abc123&Limit=10');
      expect(out, contains('api_key=***'));
      expect(out, isNot(contains('abc123')));
      expect(out, contains('Limit=10'));
    });

    test('redacts access_token and refresh_token', () {
      final out = redactSecrets(
          'https://pan.example.com/dl?access_token=tok1&refresh_token=tok2');
      expect(out, isNot(contains('tok1')));
      expect(out, isNot(contains('tok2')));
    });

    test('redacts Authorization bearer and basic', () {
      expect(redactSecrets('Authorization: Bearer xyz789'),
          isNot(contains('xyz789')));
      expect(redactSecrets('authorization=Basic dXNlcjpwYXNz'),
          isNot(contains('dXNlcjpwYXNz')));
    });

    test('redacts URL userinfo password', () {
      final out = redactSecrets('proxy http://user:s3cret@127.0.0.1:7890');
      expect(out, contains('http://user:***@127.0.0.1:7890'));
      expect(out, isNot(contains('s3cret')));
    });

    test('redacts JSON password/token fields', () {
      final out = redactSecrets('{"password":"hunter2","token":"t-1"}');
      expect(out, isNot(contains('hunter2')));
      expect(out, isNot(contains('t-1')));
    });

    test('redacts cookie header', () {
      final out = redactSecrets('Cookie: session=abcdef; theme=dark');
      expect(out, isNot(contains('abcdef')));
    });

    test('leaves ordinary text untouched', () {
      const text = 'DownloadManager: episode 3 completed. 120 segments';
      expect(redactSecrets(text), text);
    });
  });
}
