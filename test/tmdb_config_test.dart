import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/tmdb/tmdb_config.dart';

void main() {
  group('TmdbConfig 内置默认值', () {
    test('全部留空走内置接口/代理/图片代理与内置 Key', () {
      const config = TmdbConfig();
      expect(config.apiBaseUrl, 'https://api.themoviedb.org/3');
      expect(config.apiProxyUrl, 'https://api.tmdb.org');
      expect(config.imageProxyUrl, 'https://images.tmdb.org/t/p');
      // 请求走代理域名 + 接口路径。
      expect(config.requestBaseUrl, 'https://api.tmdb.org/3');
      expect(config.usesBuiltInKey, isTrue);
      // 内置 Key 形态为 32 位十六进制 v3 Key（不校验具体值）。
      expect(config.apiKey, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(config.isBearerToken, isFalse);
    });

    test('图片 URL 拼内置图片代理', () {
      const config = TmdbConfig();
      expect(
        config.imageUrl('/a.jpg'),
        'https://images.tmdb.org/t/p/w342/a.jpg',
      );
      expect(
        config.imageUrl('a.jpg', size: 'w780'),
        'https://images.tmdb.org/t/p/w780/a.jpg',
      );
      expect(config.imageUrl(null), isNull);
      expect(config.imageUrl(''), isNull);
    });
  });

  group('TmdbConfig 自定义覆盖', () {
    test('自定义 Key/接口/代理/图片代理全部覆盖内置', () {
      const config = TmdbConfig(
        customApiKey: 'my-own-key',
        customApiBaseUrl: 'https://example.com/tmdb/3/',
        customApiProxyUrl: 'https://proxy.example.com/',
        customImageProxyUrl: 'https://img.example.com/t/p/',
      );
      expect(config.apiKey, 'my-own-key');
      expect(config.usesBuiltInKey, isFalse);
      expect(config.apiBaseUrl, 'https://example.com/tmdb/3');
      expect(config.requestBaseUrl, 'https://proxy.example.com/tmdb/3');
      expect(
        config.imageUrl('/a.jpg'),
        'https://img.example.com/t/p/w342/a.jpg',
      );
    });

    test('代理已带接口路径时不重复拼接', () {
      const config = TmdbConfig(customApiProxyUrl: 'https://api.tmdb.org/3');
      expect(config.requestBaseUrl, 'https://api.tmdb.org/3');
    });

    test('代理填 - 关闭代理直连接口地址', () {
      const config = TmdbConfig(customApiProxyUrl: '-');
      expect(config.apiProxyUrl, isNull);
      expect(config.requestBaseUrl, 'https://api.themoviedb.org/3');
    });

    test('v4 Token 形态识别为 Bearer', () {
      const config = TmdbConfig(customApiKey: 'aaa.bbb.ccc');
      expect(config.isBearerToken, isTrue);
    });

    test('清空自定义回落内置（空字符串等同未填）', () {
      const config = TmdbConfig(
        customApiKey: '  ',
        customApiBaseUrl: '',
        customApiProxyUrl: '',
        customImageProxyUrl: '',
      );
      expect(config.usesBuiltInKey, isTrue);
      expect(config.requestBaseUrl, 'https://api.tmdb.org/3');
      expect(config.imageProxyUrl, 'https://images.tmdb.org/t/p');
    });

    test('无效自定义地址忽略并回落内置', () {
      const config = TmdbConfig(
        customApiBaseUrl: 'not a url',
        customApiProxyUrl: 'ftp://proxy.example.com',
        customImageProxyUrl: 'images.tmdb.org/t/p',
      );
      expect(config.apiBaseUrl, TmdbConfig.defaultApiBaseUrl);
      expect(config.apiProxyUrl, TmdbConfig.defaultApiProxyUrl);
      expect(config.imageProxyUrl, TmdbConfig.defaultImageProxyUrl);
    });
  });

  group('TmdbConfig 图片 URL 改写', () {
    test('已存的 TMDB 图片 URL 改写到当前图片代理', () {
      const config = TmdbConfig(
        customImageProxyUrl: 'https://img.example.com/t/p',
      );
      expect(
        config.rewriteImageUrl('https://image.tmdb.org/t/p/w342/a.jpg'),
        'https://img.example.com/t/p/w342/a.jpg',
      );
      expect(
        config.rewriteImageUrl('https://images.tmdb.org/t/p/w780/b.jpg'),
        'https://img.example.com/t/p/w780/b.jpg',
      );
    });

    test('非 TMDB 图片原样返回', () {
      const config = TmdbConfig();
      const emby = 'https://emby.example.com/Items/1/Images/Primary';
      expect(config.rewriteImageUrl(emby), emby);
      expect(config.rewriteImageUrl(null), isNull);
    });
  });

  group('TmdbConfig 地址校验', () {
    test('normalizeUrl 去尾斜杠并拒绝无效地址', () {
      expect(TmdbConfig.normalizeUrl(' https://a.com/x// '), 'https://a.com/x');
      expect(TmdbConfig.normalizeUrl(''), isNull);
      expect(TmdbConfig.normalizeUrl('a.com'), isNull);
      expect(TmdbConfig.normalizeUrl('ftp://a.com'), isNull);
    });

    test('isValidCustomUrl 空与 - 视为有效', () {
      expect(TmdbConfig.isValidCustomUrl(''), isTrue);
      expect(TmdbConfig.isValidCustomUrl('-', allowDisable: true), isTrue);
      expect(TmdbConfig.isValidCustomUrl('-'), isFalse);
      expect(TmdbConfig.isValidCustomUrl('https://a.com'), isTrue);
      expect(TmdbConfig.isValidCustomUrl('nope'), isFalse);
    });
  });
}
