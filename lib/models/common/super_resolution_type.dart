import 'package:ds_player/models/common/enum_with_label.dart';

enum SuperResolutionType with EnumWithLabel {
  disable('禁用'),
  efficiency('效率'),
  quality('画质'),
  /// FSRCNNX（FSR 系 CNN 超分，纯 fragment，vo=libmpv 下可用）。
  /// 追加在末尾，保持 disable/efficiency/quality 的 index 0/1/2 不变（Pref 按 index 存）。
  fsr('FSR'),
  ;

  @override
  final String label;
  const SuperResolutionType(this.label);
}

/// 超分「真实生效档位」决策（纯函数，便于单测）。
///
/// Anime4K 的 CNN 卷积 shader（含 lite 效率档）在**软件渲染**下走 CPU 逐
/// 像素卷积：1920×1080 的片源每帧数百万像素 × 多层卷积，CPU 必然跑满、
/// 播放卡顿。此时无论用户选「效率」还是「画质」都不可能流畅——这正是
/// 「选了效率没起作用」的根因。
///
/// 故软件渲染时一律抑制为 [SuperResolutionType.disable]，硬件渲染才放行
/// 用户偏好档位。用户偏好本身不改写（Pref 保留），开启硬件渲染后自动恢复。
SuperResolutionType effectiveSuperResolutionOf(
  SuperResolutionType preference, {
  required bool hwRender,
}) {
  if (!hwRender) return SuperResolutionType.disable;
  return preference;
}
