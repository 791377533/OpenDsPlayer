import 'package:ds_player/pages/detail/episode_panel.dart';
import 'package:flutter_test/flutter_test.dart';

/// 「123 跳集」输入解析锁（2026-12-08 用户需求：点 123 输入数字立即定位）。
/// 纯函数：1-based 显示值 → 0-based 索引，非法输入返回 null。
void main() {
  group('parseEpisodeJumpInput', () {
    const total = 383;

    test('合法集数 → 0-based 索引', () {
      expect(parseEpisodeJumpInput('1', total), 0);
      expect(parseEpisodeJumpInput('373', total), 372);
      expect(parseEpisodeJumpInput('383', total), 382);
      expect(parseEpisodeJumpInput(' 200 ', total), 199);
    });

    test('越界（<1 / >total）→ null', () {
      expect(parseEpisodeJumpInput('0', total), isNull);
      expect(parseEpisodeJumpInput('-1', total), isNull);
      expect(parseEpisodeJumpInput('384', total), isNull);
    });

    test('非数字 / 空 → null', () {
      expect(parseEpisodeJumpInput('', total), isNull);
      expect(parseEpisodeJumpInput('   ', total), isNull);
      expect(parseEpisodeJumpInput('abc', total), isNull);
      expect(parseEpisodeJumpInput('1.5', total), isNull);
    });

    test('定位第 373 集落在 351-383 分组（kEpisodePageSize=50）', () {
      final idx = parseEpisodeJumpInput('373', total)!;
      expect(idx ~/ kEpisodePageSize, 7);
      expect(7 * kEpisodePageSize, 350);
    });
  });
}
