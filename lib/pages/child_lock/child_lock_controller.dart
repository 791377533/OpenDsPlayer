import 'dart:math';

/// 童锁七段段位定义与判定（纯逻辑，零 Flutter 依赖 → 可离线单测）。
/// 设计文档：docs/ui/CHILD-LOCK-DESIGN.md §4
///
/// 段位命名（标准七段）：
/// ```
///       ┌── a ──┐
///       f       b
///       ├── g ──┤
///       e       c
///       └── d ──┘
/// ```
const Map<int, Set<String>> kDigitSegments = <int, Set<String>>{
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

/// 全部段位名（a–g），用于命中校验与组件渲染顺序
const List<String> kSegmentNames = <String>['a', 'b', 'c', 'd', 'e', 'f', 'g'];

/// 数字 → 应点亮段集合（未知数字返回空集）
Set<String> segmentsOf(int digit) =>
    kDigitSegments[digit] ?? const <String>{};

/// 点亮集合是否恰好等于目标数字的段集合（多一段/少一段/空集都算错）
bool isSegmentSetCorrect(Set<String> lit, int digit) {
  final want = segmentsOf(digit);
  return lit.length == want.length && want.every(lit.contains);
}

/// 随机目标数字 0–9（可注入 Random 便于测试固定）
int randomDigit([Random? rng]) => (rng ?? Random()).nextInt(10);

/// 锁页状态机（纯 Dart，无框架耦合 → 可离线单测）。
/// 初始态：**全灭**，不预亮任何段（预亮正确答案等于泄题）。
class ChildLockController {
  ChildLockController({int? target, Random? rng})
    : target = target ?? randomDigit(rng);

  /// 本次启动的目标数字 0–9
  final int target;

  /// 已点亮段集合（初始全灭）
  final Set<String> lit = <String>{};

  bool get isEmpty => lit.isEmpty;

  /// 点段切换亮/灭；未知段名静默忽略
  void toggle(String segment) {
    if (!kSegmentNames.contains(segment)) return;
    if (!lit.remove(segment)) lit.add(segment);
  }

  void clear() => lit.clear();

  /// 判定：点亮集合是否恰好拼出目标数字
  bool verify() => isSegmentSetCorrect(lit, target);
}
