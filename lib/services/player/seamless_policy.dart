// 双实例无缝换集策略（对照闭源 ds_player 1.3.4 的
// seamlessPrepared / commitPrepared 机制）。纯函数、无 Flutter/原生依赖，
// 便于单测锁定契约。
//
// 技术背景：单实例换集必须先 open() 新源再等首帧，open 会把纹理清黑，
// 这是「换集中间停一下/黑屏」的根因。双实例方案在播放当前集时，用第二个
// Player + VideoController 提前 open 下一集并停在首帧；切集时原子交换
// 主备实例、视图换绑到已渲染好首帧的纹理，全程无 open 等待。

/// 是否允许为下一集预热第二播放器实例。
///
/// 三个条件必须同时满足：
///  * [seamlessEnabled] 用户在播放器设置面板打开「无缝换集」；
///  * [preloadEnabled] 预载开关开（ds_player 同款约束：无缝依赖预载）；
///  * [isDirectPlayable] 该集是直链可播源（嗅探/jx/阅读源无法提前 open）。
bool canPrimeSeamless({
  required bool seamlessEnabled,
  required bool preloadEnabled,
  required bool isDirectPlayable,
}) =>
    seamlessEnabled && preloadEnabled && isDirectPlayable;

/// 是否命中无缝提交（切集时刻）。
///
/// 预载实例的集 key 与目标集 key 必须精确相等——用 `line:episode` 逻辑
/// key 匹配，而非 URL（URL 会经 fastPlay/回环代理改写，两侧不一致）。
bool shouldCommitSeamless({
  required bool seamlessSupported,
  required bool preparedReady,
  required String? preparedKey,
  required String targetKey,
}) =>
    seamlessSupported &&
    preparedReady &&
    preparedKey != null &&
    preparedKey == targetKey;

/// 预载实例首帧等待超时：超时则放弃无缝，回落单实例过桥帧。
const Duration kSeamlessPrimeTimeout = Duration(seconds: 8);

/// prepared 实例保活上限：超过则丢弃，避免后台长期挂两路解码器。
const Duration kSeamlessPreparedTtl = Duration(seconds: 120);