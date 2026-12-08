// 切集/暂停覆盖层的显示策略（纯函数，无 Flutter/原生依赖）。
//
// 2026-12-08 用户实测两项视觉问题：
// 1. 桌面端两集中间冒出「两竖 + 圆形阴影」大暂停指示器——桌面 tvLike
//    只服务键盘焦点策略，不该画 TV 遥控提示；
// 2. mpv duration 早于 videoParams 到达即判纯音频 → 铺失败封面（破图
//    图标 + 黑底），新集开头观感就是黑屏。
// 收敛到本文件便于单测锁契约，视图/内核只消费结果。

/// 中央暂停指示器：仅真 TV 全屏、遥控暂停且控制栏隐藏时显示。
bool shouldShowCentralPauseIndicator({
  required bool isTv,
  required bool isFullScreenHost,
  required bool paused,
  required bool controlsVisible,
}) =>
    isTv && isFullScreenHost && paused && !controlsVisible;

/// 纯音频判定保护窗（对齐 Exo 的 2s 迟到尺寸保护）：
/// HLS / 图片序列的 duration 常早于 videoParams，保护窗内不铺封面。
const Duration kAudioTrackProbeDelay = Duration(milliseconds: 1200);

/// 是否进入「延迟纯音频判定」。纯音频且已有时长/已 loaded 才需要计时器，
/// 视频参数到齐（hasVideoParams=true）时计时器会被撤销。
bool shouldScheduleAudioTrackProbe({
  required bool hasVideoParams,
  required bool loaded,
  required Duration duration,
}) =>
    !hasVideoParams && loaded && duration > Duration.zero;
