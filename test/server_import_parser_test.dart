import 'package:flutter_test/flutter_test.dart';
import 'package:XL/services/emby/server_import_parser.dart';

void main() {
  test('parses labelled clipboard server info and backup lines', () {
    final parsed = parseServerImportText('''
名称：海豚
备注：到期 2027-01-01
地址：https://emby.example.com:8443/emby
用户名：clara
密码：secret
备用：http://backup.example.com:8096
''');
    expect(parsed.name, '海豚');
    expect(parsed.note, contains('2027'));
    expect(parsed.host, 'emby.example.com');
    expect(parsed.port, 8443);
    expect(parsed.path, '/emby');
    expect(parsed.https, isTrue);
    expect(parsed.user, 'clara');
    expect(parsed.password, 'secret');
    expect(parsed.backupLines, hasLength(1));
    expect(parsed.backupLines.first.host, 'backup.example.com');
  });

  test('parses URL userinfo and web client path', () {
    final parsed = parseServerImportText(
      'https://user:pass@host.example.com:8920/web/index.html',
    );
    expect(parsed.host, 'host.example.com');
    expect(parsed.port, 8920);
    expect(parsed.path, '');
    expect(parsed.user, 'user');
    expect(parsed.password, 'pass');
  });

  test('parses three line share', () {
    final parsed = parseServerImportText(
      'host.example.com:8096\nclara\nsecret',
    );
    expect(parsed.host, 'host.example.com');
    expect(parsed.port, 8096);
    expect(parsed.user, 'clara');
    expect(parsed.password, 'secret');
  });
}
