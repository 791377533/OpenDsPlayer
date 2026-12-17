import 'dart:io';

import 'package:ds_player/plugin/player_kernel/exo_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports, depend_on_referenced_packages
import 'package:video_player_android/src/mix_policy.dart';

/// A2 无缝换集音频焦点修复守卫：
/// 按实例 mixWithOthers 只在显式 true 时覆盖全局；standby 预热实例恒为 true，
/// 避免预热 play() 抢焦点导致换集后 5/8 秒自动暂停。
void main() {
  String readRaw(String rel) {
    final f = File(rel);
    expect(f.existsSync(), isTrue, reason: '缺少文件：$rel');
    return f.readAsStringSync();
  }

  group('按实例混音策略', () {
    test('仅显式 true 覆盖，false/null 沿用全局设置', () {
      expect(resolvePerInstanceMixWithOthers(true), isTrue);
      expect(resolvePerInstanceMixWithOthers(false), isNull);
      expect(resolvePerInstanceMixWithOthers(null), isNull);
    });

    test('standby 预热选项静音混音且保留后台播放', () {
      final options = exoStandbyVideoPlayerOptions();
      expect(options.mixWithOthers, isTrue);
      expect(options.allowBackgroundPlayback, isTrue);
    });

    test('standby 构造实际使用预热选项（防漏改）', () {
      final src = readRaw('lib/plugin/player_kernel/exo_kernel.dart');
      expect(src, contains('videoPlayerOptions: exoStandbyVideoPlayerOptions()'));
    });
  });

  group('A2 全链路口径一致', () {
    test('pigeon 定义 + Dart 生成码 + Kotlin 生成码均带 mixWithOthers', () {
      final pigeon = readRaw(
        'third_party/video_player_android/pigeons/messages.dart',
      );
      expect(pigeon, contains('bool? mixWithOthers;'));

      final dartGenerated = readRaw(
        'third_party/video_player_android/lib/src/messages.g.dart',
      );
      expect(dartGenerated, contains('this.mixWithOthers,'));
      expect(dartGenerated, contains('mixWithOthers: result[5] as bool?,'));

      final kotlinGenerated = readRaw(
        'third_party/video_player_android/android/src/main/kotlin/'
        'io/flutter/plugins/videoplayer/Messages.kt',
      );
      expect(kotlinGenerated, contains('val mixWithOthers: Boolean? = null'));
      expect(
        kotlinGenerated,
        contains('val mixWithOthers = pigeonVar_list[5] as Boolean?'),
      );
    });

    test('Dart 插件层透传 + 原生按实例应用', () {
      final dart = readRaw(
        'third_party/video_player_android/lib/src/android_video_player.dart',
      );
      expect(
        dart,
        contains(
          'mixWithOthers: resolvePerInstanceMixWithOthers(',
        ),
      );

      final java = readRaw(
        'third_party/video_player_android/android/src/main/java/'
        'io/flutter/plugins/videoplayer/VideoPlayerPlugin.java',
      );
      expect(
        java,
        contains(
          'resolveMixWithOthers(options.getMixWithOthers(), '
          'sharedOptions.mixWithOthers)',
        ),
      );
      // 两个 create 入口都必须按实例应用
      expect(
        java.split(
          'resolveMixWithOthers(options.getMixWithOthers(), '
          'sharedOptions.mixWithOthers)',
        ).length,
        3,
      );
    });
  });
}
