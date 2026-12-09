/// 切集过桥帧「撤帧时机」契约（2026-12-08 三次修正）。
///
/// 演进史（用户实测驱动）：
///  * v1 videoParams + 固定150ms：慢源撤早露黑，用户感知「停一下」。
///  * v2 params + position 双信号齐备才撤：position 流在图片序列/短剧源
///    换集后常停在 0 不推进，双信号永远不齐，只能等 2.4s 总超时——
///    实测静止 2.4s，比 v1 的 0.67s 更卡（用户录屏对比坐实）。
///  * v3（本版）：回到单信号 params 驱动 + 稍长 settle（120ms），放弃
///    position 必要条件。videoParams 到达即代表解码器尺寸就绪、纹理即将
///    出画，再留 120ms 缓冲足够纹理换帧；总超时压到 600ms 兜底异常源。
///
/// 结论：position 不是「首帧上屏」信号，不能做撤帧必要条件；单实例架构
/// 下 videoParams + 短缓冲是稳定性与观感的最佳平衡。
class SwitchFrameHandoff {
  bool _params = false;

  void reset() => _params = false;
  void onParams() => _params = true;
  void onOutput() {
    // 保留 API 兼容：position 流信号不再作为撤帧必要条件，仅记录。
    // 不再触发撤帧——避免因它迟到/不到而把停顿拉长到总超时。
  }

  bool get paramsReady => _params;
  bool get outputReady => false;

  /// videoParams 到达即可撤帧（settle 由调用方 Timer 控制）。
  bool get ready => _params;
}

/// videoParams 到达后到真正撤帧的纹理换帧缓冲。
/// 120ms：比 v1 的 150ms 略短，但足够覆盖 videoParams→纹理上屏间隔。
const Duration kSwitchFrameSettle = Duration(milliseconds: 120);

/// 总超时兜底：异常源（纯音频/首帧永不就绪）不能让旧帧永久挂住。
/// 600ms：远短于 v2 的 2400ms，即使信号完全缺席也不会明显卡顿。
const Duration kSwitchFrameMaxHold = Duration(milliseconds: 600);
