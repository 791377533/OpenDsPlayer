import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('KernelId 序列化（.name 与历史 Pref 值 mpv/exo 零迁移）', () {
    test('name 序列化', () {
      expect(KernelId.mpv.name, 'mpv');
      expect(KernelId.exo.name, 'exo');
      expect(KernelId.ijk.name, 'ijk');
    });

    test('parse：合法值原样还原', () {
      expect(KernelId.parse('mpv'), KernelId.mpv);
      expect(KernelId.parse('exo'), KernelId.exo);
      expect(KernelId.parse('ijk'), KernelId.ijk);
    });

    test('parse：未知旧值/null 防御性回退平台缺省（VM 测试 = 桌面 = mpv）', () {
      expect(KernelId.parse('exoplayer'), KernelId.platformDefault());
      expect(KernelId.parse(''), KernelId.platformDefault());
      expect(KernelId.parse(null), KernelId.platformDefault());
    });

    test('parseOrNull：严格解析不回退（诊断会话「无内核」语义）', () {
      expect(KernelId.parseOrNull('mpv'), KernelId.mpv);
      expect(KernelId.parseOrNull('exoplayer'), isNull);
      expect(KernelId.parseOrNull(null), isNull);
    });
  });

  group('KernelId.platformDefault（平台-内核矩阵单一事实源）', () {
    test('全平台缺省 MPV（2026-12-07 画质诉求：MPV 才有 Anime4K 超分）', () {
      // 插件缺失/ABI 不支持时 KernelFactory 仍自动回退 exo（Windows=MDK），
      // 这里只断言「偏好缺省」，回退是运行时行为、不改 platformDefault。
      expect(PlatformUtils.isDesktop, isTrue);
      expect(KernelId.platformDefault(), KernelId.mpv);
    });

    test('展示名口径（平台映射：Windows exo=MDK）', () {
      expect(KernelId.mpv.label, 'MPV');
      // VM 测试环境 = Windows → exo 通道由 fvp(MDK) 驱动
      expect(KernelId.exo.label, 'MDK');
      expect(KernelId.ijk.label, 'IJK');
    });
  });
}
