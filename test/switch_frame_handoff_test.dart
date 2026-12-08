import 'package:ds_player/services/player/switch_frame_handoff.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08 MPV 换集「停一下」二次优化回归：
/// 旧实现 videoParams 到达后固定 150ms 撤帧，而 videoParams 只是解码器拿到
/// 尺寸、早于首帧纹理上屏——慢源撤早露黑即用户感知的停顿。
/// 新契约：params + output 双信号齐备才撤帧，让旧画面延续到新画面就绪。
void main() {
  group('SwitchFrameHandoff 过桥帧撤帧双信号契约', () {
    test('初始状态不 ready（无信号不能撤帧）', () {
      final h = SwitchFrameHandoff();
      expect(h.paramsReady, isFalse);
      expect(h.outputReady, isFalse);
      expect(h.ready, isFalse);
    });

    test('仅 videoParams 到达不撤（尺寸到齐但首帧可能未渲染）', () {
      final h = SwitchFrameHandoff()..onParams();
      expect(h.paramsReady, isTrue);
      expect(h.outputReady, isFalse);
      expect(h.ready, isFalse,
          reason: '单一 videoParams 撤早会露黑，必须再等 position 输出');
    });

    test('仅 position 输出到达不撤（先于尺寸属异常源，继续盖住）', () {
      final h = SwitchFrameHandoff()..onOutput();
      expect(h.outputReady, isTrue);
      expect(h.paramsReady, isFalse);
      expect(h.ready, isFalse);
    });

    test('双信号齐备才 ready（旧画面延续到新画面就绪）', () {
      final h = SwitchFrameHandoff()
        ..onParams()
        ..onOutput();
      expect(h.ready, isTrue, reason: 'params + output 齐备即可撤帧');
    });

    test('信号顺序无关：output 先于 params 同样 ready', () {
      final h = SwitchFrameHandoff()
        ..onOutput()
        ..onParams();
      expect(h.ready, isTrue);
    });

    test('reset 清空双信号（连续换集不串信号）', () {
      final h = SwitchFrameHandoff()
        ..onParams()
        ..onOutput();
      expect(h.ready, isTrue);
      h.reset();
      expect(h.paramsReady, isFalse);
      expect(h.outputReady, isFalse);
      expect(h.ready, isFalse,
          reason: 'setFrozenFrame / clearFrozenFrame 会 reset，防止旧集信号误撤新集帧');
    });

    test('重复信号幂等', () {
      final h = SwitchFrameHandoff()
        ..onParams()
        ..onParams()
        ..onOutput()
        ..onOutput();
      expect(h.ready, isTrue);
    });
  });

  group('撤帧常量契约', () {
    test('纹理缓冲短于总超时兜底（正常路径优先于兜底）', () {
      expect(kSwitchFrameSettle < kSwitchFrameMaxHold, isTrue,
          reason: '双信号齐备走极短缓冲撤帧，异常源才落到长超时兜底');
    });

    test('总超时兜底足够覆盖慢源但不永久挂帧', () {
      expect(kSwitchFrameMaxHold.inSeconds, greaterThanOrEqualTo(2));
      expect(kSwitchFrameMaxHold.inSeconds, lessThanOrEqualTo(5));
    });
  });
}
