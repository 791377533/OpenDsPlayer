import 'package:ds_player/models/common/super_resolution_type.dart';
import 'package:flutter_test/flutter_test.dart';

/// 超分真实生效档位锁（2026-12-08 卡顿修复）。
///
/// 背景：该 m3u8 的 386 个分片全是 1920×1080 JPG 图片序列，日志显示
/// 「硬件渲染: off」。软件渲染下 Anime4K 的 CNN 卷积 shader 走 CPU，
/// 逐像素卷积必然卡顿——效率档 lite 链仍有 7 个 CNN shader，所以
/// 「选效率没起作用」。软渲时一律抑制为 disable，偏好不改写。
void main() {
  group('effectiveSuperResolutionOf', () {
    test('软件渲染：任何偏好都抑制为禁用', () {
      for (final pref in SuperResolutionType.values) {
        expect(
          effectiveSuperResolutionOf(pref, hwRender: false),
          SuperResolutionType.disable,
          reason: '软渲下 $pref 的 CNN 卷积走 CPU 必卡，必须禁用',
        );
      }
    });

    test('硬件渲染：放行用户偏好档位', () {
      expect(
        effectiveSuperResolutionOf(SuperResolutionType.efficiency,
            hwRender: true),
        SuperResolutionType.efficiency,
      );
      expect(
        effectiveSuperResolutionOf(SuperResolutionType.quality, hwRender: true),
        SuperResolutionType.quality,
      );
      expect(
        effectiveSuperResolutionOf(SuperResolutionType.disable, hwRender: true),
        SuperResolutionType.disable,
      );
      expect(
        effectiveSuperResolutionOf(SuperResolutionType.fsr, hwRender: true),
        SuperResolutionType.fsr,
        reason: 'FSR 是轻量空间超分，硬渲下应放行用户偏好',
      );
    });

    test('FSR 档位追加在末尾，既有 Pref index 0/1/2 不变', () {
      expect(SuperResolutionType.disable.index, 0);
      expect(SuperResolutionType.efficiency.index, 1);
      expect(SuperResolutionType.quality.index, 2);
      expect(SuperResolutionType.fsr.index, 3);
    });
  });
}
