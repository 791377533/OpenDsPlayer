/// 切集过桥帧「预约」契约（2026-12-08 竞态修复）。
///
/// 背景：旧实现由宿主在 playEpisode 入口异步 `await screenshot()` 抓旧集
/// 最后一帧，再 setFrozenFrame；但内核 setDataSource 会在其后同步执行
/// `clearFrozenFrame()` + `firstFrameAt=null`，导致过桥帧要么被清掉、要么
/// 因首帧戳守卫失配被 dispose——两种时序都失败，换集黑屏从未真正消除。
///
/// 新契约：宿主只发「预约」信号（同步、零 IO），内核在 setDataSource 的
/// `open()` 前消费预约并抓帧——那一刻旧帧仍在解码器、纹理尚未清黑，
/// 时序完全可控。取用即清保证一次切集只抓一帧。
class SwitchFrameBridge {
  bool _pending = false;

  /// 宿主切集时预约（可重复调用，幂等）
  void request() => _pending = true;

  /// 内核在 open() 前消费；返回 true 表示本次需要抓过桥帧
  bool consume() {
    if (!_pending) return false;
    _pending = false;
    return true;
  }

  /// 丢弃预约（如切集取消、投屏接管路径不本地起播）
  void cancel() => _pending = false;

  bool get pending => _pending;
}
