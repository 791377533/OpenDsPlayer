import 'package:ds_player/services/player/switch_overlay_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08 播放器覆盖层回归：
/// - 桌面不得画「两竖 + 圆形阴影」中央暂停指示器（切集中间冒出来挡画面）；
/// - duration 早于 videoParams 不立刻判纯音频（否则封面失败占位 = 黑屏破图）。
void main() {
  group('shouldShowCentralPauseIndicator', () {
    test('桌面全屏暂停也不显示', () {
      expect(
        shouldShowCentralPauseIndicator(
          isTv: false,
          isFullScreenHost: true,
          paused: true,
          controlsVisible: false,
        ),
        isFalse,
        reason: '桌面 tvLike 只服务键盘焦点，不画 TV 暂停大指示器',
      );
    });

    test('真 TV 全屏暂停且控制栏隐藏才显示', () {
      expect(
        shouldShowCentralPauseIndicator(
          isTv: true,
          isFullScreenHost: true,
          paused: true,
          controlsVisible: false,
        ),
        isTrue,
      );
    });

    test('控制栏可见 / 播放中 / 内嵌态均不显示', () {
      const base = (
        isTv: true,
        isFullScreenHost: true,
        paused: true,
        controlsVisible: false
      );
      expect(
        shouldShowCentralPauseIndicator(
          isTv: base.isTv,
          isFullScreenHost: base.isFullScreenHost,
          paused: base.paused,
          controlsVisible: true,
        ),
        isFalse,
      );
      expect(
        shouldShowCentralPauseIndicator(
          isTv: base.isTv,
          isFullScreenHost: base.isFullScreenHost,
          paused: false,
          controlsVisible: base.controlsVisible,
        ),
        isFalse,
      );
      expect(
        shouldShowCentralPauseIndicator(
          isTv: base.isTv,
          isFullScreenHost: false,
          paused: base.paused,
          controlsVisible: base.controlsVisible,
        ),
        isFalse,
      );
    });
  });

  group('shouldScheduleAudioTrackProbe', () {
    test('duration 早到但视频参数未到：进入保护窗，不立刻铺封面', () {
      expect(
        shouldScheduleAudioTrackProbe(
          hasVideoParams: false,
          loaded: true,
          duration: const Duration(seconds: 43),
        ),
        isTrue,
      );
    });

    test('视频参数到齐：撤销纯音频判定', () {
      expect(
        shouldScheduleAudioTrackProbe(
          hasVideoParams: true,
          loaded: true,
          duration: const Duration(seconds: 43),
        ),
        isFalse,
      );
    });

    test('未 loaded / 时长为 0 不启动计时器', () {
      expect(
        shouldScheduleAudioTrackProbe(
          hasVideoParams: false,
          loaded: false,
          duration: const Duration(seconds: 43),
        ),
        isFalse,
      );
      expect(
        shouldScheduleAudioTrackProbe(
          hasVideoParams: false,
          loaded: true,
          duration: Duration.zero,
        ),
        isFalse,
      );
    });

    test('保护窗长度足以覆盖 HLS 尺寸迟到', () {
      expect(kAudioTrackProbeDelay.inMilliseconds, greaterThanOrEqualTo(1000));
    });
  });
}
