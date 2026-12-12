import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 含凭据备份包的口令加密。
///
/// 依赖里只有 `crypto`（哈希/HMAC，没有 AES），所以用标准构造拼：
/// PBKDF2-HMAC-SHA256 派生 64 字节，前半作加密密钥、后半作 MAC 密钥；
/// 加密是 HMAC-SHA256 计数器模式密钥流异或（nonce 随机 16 字节，
/// 每包唯一）；完整性用 Encrypt-then-MAC（HMAC 覆盖 salt+nonce+密文，
/// 常量时间比较）。口令错误与文件被篡改都表现为 MAC 不符。
/// 格式带版本号，将来换 AES 时旧包仍可按 v1 解。
class BackupCrypto {
  BackupCrypto._();

  static const int iterations = 120000;
  static const int _saltBytes = 16;
  static const int _nonceBytes = 16;

  /// 把明文 JSON 字符串加密成信封 Map（可直接 jsonEncode 落文件）。
  static Map<String, dynamic> encrypt(String plaintext, String password) {
    final random = Random.secure();
    final salt = _randomBytes(random, _saltBytes);
    final nonce = _randomBytes(random, _nonceBytes);
    final keys = _deriveKeys(password, salt);
    final cipher = _xorKeystream(
        Uint8List.fromList(utf8.encode(plaintext)), keys.encKey, nonce);
    final mac = _mac(keys.macKey, salt, nonce, cipher);
    return {
      'format': 'lu-backup-encrypted',
      'version': 1,
      'kdf': 'pbkdf2-hmac-sha256',
      'iterations': iterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode(cipher),
      'mac': base64Encode(mac),
    };
  }

  /// 解信封。口令错误/数据损坏抛 [BackupCryptoException]。
  static String decrypt(Map<String, dynamic> envelope, String password) {
    try {
      final salt = base64Decode(envelope['salt']?.toString() ?? '');
      final nonce = base64Decode(envelope['nonce']?.toString() ?? '');
      final cipher =
          base64Decode(envelope['ciphertext']?.toString() ?? '');
      final expectedMac = base64Decode(envelope['mac']?.toString() ?? '');
      final rounds = (envelope['iterations'] as num?)?.toInt() ?? iterations;
      final keys = _deriveKeys(password, salt, rounds: rounds);
      final actualMac = _mac(keys.macKey, salt, nonce, cipher);
      if (!_constantTimeEquals(actualMac, expectedMac)) {
        throw const BackupCryptoException('口令不正确或备份文件已损坏');
      }
      final plain = _xorKeystream(
          Uint8List.fromList(cipher), keys.encKey, nonce);
      return utf8.decode(plain);
    } on BackupCryptoException {
      rethrow;
    } catch (_) {
      throw const BackupCryptoException('备份文件已损坏，无法解密');
    }
  }

  static Uint8List _randomBytes(Random random, int length) =>
      Uint8List.fromList(
          [for (var i = 0; i < length; i++) random.nextInt(256)]);

  static ({List<int> encKey, List<int> macKey}) _deriveKeys(
    String password,
    List<int> salt, {
    int rounds = iterations,
  }) {
    final derived = pbkdf2HmacSha256(
      password: utf8.encode(password),
      salt: salt,
      iterations: rounds,
      keyLength: 64,
    );
    return (encKey: derived.sublist(0, 32), macKey: derived.sublist(32));
  }

  static List<int> _mac(
      List<int> macKey, List<int> salt, List<int> nonce, List<int> cipher) {
    final hmac = Hmac(sha256, macKey);
    return hmac.convert([...salt, ...nonce, ...cipher]).bytes;
  }

  static Uint8List _xorKeystream(
      Uint8List data, List<int> encKey, List<int> nonce) {
    final out = Uint8List(data.length);
    final hmac = Hmac(sha256, encKey);
    var offset = 0;
    var counter = 0;
    while (offset < data.length) {
      final block = hmac.convert([
        ...nonce,
        (counter >> 24) & 0xff,
        (counter >> 16) & 0xff,
        (counter >> 8) & 0xff,
        counter & 0xff,
      ]).bytes;
      final take = min(block.length, data.length - offset);
      for (var i = 0; i < take; i++) {
        out[offset + i] = data[offset + i] ^ block[i];
      }
      offset += take;
      counter++;
    }
    return out;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

class BackupCryptoException implements Exception {
  const BackupCryptoException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// PBKDF2-HMAC-SHA256（RFC 2898），单独暴露方便单测对向量。
Uint8List pbkdf2HmacSha256({
  required List<int> password,
  required List<int> salt,
  required int iterations,
  required int keyLength,
}) {
  const hashLength = 32;
  final blockCount = (keyLength + hashLength - 1) ~/ hashLength;
  final derived = <int>[];
  final hmac = Hmac(sha256, password);
  for (var block = 1; block <= blockCount; block++) {
    var u = hmac.convert([
      ...salt,
      (block >> 24) & 0xff,
      (block >> 16) & 0xff,
      (block >> 8) & 0xff,
      block & 0xff,
    ]).bytes;
    final t = List<int>.of(u);
    for (var round = 1; round < iterations; round++) {
      u = hmac.convert(u).bytes;
      for (var i = 0; i < hashLength; i++) {
        t[i] ^= u[i];
      }
    }
    derived.addAll(t);
  }
  return Uint8List.fromList(derived.sublist(0, keyLength));
}
