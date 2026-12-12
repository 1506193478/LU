import 'package:flutter_test/flutter_test.dart';

import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/services/discover/library_matcher.dart';

void main() {
  group('LuSpace / LuRadius 令牌', () {
    test('页面边距与行内边距同值（左右对称）', () {
      expect(LuSpace.page, LuSpace.rowH);
    });

    test('分隔线缩进与标题文字左边缘对齐', () {
      expect(
        LuSpace.dividerInset,
        LuSpace.rowH + LuSpace.iconBox + LuSpace.iconGap,
      );
    });

    test('弹层顶栏左右等宽、圆角层级有序', () {
      expect(LuSpace.sheetBarSide, greaterThan(0));
      expect(LuRadius.sheet, greaterThan(LuRadius.group));
      expect(LuRadius.group, greaterThan(LuRadius.card));
      expect(LuRadius.card, greaterThan(LuRadius.field));
    });
  });

  group('LibraryMatcher.matchIn（跨服务器搜索匹配）', () {
    const tmdb = TmdbItem(
      id: 42,
      mediaType: TmdbMediaType.movie,
      title: '测试电影',
      originalTitle: 'Test Movie',
    );

    test('ProviderIds.Tmdb 精确命中', () {
      const hit = EmbyItem(
        id: '1',
        name: '别的名字',
        type: 'Movie',
        providerIds: {'Tmdb': '42'},
      );
      expect(LibraryMatcher.instance.matchIn([hit], tmdb), hit);
    });

    test('标题+年份命中，类型不符不命中', () {
      const series = EmbyItem(id: '2', name: '测试电影', type: 'Series');
      expect(LibraryMatcher.instance.matchIn([series], tmdb), isNull);
      const movie = EmbyItem(id: '3', name: 'Test Movie', type: 'Movie');
      expect(LibraryMatcher.instance.matchIn([movie], tmdb), movie);
    });

    test('空集合返回 null', () {
      expect(LibraryMatcher.instance.matchIn(const [], tmdb), isNull);
    });
  });
}
