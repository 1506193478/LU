import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:XL/services/backup/backup_crypto.dart';
import 'package:XL/services/backup/config_backup_service.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('pbkdf2HmacSha256', () {
    test('matches RFC 6070-style SHA256 test vector', () {
      final derived = pbkdf2HmacSha256(
        password: utf8.encode('password'),
        salt: utf8.encode('salt'),
        iterations: 1,
        keyLength: 32,
      );
      expect(
        _hex(derived),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
    });
  });

  group('BackupCrypto', () {
    test('roundtrip', () {
      const plain = '{"format":"lu-backup","secret":"令牌 abc"}';
      final envelope = BackupCrypto.encrypt(plain, 'correct horse');
      expect(envelope['format'], 'lu-backup-encrypted');
      expect(BackupCrypto.decrypt(envelope, 'correct horse'), plain);
    });

    test('wrong password throws', () {
      final envelope = BackupCrypto.encrypt('hello', 'right');
      expect(
        () => BackupCrypto.decrypt(envelope, 'wrong'),
        throwsA(isA<BackupCryptoException>()),
      );
    });

    test('tampered ciphertext throws', () {
      final envelope = BackupCrypto.encrypt('hello world', 'pw');
      final cipher = base64Decode(envelope['ciphertext'] as String);
      cipher[0] ^= 0xff;
      envelope['ciphertext'] = base64Encode(cipher);
      expect(
        () => BackupCrypto.decrypt(envelope, 'pw'),
        throwsA(isA<BackupCryptoException>()),
      );
    });
  });

  group('ConfigBackupService.parse', () {
    Uint8List bytesOf(Object data) =>
        Uint8List.fromList(utf8.encode(jsonEncode(data)));

    test('plain package preview counts', () {
      final package = ConfigBackupService.parse(bytesOf({
        'format': 'lu-backup',
        'version': 1,
        'includeSecrets': false,
        'settings': {'themeMode': 'dark'},
        'collect': [{}, {}],
        'history': [{}],
        'plugins': [{}],
      }));
      expect(package.includeSecrets, isFalse);
      expect(package.summary, contains('追番 2 部'));
      expect(package.summary, contains('不含凭据'));
    });

    test('encrypted package needs password then parses', () {
      final envelope = BackupCrypto.encrypt(
        jsonEncode({
          'format': 'lu-backup',
          'version': 1,
          'includeSecrets': true,
          'settings': <String, dynamic>{},
        }),
        'pw123456',
      );
      expect(
        () => ConfigBackupService.parse(bytesOf(envelope)),
        throwsA(predicate<BackupException>((e) => e.needsPassword)),
      );
      final package =
          ConfigBackupService.parse(bytesOf(envelope), password: 'pw123456');
      expect(package.includeSecrets, isTrue);
    });

    test('rejects foreign and future-version files', () {
      expect(
        () => ConfigBackupService.parse(bytesOf({'format': 'other'})),
        throwsA(isA<BackupException>()),
      );
      expect(
        () => ConfigBackupService.parse(
            bytesOf({'format': 'lu-backup', 'version': 99})),
        throwsA(isA<BackupException>()),
      );
      expect(
        () => ConfigBackupService.parse(
            Uint8List.fromList(utf8.encode('not json'))),
        throwsA(isA<BackupException>()),
      );
    });
  });
}
