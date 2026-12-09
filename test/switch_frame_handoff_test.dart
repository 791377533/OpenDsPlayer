import 'package:ds_player/services/player/switch_frame_handoff.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-09 换集卡顿回归（用户两段录屏对比坐实）：
///  * 旧版 v1（2057）：videoParams + 固定150ms，静止约0.67s；
///  * 中间版 v2（2148）：params+position 双信号，position 在图片序列/短剧源
///    换集后停在0不推进 → 双信号不齐 → 等 2.4s 总超时，静止2.4s（更卡）；
///  * 本版 v3：单信号 params 驱动 + 120ms settle + 600ms 总超时。
/// position 不是首帧上屏信号，不能做撤帧必要条件。
void main() {
  group('SwitchFrameHandoff 单信号撤帧契约（position 不再做必要条件）', () {
    test('初始状态不 ready', () {
      final h = SwitchFrameHandoff();
      expect(h.paramsReady, isFalse);
      expect(h.ready, isFalse);
    });

    test('videoParams 到达即 ready（尺寸就绪+settle 后撤帧）', () {
      final h = SwitchFrameHandoff()..onParams();
      expect(h.paramsReady, isTrue);
      expect(h.ready, isTrue,
          reason: 'params 到达代表解码器尺寸就绪，留 settle 缓冲即可安全撤帧');
    });

    test('仅 position 输出不到 params 仍不 ready（output 已非必要条件）', () {
      final h = SwitchFrameHandoff()..onOutput();
      expect(h.outputReady, isFalse, reason: 'output 信号被忽略，不能延误撤帧');
      expect(h.paramsReady, isFalse);
      expect(h.ready, isFalse);
    });

    test('position 永不到达也不影响 ready（杜绝 2.4s 卡死回归）', () {
      final h = SwitchFrameHandoff()..onParams();
      // 模拟 position 流沉默：只发 params
      expect(h.ready, isTrue,
          reason: 'v2 卡 2.4s 的根因就是等 position；本版必须 params 单独即可撤');
    });

    test('reset 清空信号（连续换集不串信号）', () {
      final h = SwitchFrameHandoff()..onParams();
      expect(h.ready, isTrue);
      h.reset();
      expect(h.paramsReady, isFalse);
      expect(h.ready, isFalse);
    });

    test('重复 params 幂等', () {
      final h = SwitchFrameHandoff()
        ..onParams()
        ..onParams();
      expect(h.ready, isTrue);
    });
  });

  group('撤帧常量契约', () {
    test('纹理缓冲远短于总超时（正常路径优先于兜底）', () {
      expect(kSwitchFrameSettle < kSwitchFrameMaxHold, isTrue);
    });

    test('settle 在 100~200ms（够纹理换帧又不明显停顿）', () {
      expect(kSwitchFrameSettle.inMilliseconds,
          greaterThanOrEqualTo(100));
      expect(kSwitchFrameSettle.inMilliseconds, lessThanOrEqualTo(200));
    });

    test('总超时压到 1s 内（异常源也不明显卡顿，杜绝 v2 的 2.4s）', () {
      expect(kSwitchFrameMaxHold.inMilliseconds, lessThanOrEqualTo(1000),
          reason: 'v2 用 2400ms 导致实测卡 2.4s，本版必须远短于此');
    });
  });
}
