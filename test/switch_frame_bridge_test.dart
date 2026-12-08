import 'package:ds_player/services/player/switch_frame_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-12-08 换集黑屏竞态回归：
/// 旧实现宿主异步抓帧，与内核 setDataSource 的 clearFrozenFrame /
/// firstFrameAt=null 竞态，过桥帧从未真正显示（换集黑屏持续存在）。
/// 新契约：宿主只预约，内核 open() 前消费抓帧——取用即清、一次切集一帧。
void main() {
  group('SwitchFrameBridge 切集过桥预约契约', () {
    test('无预约时消费返回 false（首次起播不抓帧，零开销）', () {
      final bridge = SwitchFrameBridge();
      expect(bridge.consume(), isFalse);
      expect(bridge.pending, isFalse);
    });

    test('预约后消费一次返回 true，且取用即清', () {
      final bridge = SwitchFrameBridge()..request();
      expect(bridge.pending, isTrue);
      expect(bridge.consume(), isTrue,
          reason: '内核 open() 前应抓一帧旧画面盖住黑底');
      expect(bridge.pending, isFalse);
      expect(bridge.consume(), isFalse,
          reason: '一次切集只抓一帧，杜绝旧帧残留覆盖新集画面');
    });

    test('重复预约幂等：多次 request 仍只消费一次', () {
      final bridge = SwitchFrameBridge()
        ..request()
        ..request()
        ..request();
      expect(bridge.consume(), isTrue);
      expect(bridge.consume(), isFalse);
    });

    test('cancel 丢弃预约（投屏接管/切集取消不本地起播）', () {
      final bridge = SwitchFrameBridge()..request();
      expect(bridge.pending, isTrue);
      bridge.cancel();
      expect(bridge.pending, isFalse);
      expect(bridge.consume(), isFalse);
    });

    test('消费后可再次预约（连续换集，每集独立抓帧）', () {
      final bridge = SwitchFrameBridge()..request();
      expect(bridge.consume(), isTrue);
      bridge.request();
      expect(bridge.consume(), isTrue);
      expect(bridge.consume(), isFalse);
    });
  });
}
