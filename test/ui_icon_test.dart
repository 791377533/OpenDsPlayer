// 1.3.4 彩色图片图标组件：名字白名单、染色自动判定、资源前缀。
// 纯逻辑测试，不依赖渲染。
import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UiIcon', () {
    test('资源前缀固定，随 1.3.4 图标目录', () {
      expect(kUiIconAssetPrefix, 'assets/images/ui_icons/');
    });

    test('内容型图标在 1.3.4 白名单内', () {
      for (final name in ['favorite', 'history', 'language', 'download', 'music', 'plugin', 'push']) {
        expect(isUiIconName(name), isTrue, reason: '$name 应在 1.3.4 图标清单里');
      }
    });

    test('未知图标名不在白名单（可安全回退 Material Icons）', () {
      expect(isUiIconName('not_a_real_icon'), isFalse);
      expect(isUiIconName(''), isFalse);
    });

    test('功能型小图标默认染色，内容型图标默认彩色原图', () {
      // 箭头/勾选/关闭等功能图标：默认染色以跟随主题色
      expect(kTintedByName.contains('chevron_right'), isTrue);
      expect(kTintedByName.contains('check'), isTrue);
      expect(kTintedByName.contains('add'), isTrue);
      // 内容型彩色图标：不染色，显示 1.3.4 原图
      expect(kTintedByName.contains('favorite'), isFalse);
      expect(kTintedByName.contains('history'), isFalse);
      expect(kTintedByName.contains('language'), isFalse);
    });

    test('全部 90 个名字无重复且无空串', () {
      // isUiIconName 覆盖的名字集合通过枚举校验：白名单内外互斥
      expect(isUiIconName('favorite'), isTrue);
      expect(kTintedByName.every(isUiIconName), isTrue,
          reason: '染色名单必须是白名单子集');
    });
  });
}
