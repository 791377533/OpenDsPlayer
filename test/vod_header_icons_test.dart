// 点播页顶栏图标迁移到 1.3.4 彩色图标：清单合法性 + 调用点防漏。
// 纯逻辑 + 源码断言，不依赖渲染。
import 'dart:io';

import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('点播页顶栏 1.3.4 图标', () {
    test('顶栏图标名全部在 1.3.4 白名单内（资源存在）', () {
      for (final name in kVodHeaderUiIcons) {
        expect(isUiIconName(name), isTrue,
            reason: '$name 应有对应的 1.3.4 图标资源');
      }
    });

    test('顶栏六个入口齐全：布局/搜索/动作/推送/收藏/历史', () {
      expect(
        kVodHeaderUiIcons,
        orderedEquals([
          'grid_view',
          'search',
          'bolt',
          'favorite',
          'history',
          'push',
        ]),
      );
    });

    test('顶栏图标为内容型，不进入染色名单（显示彩色原图）', () {
      for (final name in kVodHeaderUiIcons) {
        expect(kTintedByName.contains(name), isFalse,
            reason: '$name 应显示 1.3.4 彩色原图而非染色');
      }
    });

    test('vod_page 顶栏六个入口都传了 uiIcon，无遗漏', () {
      final src = File('lib/pages/vod/vod_page.dart').readAsStringSync();
      // 定位 _headerActions 方法体（截止到 _openFavorite 注释）
      final start = src.indexOf('Widget _headerActions(');
      final end = src.indexOf('void _openFavorite()');
      expect(start, greaterThan(-1));
      expect(end, greaterThan(start));
      final body = src.substring(start, end);
      for (final name in kVodHeaderUiIcons) {
        expect(
          body.contains("uiIcon: '$name'"),
          isTrue,
          reason: '顶栏应传 uiIcon: $name，否则该图标仍是 Material 风格',
        );
      }
      // 六个入口 = 六处 uiIcon 传参（筛选入口无对应资源，保持矢量）
      final count = RegExp(r"uiIcon: '").allMatches(body).length;
      expect(count, kVodHeaderUiIcons.length);
    });

    test('_headerBtn 缺图时回退 Material 图标（零白屏）', () {
      final src = File('lib/pages/vod/vod_page.dart').readAsStringSync();
      expect(src, contains('fallback: icon'));
    });
  });
}
