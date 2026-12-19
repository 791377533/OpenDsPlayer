// 搜索/历史/收藏三页顶栏图标迁移到 1.36 彩色图标 + 页内搜索入口。
// 纯函数 + 源码断言，防漏改。
import 'dart:io';

import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('uiIconForLayout 布局→1.36 图标', () {
    test('grid/list/still 有 1.36 彩色图，其余回退矢量', () {
      expect(uiIconForLayout('grid'), 'grid_view');
      expect(uiIconForLayout('list'), 'view_list');
      expect(uiIconForLayout('still'), 'smart_display');
      for (final name in [
        'posterLarge',
        'compact',
        'text',
        'wide',
        'unknown',
      ]) {
        expect(uiIconForLayout(name), isNull, reason: '$name 应回退 Material');
      }
    });

    test('映射出的图标均在白名单内', () {
      for (final name in ['grid', 'list', 'still']) {
        expect(isUiIconName(uiIconForLayout(name)!), isTrue);
      }
    });
  });

  group('三页顶栏图标与页内搜索入口', () {
    late String history;
    late String favorite;
    late String search;
    setUpAll(() {
      history = File('lib/pages/history/history_page.dart').readAsStringSync();
      favorite = File('lib/pages/favorite/favorite_page.dart')
          .readAsStringSync();
      search = File('lib/pages/search/search_page.dart').readAsStringSync();
    });

    // 源码断言用正则容忍 dart format 把 UiIcon 参数换行。
    bool usesIcon(String src, String name) =>
        RegExp("UiIcon\\(\\s*'$name'").hasMatch(src);

    test('历史页顶栏：布局/删除用 1.36 彩色图标', () {
      expect(usesIcon(history, 'grid_view'), isTrue);
      expect(usesIcon(history, 'delete'), isTrue);
    });

    test('收藏页顶栏：布局/删除用 1.36 彩色图标', () {
      expect(usesIcon(favorite, 'grid_view'), isTrue);
      expect(usesIcon(favorite, 'delete'), isTrue);
    });

    test('搜索页顶栏：指定搜索源用 1.36 filter 图标', () {
      expect(usesIcon(search, 'filter'), isTrue);
    });

    test('历史页与收藏页都有页内搜索入口与过滤', () {
      expect(history, contains('搜索历史'));
      expect(favorite, contains('搜索收藏'));
      for (final src in [history, favorite]) {
        expect(src, contains('_searchOpen'), reason: '应有搜索展开状态');
        expect(src, contains('_searchQuery'), reason: '应有搜索关键字');
        expect(src, contains('filterEntriesByQuery'), reason: '应过滤本页列表');
        expect(usesIcon(src, 'search'), isTrue, reason: '搜索按钮用 1.36 图标');
      }
    });

    test('三页图标均缺图回退 Material（零白屏）', () {
      for (final src in [history, favorite, search]) {
        expect(src, contains('fallback:'), reason: '应保留矢量回退');
      }
    });
  });
}
