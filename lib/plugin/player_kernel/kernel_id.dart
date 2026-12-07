import 'package:ds_player/utils/platform_utils.dart';

/// 播放内核身份。
///
/// **平台-内核矩阵（2026-10-10 PC 拆包修订，PC-NATIVE-PLUGIN-SPLIT-DESIGN §4.2）**：
/// 全平台缺省 Exo 通道——Android 官方 ExoPlayer，Windows 由 fvp(MDK) 后端
/// 驱动（libmdk 内置 ~4MB）；MPV 桌面降为可选内核（P2 起经 mpv-win 市场插件
/// 提供），Android 仍走 MPV 插件（so-dlopen）与 IJK 插件（桥接式）。
/// 插件缺失/加载失败一律回退 Exo。平台缺省的唯一表达是 [platformDefault]，
/// 禁止在各处再写平台三目。自动降级链维持 Exo↔MPV（Windows 上 = MDK↔MPV）。
///
/// 序列化用 `.name`（与历史 Pref 存储值 'mpv'/'exo' 同名，零迁移）；
/// 读取侧对未知旧值防御性回退（[parse]/[parseOrNull]）。
enum KernelId {
  mpv,
  exo,
  ijk;

  /// 平台-内核矩阵单一事实源（AUDIT §F2/M9：原 storage_pref/kernel_factory/
  /// kernel_switcher 三处各自表达）。2026-12-07 用户诉求「画质要更清晰」：
  /// Exo 走 MediaCodec 直渲、无画质增强；MPV 才有 Anime4K 超分。故缺省
  /// 改 MPV（插件缺失/ABI 不支持时 KernelFactory 仍自动回退 Exo，不会播不了）。
  /// 历史：桌面缺省原为 MPV；2026-10-10 PC 拆包起降为 exo（Windows=MDK）。
  static KernelId platformDefault() => mpv;

  /// Pref 存储值解析：未知/null 回退 [platformDefault]（防御旧脏数据）
  static KernelId parse(String? raw) => parseOrNull(raw) ?? platformDefault();

  /// 严格解析：未知/null 返回 null（诊断会话等「无内核」语义场景）
  static KernelId? parseOrNull(String? raw) {
    for (final k in values) {
      if (k.name == raw) return k;
    }
    return null;
  }

  /// 展示名（设置页/切换面板/日志统一口径）。平台映射（PC 拆包 §4.2）：
  /// Windows 的 exo 通道由 fvp(MDK) 驱动，显示「MDK」；其余平台保持
  /// ExoPlayer（Android 官方实现）。枚举与序列化值不动，仅展示层映射
  String get label => switch (this) {
        mpv => 'MPV',
        exo => PlatformUtils.isWindows ? 'MDK' : 'ExoPlayer',
        ijk => 'IJK',
      };
}
