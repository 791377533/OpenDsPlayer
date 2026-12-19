// 播放器三点面板「短剧预载」入口守卫（2026-12-19）：
// 设置页整组搬到播放器面板，紧跟「无缝换集」下方，四项齐全且与设置页
// 同口径读写 Pref / 同一缓存服务。纯源码断言，不依赖渲染。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String src;
  setUpAll(() {
    src = File('lib/plugin/player_kernel/kernel_settings.dart')
        .readAsStringSync();
  });

  test('无缝换集开关之后紧跟短剧预载开关（顺序正确）', () {
    final seamless = src.indexOf("title: const Text('无缝换集'");
    final preload = src.indexOf("title: const Text('短剧预载'");
    expect(seamless, greaterThan(-1), reason: '应有无缝换集开关');
    expect(preload, greaterThan(seamless), reason: '短剧预载应在无缝换集下方');
    // 两个开关之间不应插入其他 title（仅无缝换集条目自身收尾）
    final between = src.substring(seamless, preload);
    expect(
      RegExp(r"title: const Text\('").allMatches(between).length,
      1,
      reason: '无缝换集与短剧预载之间不应夹杂其他条目',
    );
  });

  test('播放器面板四项齐全：开关/时长/大小/清理', () {
    for (final title in [
      '短剧预载',
      '预载时长上限',
      '缓存大小上限',
      '清理短剧预载缓存',
    ]) {
      expect(
        src,
        contains("title: const Text('$title'"),
        reason: '播放器面板应有条目：$title',
      );
    }
  });

  test('与设置页同口径：读写 Pref + 复用缓存服务', () {
    expect(src, contains('Pref.shortDramaPreload = v'));
    expect(src, contains('Pref.shortDramaPreloadMinutes = picked'));
    expect(src, contains('Pref.shortDramaPreloadMaxMb = picked'));
    expect(src, contains('VideoPreloadService.clearCache()'));
    expect(src, contains('VideoPreloadService.cacheSizeBytes()'));
    expect(
      src,
      contains(
        "import 'package:ds_player/services/media/video_preload_service.dart';",
      ),
    );
  });

  test('时长/大小输入 clamp 到与设置页一致的范围', () {
    expect(src, contains('min: 1'));
    expect(src, contains('max: 6000'));
    expect(src, contains('min: 100'));
    expect(src, contains('max: 20480'));
  });
}
