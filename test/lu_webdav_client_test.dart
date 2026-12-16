import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:XL/services/emby/lu_media_vault.dart';

/// WebDAV base 带路径前缀（如 https://host/dav）时的回归测试：
/// href 已含前缀不能再拼一遍，401 不能被当成空目录误报成功。
void main() {
  late HttpServer server;
  late List<String> requestedPaths;
  late String baseUrl;
  late HttpOverrides? originalOverrides;

  String multistatus(List<(String, bool)> entries) {
    final buf = StringBuffer(
      '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">',
    );
    for (final (href, isDir) in entries) {
      buf.write(
        '<d:response><d:href>$href</d:href><d:propstat><d:prop>'
        '<d:resourcetype>${isDir ? '<d:collection/>' : ''}</d:resourcetype>'
        '</d:prop></d:propstat></d:response>',
      );
    }
    buf.write('</d:multistatus>');
    return buf.toString();
  }

  setUp(() async {
    // flutter_test 默认 mock HttpClient（恒 400），这里要打本地真服务器。
    originalOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    requestedPaths = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}/dav';
    server.listen((request) async {
      requestedPaths.add(request.uri.path);
      final response = request.response;
      switch (request.uri.path) {
        case '/dav/':
          response.statusCode = 207;
          response.write(
            multistatus([
              ('/dav/', true),
              ('/dav/Movies/', true),
              ('/dav/a%20b.mkv', false),
            ]),
          );
        case '/dav/Movies/':
          response.statusCode = 207;
          response.write(
            multistatus([('/dav/Movies/', true), ('/dav/Movies/x.mkv', false)]),
          );
        case '/dav/secret/':
          response.statusCode = 401;
          response.write('unauthorized');
        default:
          response.statusCode = 404;
          response.write('not found');
      }
      await response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    HttpOverrides.global = originalOverrides;
  });

  test('base 带路径时列根目录不拼双前缀且滤掉自身', () async {
    final client = LuWebDavClient(baseUrl: baseUrl, user: 'u', password: 'p');
    final entries = await client.list('');
    expect(requestedPaths, ['/dav/']);
    expect(entries.map((e) => e.name), ['Movies', 'a b.mkv']);
    expect(entries.first.href, '/dav/Movies/');
    expect(entries.first.isDirectory, isTrue);
  });

  test('用 href 进子目录不再叠一层 base 前缀', () async {
    final client = LuWebDavClient(baseUrl: baseUrl);
    final entries = await client.list('/dav/Movies/');
    expect(requestedPaths, ['/dav/Movies/']);
    expect(entries.map((e) => e.name), ['x.mkv']);
  });

  test('401 抛认证失败而不是返回空目录', () async {
    final client = LuWebDavClient(baseUrl: baseUrl, user: 'u', password: 'bad');
    await expectLater(
      client.list('/dav/secret/'),
      throwsA(predicate((Object e) => e.toString().contains('认证失败'))),
    );
  });

  test('playableUrl 不重复 base 前缀且凭据编码正确', () {
    final client = LuWebDavClient(
      baseUrl: baseUrl,
      user: 'u@x',
      password: 'p#ss',
    );
    final url = client.playableUrl(
      const WebDavEntry(
        name: 'a b.mkv',
        href: '/dav/a b.mkv',
        isDirectory: false,
      ),
    );
    expect(url, contains('/dav/a%20b.mkv'));
    expect(url, isNot(contains('/dav/dav/')));
    expect(url, contains('u%40x:p%23ss@'));
  });
}
