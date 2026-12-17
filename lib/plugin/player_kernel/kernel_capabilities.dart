import 'package:ds_player/plugin/player_kernel/kernel_id.dart';

/// 内核能力位声明（docs/player/CONTROL-BAR-UNIFY-DESIGN.md §3.1）：
/// 控制栏按能力位驱动按钮显隐（不按内核名 hardcode），未来 ijk/vlc 内核
/// 声明各自能力即自动获得一致控制栏。
class KernelCapabilities {
  const KernelCapabilities({
    this.superResolution = false,
    this.screenshot = false,
    this.videoFit = false,
    this.netSpeed = false,
    this.flip = false,
    this.listenVideo = false,
    this.playerVolume = false,
    this.subtitle = true,
    this.seamless = false,
  });

  /// 超分辨率菜单（mpv shader 画面增强）
  final bool superResolution;

  /// 截图
  final bool screenshot;

  /// 画面比例菜单
  final bool videoFit;

  /// 本内核能产出实时网速
  final bool netSpeed;

  /// 画面翻转（左右/上下，三点面板 chips）
  final bool flip;

  /// 听视频（关画面只出声，T4 单轨 vid=no 方案）
  final bool listenVideo;

  /// 播放器内音量（区别于系统音量；桌面走系统音量条不提供，配合
  /// PlatformUtils.isMobile 判定）
  final bool playerVolume;

  /// 外挂字幕（docs/player/SUBTITLE-DESIGN.md §5.0 三内核矩阵全 true：
  /// MPV 原生 sub-add 管线 + Exo/IJK 自绘 Overlay；控制栏/面板按此显隐）
  final bool subtitle;

  /// 双实例无缝换集：内核能预置第二播放器实例提前 open 下一集停在首帧，
  /// 并在切集时原子交接（MPV 全平台 + exo 通道全平台：Windows 的 MDK 与
  /// Android 官方 ExoPlayer；对照 ds_player 1.3.4）。宿主按能力位分流预热/
  /// 提交，其它内核回落单实例过桥帧。
  final bool seamless;
}

/// 双实例无缝能力矩阵（单一事实源，纯函数便于单测）。
///
/// MPV 走 media_kit 第二 Player + VideoController；exo 通道在 Windows 由
/// fvp(MDK) 驱动、在 Android 为官方 ExoPlayer(Media3)，两者底层均为
/// video_player 的 VideoPlayerController，可用第二实例独立预热首帧。
/// 仅 IJK（桥接式，双实例解码内存翻倍）不声明该能力，走单实例过桥帧。
bool kernelSupportsSeamless(KernelId kernel) =>
    kernel == KernelId.mpv || kernel == KernelId.exo;