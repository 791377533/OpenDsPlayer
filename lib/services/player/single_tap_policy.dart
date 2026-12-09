/// 播放器单击语义（2026-12-09 用户诉求：双击播放暂停改成单击）。
///
/// 设计取舍：单击原本只负责「显示/隐藏控制栏」，双击中间才播放暂停。
/// 直接把单击全改成播放暂停会让控制栏无法唤出——所以按落点分区：
///  * 中间 1/2（复用双击分区的 center）= 播放/暂停；
///  * 左右两侧 1/4 = 显示/隐藏控制栏（保留唤出能力，也符合 MPV 口径）。
/// 双击语义不变：左快退、右快进、中间播放暂停（单击中间与双击中间同义，
/// 双击会先触发一次单击播放暂停再触发双击——故双击中间需由手势层去重）。
///
/// 锁定态例外：锁定时单击任意位置都只翻转控制栏以露出解锁钮，不播放暂停。
enum SingleTapAction { togglePlay, toggleControls }

SingleTapAction singleTapActionOf({
  required double dx,
  required double width,
  required bool locked,
}) {
  // 锁定时保留原语义：tap 必须能翻转控制栏露出解锁钮，否则解不开锁。
  if (locked) return SingleTapAction.toggleControls;
  // 复用双击分区口径：中间 1/2 播放暂停，两侧 1/4 切控制栏。
  return TapZoneMath.isCenterZone(dx, width)
      ? SingleTapAction.togglePlay
      : SingleTapAction.toggleControls;
}

/// 单击分区纯数学（与 TouchGestureMath.doubleTapZoneOf 同口径，独立便于单测）。
abstract final class TapZoneMath {
  static bool isCenterZone(double dx, double width) {
    if (width <= 0) return true;
    return dx >= width / 4 && dx < width * 3 / 4;
  }
}
