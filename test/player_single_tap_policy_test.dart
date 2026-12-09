import 'package:ds_player/services/player/single_tap_policy.dart';
import 'package:ds_player/utils/tv_keys.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-09 用户三项诉求的纯逻辑回归：
///  1) 单击中间=播放暂停、两侧=切控制栏；
///  2) 空格键纳入播放暂停键集合；
///  3) （超分记忆由 mpv setShader 写盘，见 storage 测试契约）
void main() {
  group('单击分区策略（双击播放暂停改单击）', () {
    test('中间 1/2 单击=播放暂停', () {
      expect(singleTapActionOf(dx: 540, width: 1080, locked: false),
          SingleTapAction.togglePlay);
      expect(singleTapActionOf(dx: 270, width: 1080, locked: false),
          SingleTapAction.togglePlay); // 恰 1/4 归中间
      expect(singleTapActionOf(dx: 809, width: 1080, locked: false),
          SingleTapAction.togglePlay); // 3/4 前仍中间
    });

    test('两侧 1/4 单击=显示/隐藏控制栏（保留唤出能力）', () {
      expect(singleTapActionOf(dx: 100, width: 1080, locked: false),
          SingleTapAction.toggleControls);
      expect(singleTapActionOf(dx: 810, width: 1080, locked: false),
          SingleTapAction.toggleControls); // 恰 3/4 归右侧
      expect(singleTapActionOf(dx: 1000, width: 1080, locked: false),
          SingleTapAction.toggleControls);
    });

    test('锁定时任意位置只切控制栏（露出解锁钮，不播放暂停）', () {
      expect(singleTapActionOf(dx: 540, width: 1080, locked: true),
          SingleTapAction.toggleControls);
      expect(singleTapActionOf(dx: 100, width: 1080, locked: true),
          SingleTapAction.toggleControls);
    });

    test('宽度未就绪兜底中间（锁定时仍切控制栏）', () {
      expect(singleTapActionOf(dx: 100, width: 0, locked: false),
          SingleTapAction.togglePlay);
      expect(singleTapActionOf(dx: 100, width: 0, locked: true),
          SingleTapAction.toggleControls);
    });

    test('直播源跳过播放暂停：策略层之外由调用方守卫', () {
      // isLive 时调用方不走 togglePlay 分支（见 touch_gesture_layer），
      // 纯策略无需感知——此处锁定契约不被误改。
      expect(singleTapActionOf(dx: 540, width: 1080, locked: false),
          SingleTapAction.togglePlay);
    });
  });

  group('空格键播放暂停', () {
    test('空格纳入播放暂停键集合', () {
      expect(TvKeys.isPlayPause(LogicalKeyboardKey.space), isTrue);
      expect(TvKeys.isPlayPause(LogicalKeyboardKey.mediaPlayPause), isTrue);
    });

    test('空格不被误判为方向/确认键', () {
      expect(TvKeys.isOk(LogicalKeyboardKey.space), isFalse);
      expect(TvKeys.isLeft(LogicalKeyboardKey.space), isFalse);
    });
  });
}
