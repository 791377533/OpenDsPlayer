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

/// 续播场景是否允许无缝交接。
///
/// 旧实现只在 seek<=0 时传 key，导致「恢复上次进度」的切集永远回落
/// setDataSource（黑屏）。实际上双实例交接后可以对新 player 直接 seek，
/// 无需重新 open，所以续播同样能无缝——只要把目标秒数带进 commit。
/// 这里仅收口开关语义：无进度(0)与有进度都允许，否定的是「不确定进度」
/// 的调用方（传 null）。
bool canCommitWithSeek(int? seekSeconds) => seekSeconds != null && seekSeconds >= 0;

/// 预热 URL 是否安全（不会与本集抢本地插件网关）。
///
/// 真机日志实证：红果(PY)源的第二播放器若直接 open 网关直链
/// (`127.0.0.1:10010/hg.mp4`)，会与本集解析/缓存下载抢同一个本地网关，
/// 20s「引擎调用超时」与 ffmpeg -138 随之而来。只有已落到本机字节缓存
///（`/vp/` 回环读盘，零网关压力）或真正的外部直链才适合预热。
bool isSafePrimeUrl(String url) {
  final u = url.toLowerCase();
  if (!u.contains('127.0.0.1') && !u.contains('localhost')) return true;
  // 本机回环里，只有字节缓存代理（/vp/）是安全的；插件网关直链不安全
  return u.contains('/vp/');
}

/// 预载队列扫到「已缓存」的下一集时是否仍要预热第二播放器。
///
/// 无缝预热曾绑在「本轮要解析」上，缓存命中后被跳过，导致连播只命中一次。
/// 队列命中缓存的下一集必须照常预热。
bool shouldPrimeCachedNext({
  required bool isNextEpisode,
  required bool hasResult,
}) =>
    isNextEpisode && hasResult;

/// 已预置实例能否直接复用。
///
/// 同一集 key 的 URL 会在字节缓存落地后从插件网关直链切成 /vp/ 回环，
/// 只比 key 会复用过期源——必须把实际播放 URL 一并比对。
bool canReuseStandby({
  required bool ready,
  required String? standbyKey,
  required String? standbySource,
  required String key,
  required String source,
}) =>
    ready && standbyKey == key && standbySource == source;

/// 内核切换后是否应重建预热。
///
/// 切内核会 teardown 丢弃 standby；若不主动重建，之后每次切集都没有
/// 预置实例可用，无缝形同虚设（真机日志实证：prepared 有、committed 无）。
/// 换源/乱跳集的 key 变化也走同一重建路径。
bool shouldReprimeAfterSwitch({
  required bool seamlessSupported,
  required bool seamlessEnabled,
  required bool preloadEnabled,
}) =>
    seamlessSupported && seamlessEnabled && preloadEnabled;

/// 预载实例首帧等待超时：超时则放弃无缝，回落单实例过桥帧。
const Duration kSeamlessPrimeTimeout = Duration(seconds: 8);

/// prepared 实例保活上限：超过则丢弃，避免后台长期挂两路解码器。
const Duration kSeamlessPreparedTtl = Duration(seconds: 120);
