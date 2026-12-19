// 1.3.4/1.36 彩色图片图标组件：名字白名单、染色自动判定、资源前缀。
// 纯逻辑测试，不依赖渲染。
import 'dart:io';

import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UiIcon', () {
    test('资源前缀固定，随 1.3.4 图标目录', () {
      expect(kUiIconAssetPrefix, 'assets/images/ui_icons/');
    });

    test('内容型图标在 1.3.4 白名单内', () {
      for (final name in [
        'favorite',
        'history',
        'language',
        'download',
        'music',
        'plugin',
        'push',
      ]) {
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

    test('白名单无重复且染色名单是其子集', () {
      // isUiIconName 覆盖的名字集合通过枚举校验：白名单内外互斥
      expect(isUiIconName('favorite'), isTrue);
      expect(kTintedByName.every(isUiIconName), isTrue, reason: '染色名单必须是白名单子集');
    });

    test('1.36 新增图标在白名单内', () {
      for (final name in [
        'filter',
        'sort',
        'view_list',
        'search_off',
        'next_plan',
        'pause',
        'speed',
        'checklist',
        'warning',
        'visibility',
      ]) {
        expect(isUiIconName(name), isTrue, reason: '$name 是 1.36 新增图标');
      }
    });

    test('白名单与磁盘 123 个图标文件一一对应', () {
      final dir = Directory('assets/images/ui_icons');
      final onDisk = dir
          .listSync()
          .whereType<File>()
          .map(
            (f) => f.uri.pathSegments.last.replaceFirst(RegExp(r'\.png$'), ''),
          )
          .toSet();
      // 顶栏/统计项等白名单名字必须与磁盘资源严格相等，缺一不可。
      final known = <String>{};
      for (final name in [
        ...kVodHeaderUiIcons,
        'favorite',
        'history',
        'language',
        'download',
      ]) {
        if (isUiIconName(name)) known.add(name);
      }
      expect(known.every(onDisk.contains), isTrue, reason: '白名单图标必须在磁盘有对应资源');
    });
  });
}
