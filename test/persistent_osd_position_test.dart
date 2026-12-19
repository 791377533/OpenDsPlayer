// 常驻屏显四角位置：红字点击循环、非法值回落、旧用户默认分配。
// 纯逻辑测试，不依赖播放器/平台通道。
import 'package:ds_player/plugin/player_kernel/widgets/persistent_osd_position.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OsdPosition', () {
    test('点击按 左下 → 左上 → 右上 → 右下 循环', () {
      expect(OsdPosition.next(OsdPosition.bottomLeft), OsdPosition.topLeft);
      expect(OsdPosition.next(OsdPosition.topLeft), OsdPosition.topRight);
      expect(OsdPosition.next(OsdPosition.topRight), OsdPosition.bottomRight);
      expect(OsdPosition.next(OsdPosition.bottomRight), OsdPosition.bottomLeft);
    });

    test('非法/空值回落右上后再前进', () {
      expect(OsdPosition.normalize(null), OsdPosition.topRight);
      expect(OsdPosition.normalize('unknown'), OsdPosition.topRight);
      expect(OsdPosition.next('unknown'), OsdPosition.bottomRight);
    });

    test('中文标签与四项一一对应', () {
      expect(OsdPosition.label(OsdPosition.bottomLeft), '左下');
      expect(OsdPosition.label(OsdPosition.topLeft), '左上');
      expect(OsdPosition.label(OsdPosition.topRight), '右上');
      expect(OsdPosition.label(OsdPosition.bottomRight), '右下');
    });

    test('底部两角上移一行：内边距比顶部大且随字号自适应', () {
      // 顶部贴边保持 4；底部让出「一行」(字号 + 8)，默认字号 12 → 20
      expect(OsdPosition.topInset, 4);
      expect(OsdPosition.bottomInset(12), 20);
      expect(OsdPosition.bottomInset(12), greaterThan(OsdPosition.topInset));
      // 字号越大让位越多，避免大字压到贴底进度条（高 14）
      expect(
        OsdPosition.bottomInset(24),
        greaterThan(OsdPosition.bottomInset(12)),
      );
      expect(OsdPosition.bottomInset(8), greaterThanOrEqualTo(14));
    });

    test('手机横屏时隐藏设置页说明文字（纯函数宽高判定）', () {
      // 横屏：宽 > 高 → 隐藏说明；竖屏：高 > 宽 → 保留说明
      expect(OsdPosition.hideHintInLandscape(1080, 540), isTrue);
      expect(OsdPosition.hideHintInLandscape(540, 1080), isFalse);
      expect(OsdPosition.hideHintInLandscape(800, 800), isFalse);
    });

    test('旧用户无偏好时按默认四角分配，坏值回落该项默认', () {
      final resolved = OsdPosition.resolve(const {});
      expect(resolved.length, 6);
      expect(resolved['title'], OsdPosition.topLeft);
      expect(resolved['progress'], OsdPosition.bottomLeft);
      expect(resolved['speed'], OsdPosition.bottomRight);
      expect(resolved['clock'], OsdPosition.topRight);

      final partial = OsdPosition.resolve(const {'title': 'bottomRight'});
      expect(partial['title'], OsdPosition.bottomRight);
      expect(partial['netSpeed'], OsdPosition.topRight);
    });
  });
}
