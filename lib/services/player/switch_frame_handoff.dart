/// 切集过桥帧「撤帧时机」契约（2026-12-08 二次优化）。
///
/// 旧实现：videoParams 到达后固定 150ms 撤帧。但 videoParams 只是解码器
/// 拿到尺寸，首帧纹理往往还没渲染——慢源上撤早了就露黑 texture，用户看到
/// 的「换集中间停一下」正是这段黑窗。MDK 无感换集的本质是旧画面一直延续
/// 到新画面就绪；本策略让 MPV 过桥帧同样盖到「新集真正开始输出」再撤。
///
/// 两个信号（都到齐才撤）：
///  * params —— videoParams 到达（解码器拿到视频尺寸）；
///  * output —— position 流首次推进（demuxer/解码器已输出，接近首帧上屏）。
/// 单实例架构下取不到比这更靠后的可靠信号（media_kit 未暴露 playback-restart）。
/// 任一信号因异常源缺席时，由内核总超时兜底强制撤帧，绝不永久挂住旧帧。
class SwitchFrameHandoff {
  bool _params = false;
  bool _output = false;

  void reset() {
    _params = false;
    _output = false;
  }

  void onParams() => _params = true;
  void onOutput() => _output = true;

  bool get paramsReady => _params;
  bool get outputReady => _output;

  /// 双信号齐备才撤帧；缺一个就继续盖住黑底。
  bool get ready => _params && _output;
}

/// 双信号齐备后到真正撤帧之间的极短纹理换帧缓冲。
const Duration kSwitchFrameSettle = Duration(milliseconds: 80);

/// 总超时兜底：异常源（纯音频/首帧永不就绪）不能让旧帧永久挂住。
/// 宁可多盖一会旧画面，也不露黑——这正是用户要的观感。
const Duration kSwitchFrameMaxHold = Duration(milliseconds: 2400);
