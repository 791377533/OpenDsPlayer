import 'dart:math';

import 'package:ds_player/pages/child_lock/child_lock_controller.dart';
import 'package:ds_player/pages/child_lock/widgets/seven_segment_lock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 童锁（docs/ui/CHILD-LOCK-DESIGN.md §10 测试点）
void main() {
  group('段位映射表（§4 逐项全等）', () {
    const expected = <int, Set<String>>{
      0: {'a', 'b', 'c', 'd', 'e', 'f'},
      1: {'b', 'c'},
      2: {'a', 'b', 'g', 'e', 'd'},
      3: {'a', 'b', 'g', 'c', 'd'},
      4: {'f', 'g', 'b', 'c'},
      5: {'a', 'f', 'g', 'c', 'd'},
      6: {'a', 'f', 'g', 'e', 'c', 'd'},
      7: {'a', 'b', 'c'},
      8: {'a', 'b', 'c', 'd', 'e', 'f', 'g'},
      9: {'a', 'b', 'c', 'd', 'f', 'g'},
    };

    test('10 个数字的段集合与设计表一一对应', () {
      expect(kDigitSegments.length, 10);
      for (var d = 0; d <= 9; d++) {
        expect(kDigitSegments[d], equals(expected[d]), reason: '数字 $d 段位不符');
      }
    });

    test('段名合法性与 8 号满段', () {
      for (final segs in kDigitSegments.values) {
        expect(segs.every(kSegmentNames.contains), isTrue);
      }
      expect(kDigitSegments[8], equals(kSegmentNames.toSet()));
    });

    test('segmentsOf 未知数字返回空集', () {
      expect(segmentsOf(10), isEmpty);
      expect(segmentsOf(-1), isEmpty);
    });
  });

  group('判定 isSegmentSetCorrect', () {
    test('恰好等 → 通过', () {
      expect(isSegmentSetCorrect({'b', 'c'}, 1), isTrue);
      expect(isSegmentSetCorrect(segmentsOf(5), 5), isTrue);
      expect(isSegmentSetCorrect(segmentsOf(8), 8), isTrue);
    });

    test('少一段 / 多一段 / 空集 / 全亮 → 一律判错', () {
      expect(isSegmentSetCorrect({'b'}, 1), isFalse);
      expect(isSegmentSetCorrect({'a', 'b', 'c'}, 1), isFalse);
      expect(isSegmentSetCorrect(<String>{}, 1), isFalse); // 初始全灭必错
      expect(isSegmentSetCorrect(kSegmentNames.toSet(), 8), isTrue);
      expect(isSegmentSetCorrect(kSegmentNames.toSet(), 1), isFalse);
      expect(isSegmentSetCorrect(<String>{}, 8), isFalse);
    });
  });

  group('ChildLockController', () {
    test('初始全灭，不预亮任何段（不泄题）', () {
      final c = ChildLockController(target: 5);
      expect(c.target, 5);
      expect(c.lit, isEmpty);
      expect(c.isEmpty, isTrue);
      expect(c.verify(), isFalse);
    });

    test('toggle 逐段点亮/熄灭，clear 复位', () {
      final c = ChildLockController(target: 5);
      for (final seg in segmentsOf(5)) {
        c.toggle(seg);
      }
      expect(c.isEmpty, isFalse);
      expect(c.verify(), isTrue);
      // 再点一次 a → 变少一段 → 判错
      c.toggle('a');
      expect(c.verify(), isFalse);
      c.toggle('a');
      expect(c.verify(), isTrue);
      c.clear();
      expect(c.lit, isEmpty);
    });

    test('未知段名静默忽略（不污染集合）', () {
      final c = ChildLockController(target: 1);
      for (final bad in ['h', '']) {
        c.toggle(bad);
      }
      expect(c.lit, isEmpty);
    });

    test('0 与 9 号数字往返判定', () {
      for (final digit in [0, 9]) {
        final c = ChildLockController(target: digit);
        segmentsOf(digit).forEach(c.toggle);
        expect(c.verify(), isTrue, reason: '数字 $digit');
      }
    });

    test('randomDigit 落在 0–9 且不恒为定值', () {
      final rng = Random(20260910);
      final seen = <int>{};
      for (var i = 0; i < 200; i++) {
        final d = randomDigit(rng);
        expect(d, inInclusiveRange(0, 9));
        seen.add(d);
      }
      expect(seen.length, greaterThan(3)); // 伪随机抽样应覆盖多值
    });
  });

  group('SevenSegmentLock 组件', () {
    Future<void> pump(WidgetTester t, Widget child) async {
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          home: Material(child: Center(child: child)),
        ),
      );
    }

    testWidgets('七段齐备，初始全灭（lit 为空）', (t) async {
      await pump(
        t,
        SevenSegmentLock(lit: const <String>{}, onToggle: (_) {}),
      );
      for (final seg in kSegmentNames) {
        expect(find.byKey(ValueKey('seg_$seg')), findsOneWidget);
      }
    });

    testWidgets('点段触发 onToggle 并回传段名', (t) async {
      final tapped = <String>[];
      await pump(
        t,
        SevenSegmentLock(lit: const <String>{}, onToggle: tapped.add),
      );
      await t.tap(find.byKey(const ValueKey('seg_a')));
      await t.tap(find.byKey(const ValueKey('seg_g')));
      expect(tapped, ['a', 'g']);
    });

    testWidgets('受控组件：lit 与目标一致时（宿主状态）可反复切换', (t) async {
      // 宿主态：用 StatefulBuilder 模拟真实用法（受控重建）
      final lit = <String>{};
      const target = 1; // b + c
      await pump(
        t,
        StatefulBuilder(
          builder: (context, setState) => SevenSegmentLock(
            lit: lit,
            onToggle: (seg) => setState(() {
              if (!lit.remove(seg)) lit.add(seg);
            }),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('seg_b')));
      await t.tap(find.byKey(const ValueKey('seg_c')));
      expect(isSegmentSetCorrect(lit, target), isTrue);
      // 多点一段 → 判错
      await t.tap(find.byKey(const ValueKey('seg_a')));
      expect(isSegmentSetCorrect(lit, target), isFalse);
    });
  });
}
