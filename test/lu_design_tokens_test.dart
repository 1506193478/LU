import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/theme/rex_design.dart';
import 'package:XL/utils/immersive_theme.dart';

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

  group('浅色表面不再是白卡', () {
    void expectBlueGreySurface(Color color, {required double maxLuminance}) {
      expect(color.computeLuminance(), lessThan(maxLuminance));
      // 蓝通道必须明显高于红通道，避免退回低色度近白灰。
      expect(color.b - color.r, greaterThan(0.04));
    }

    test('LU / Rex 浅色令牌保持蓝灰材质', () {
      expectBlueGreySurface(LuSurfacePalette.lightPage, maxLuminance: 0.78);
      expectBlueGreySurface(LuSurfacePalette.lightGlassTop, maxLuminance: 0.78);
      for (final color in [
        LuSurfacePalette.lightCard,
        LuSurfacePalette.lightRaised,
        LuSurfacePalette.lightSunken,
        LuSurfacePalette.lightGlassBottom,
        RexPalette.light.surface,
        RexPalette.light.surfaceRaised,
        RexPalette.light.surfaceSunken,
        RexPalette.light.pill,
      ]) {
        expectBlueGreySurface(color, maxLuminance: 0.72);
      }
    });

    test('Material 浅色主题和动态容器不漏近白表面', () {
      final theme = buildImmersiveTheme(
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.white,
          brightness: Brightness.light,
        ),
      );
      final scheme = theme.colorScheme;

      expectBlueGreySurface(theme.scaffoldBackgroundColor, maxLuminance: 0.78);
      expectBlueGreySurface(theme.cardTheme.color!, maxLuminance: 0.72);
      for (final color in [
        scheme.surface,
        scheme.surfaceDim,
        scheme.surfaceContainerLowest,
        scheme.surfaceContainerLow,
        scheme.surfaceContainer,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
        scheme.primaryContainer,
        scheme.secondaryContainer,
        scheme.tertiaryContainer,
        scheme.errorContainer,
      ]) {
        expect(color.computeLuminance(), lessThan(0.72));
      }
      expectBlueGreySurface(scheme.surfaceBright, maxLuminance: 0.78);
      expect(theme.dialogTheme.backgroundColor, scheme.surfaceContainerLow);
      expect(
        theme.bottomSheetTheme.backgroundColor,
        scheme.surfaceContainerLow,
      );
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
