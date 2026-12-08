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

  /// 父级 Obx 因 400ms 缓存 ticker 反复重建时，手动跳集的目标分组不能被
  /// currentIndex 冲掉（2026-12-08 详情页实测「弹窗消失但选集页没变化」）。
  group('pageGroupAfterUpdate（跳集分组保持）', () {
    test('当前集不变 → 保持手动跳集后的目标分组（不被重建冲掉）', () {
      expect(
        pageGroupAfterUpdate(
          currentIndex: 2,
          oldCurrentIndex: 2,
          currentPageGroup: 7,
          groupCount: 20,
        ),
        isNull,
      );
    });

    test('当前集真的变化 → 跟随到播放集所在分组', () {
      expect(
        pageGroupAfterUpdate(
          currentIndex: 250,
          oldCurrentIndex: 2,
          currentPageGroup: 7,
          groupCount: 20,
        ),
        5,
      );
    });

    test('剧集变少导致目标组越界 → 钳制到末组；空列表钳到 0', () {
      expect(
        pageGroupAfterUpdate(
          currentIndex: 2,
          oldCurrentIndex: 2,
          currentPageGroup: 19,
          groupCount: 4,
        ),
        3,
      );
      expect(
        pageGroupAfterUpdate(
          currentIndex: 0,
          oldCurrentIndex: 0,
          currentPageGroup: 5,
          groupCount: 0,
        ),
        0,
      );
    });

    test('目标组与当前组相同 → 返回 null（无需重建）', () {
      expect(
        pageGroupAfterUpdate(
          currentIndex: 100,
          oldCurrentIndex: 2,
          currentPageGroup: 2,
          groupCount: 20,
        ),
        isNull,
      );
    });
  });
}
