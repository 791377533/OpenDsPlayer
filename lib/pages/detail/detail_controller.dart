import 'dart:async' show TimeoutException, Timer, unawaited;
import 'dart:math' as math;

import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/models/common/play_repeat_mode.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/site_picker_sheet.dart';
import 'package:ds_player/pages/shell/shell_page.dart' show ShellController;
import 'package:ds_player/pages/detail/widgets/detail_dialogs.dart';
import 'package:ds_player/services/gateway/fixad_m3u8.dart' show FixAdService;
import 'package:ds_player/services/player/fast_play_service.dart' show FastPlayService;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/pages/detail/widgets/parser_sheet.dart';
import 'package:ds_player/pages/danmaku/danmaku_view.dart';
import 'package:ds_player/pages/reader/reader_controller.dart';
import 'package:ds_player/pages/sniff/sniff_runner.dart';
import 'package:ds_player/services/media/novel_download_service.dart';
import 'package:ds_player/plugin/mpv_kernel/models/data_source.dart';
import 'package:ds_player/plugin/mpv_kernel/models/data_status.dart';
import 'package:ds_player/plugin/mpv_kernel/models/play_status.dart';
import 'package:ds_player/plugin/player_kernel/exo_kernel.dart';
import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart';
import 'package:ds_player/plugin/player_kernel/play_headers.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view.dart';
import 'package:ds_player/services/player/background_play.dart';
import 'package:ds_player/services/cast/cast_service.dart';
import 'package:ds_player/services/site/detail_source_queue.dart';
import 'package:ds_player/services/gateway/local_gateway.dart'
    show clearDrpy3SegCache;
import 'package:ds_player/services/music/music_controller.dart';
import 'package:ds_player/services/site/local_source_limits.dart';
import 'package:ds_player/services/py_plugin/py_plugin_manager.dart';
import 'package:ds_player/services/music/music_track.dart' show musicAudioExtOf;
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/media/traffic_stat.dart';
import 'package:ds_player/services/media/net_speed.dart';
import 'package:ds_player/services/player/kernel_factory.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/services/player/kernel_switcher.dart';
import 'package:ds_player/services/player/seamless_policy.dart';
import 'package:ds_player/services/diag/degrade_policy.dart';
import 'package:ds_player/services/diag/play_diag.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/player/pip_service.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/infra/sleep_timer.dart';
import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:ds_player/services/t4/parse_manager.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/services/web/web_resolvers.dart' show isDashPlayUrl;
import 'package:ds_player/services/media/idm_downloader.dart';
import 'package:ds_player/services/media/video_preload_service.dart';
import 'package:ds_player/services/t4/danmaku_match_service.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/services/subtitle/external_sub_controller.dart';
import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/utils/source_kind.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/utils/vod_name_text.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';

/// 路由参数
class DetailArgs {
  final String siteKey;
  final T4Vod vod;

  /// mergeList 源的合并上下文（点播页传当前 tid，''=推荐流，docs/t4/MERGE-LIST-DESIGN.md）：
  /// 非 null 且 site.mergeList 时详情页整流并表「合并播放」选集；
  /// null（搜索/收藏/首页等入口）退化普通单集详情
  final String? categoryTid;

  /// 合并线路显示名后缀（来源分类名，如「儿歌」/「推荐」）：线路名 =
  /// 「合并播放-儿歌」形式；null 退化为「合并播放」
  final String? categoryName;

  /// 书架入口标记：解析出阅读内容后自动跳全屏阅读路由（2026-09-17 需求，
  /// 仅书架直达路径；返回键回到详情页内嵌态）。长按菜单「去下载」不传。
  final bool autoReader;

  /// 全新开始（todo9#3 续播下一部）：跳过该部的历史集数/进度恢复，恒从
  /// 第 1 集 0 秒起播。普通入口不传（保持历史续播行为）
  final bool freshStart;

  /// 特化标签页 id（从特化 tab 点卡片进详情时携带，docs/ui/CUSTOM-NAV-TAB-
  /// DESIGN.md §三）：换源收敛在该 tab 过滤域内且不污染全局 current；
  /// 搜索/收藏/历史等入口不传保持全局行为。tab 已删/停用时反查落空退化全局
  final String? tabId;

  /// 初始选中集名（Web 源 fm.vodInline 的 mark 字段映射，
  /// docs/web/WEB-SOURCE-DESIGN.md §14.2）：详情页 lines 就绪后按集名
  /// 精确匹配定位初始集；null/匹配落空 = 默认第一集（历史恢复逻辑不变）
  final String? initialEpisode;
  const DetailArgs({
    required this.siteKey,
    required this.vod,
    this.categoryTid,
    this.categoryName,
    this.autoReader = false,
    this.freshStart = false,
    this.tabId,
    this.initialEpisode,
  });
}

/// 播放地址获取阶段（2026-09-12 播放器机制优化）：驱动播放区 loading
/// 文案与解析组件显隐——非解析类（直链/嗅探）不再显示「解析中」文案
/// 与解析入口
enum ResolveStage {
  /// 选集接口请求中（类型未知，不显示任何解析组件）
  fetching,

  /// jx 解析器轮询中（唯一显示「解析中」+ 切换解析入口的阶段）
  jx,

  /// 网页嗅探中
  sniff,
}

/// 本集在用的解析（弹窗展示态，2026-09-13）：[_playParserDirect] 命中置值、
/// 兜底直连命中置 name='兜底直连'（parserUrl 空，无解析链接可展示）
class ActiveParse {
  final String name;

  /// 解析接口前缀（模板，含 {url} 占位或尾拼形态）；弹窗「解析链接」
  /// 据此与待解析 url 拼出完整解析请求
  final String parserUrl;

  /// true = json 型（弹窗标签「当前解析JSON链接」），false = web 嗅探型
  final bool isJson;

  const ActiveParse({
    required this.name,
    this.parserUrl = '',
    this.isJson = false,
  });

  /// 完整解析请求串：{url} 占位替换，否则尾拼 encodeURIComponent(待解析 url)
  /// （对齐 T4Parser.buildTargetUrl；兜底直连无前缀返回空串）
  String buildRequestUrl(String target) {
    if (parserUrl.isEmpty) return '';
    final enc = Uri.encodeComponent(target);
    return parserUrl.contains('{url}')
        ? parserUrl.replaceAll('{url}', enc)
        : parserUrl + enc;
  }
}

/// 详情页控制器：详情获取 → 选集 → 播放状态机 → 进度记忆 → 自动连播
/// → 跳过片头片尾（片记忆>全局默认）→ 倍速记忆收口 → Android PiP
class DetailController extends GetxController {
  late T4Site site;
  late T4Vod vod;
  late T4Client client;
  late PlayResolver resolver;

  final loading = true.obs;
  final error = ''.obs;
  final playing = false.obs;
  final resolving = false.obs;

  /// 播放地址获取阶段（resolving=true 期间有意义，见 [ResolveStage]）
  final resolveStage = Rxn<ResolveStage>(ResolveStage.fetching);

  /// 本集播放是否经 jx 解析参与：解析成功后 currentPlayResult 会被直链
  /// 结果覆盖（type=direct），不能以结果类型倒推「这是解析源」——控制栏
  /// 解析按钮与弹窗以此标记为准
  final playedViaParser = false.obs;

  /// 本集在用的解析（2026-09-13 弹窗展示需求）：null = 直链/嗅探集或尚未命中；
  /// 兜底直连命中时 name='兜底直连'（parserUrl 空，无解析链接可展示）
  final activeParse = Rxn<ActiveParse>();

  /// 正在尝试的解析（2026-09-13 弹窗诊断需求）：ParserPoller.onTrying 每个解析
  /// 器开试前写入；轮询结束后保留 = 最后尝试的解析器（失败态可据此知道
  /// 「谁没解出来 + 它的完整解析链接」，复制出来手动复测）。每轮 poll 前
  /// 与 playEpisode 每集重置
  final tryingParse = Rxn<ActiveParse>();

  /// 本集 jx 待解析 url（_playJxResult 入口存；空 = 本集不走解析链路，
  /// 弹窗不显示解析两行）
  final currentParseUrl = ''.obs;

  /// 本集属于 jx 解析类（_playJxResult 入口置真，playEpisode 每轮重置）：
  /// 解析失败（手选嗅探型未命中/解析池全败/兜底也未命中）也保持解析按钮
  /// 可见——否则手选解析器失败后按钮消失，toast 提示的「可尝试其他解析
  /// 接口」无从操作，重试入口丢失（2026-09-13 W1 实锤）
  final isJxEpisode = false.obs;

  final lines = <T4PlayLine>[].obs;

  /// Rx：线路/选集选中态由线路胶囊与选集网格的 Obx 直接订阅，
  /// 普通 int 会导致点击后列表高亮不即时刷新
  final lineIndex = 0.obs;
  final episodeIndex = 0.obs;

  /// 线路查看态（2026-10-07 用户反馈实锤）：点线路胶囊仅预览该线路选集列表，
  /// 不触发播放——此前三处 onLineChanged 全接 playEpisode(line, 0)，播放中
  /// 看一眼其他线路即被打断重播第 0 集。-1 = 跟随播放线路。
  /// 查看态与播放态严格分离：连播（_onEpisodeEnd）/预取/历史记录全读
  /// lineIndex，查看期间当前集播完仍按原线路连播，不被查看动作污染
  final previewLine = (-1).obs;

  /// 选集区当前展示线路（查看态优先，回落播放线路；lines 空时 0 防 clamp 崩）
  int get displayLine {
    if (lines.isEmpty) return 0;
    final p = previewLine.value;
    if (p >= 0 && p < lines.length) return p;
    return lineIndex.value.clamp(0, lines.length - 1);
  }

  /// 切换查看线路：只更新选集区展示，不播放
  void switchPreviewLine(int line) {
    previewLine.value = line.clamp(0, math.max(lines.length - 1, 0));
  }

  final currentPlayResult = Rxn<T4PlayResult>();
  final qualityIndex = 0.obs;

  /// 进度条实时绿：每 400ms 按当前集预载下载进度换算成秒写入内核。
  /// 只在短剧预载开启、当前集是直链时工作；切集/起播先清零旧值。
  Timer? _cacheProgressTimer;

  void _startCacheProgressTicker() {
    _cacheProgressTimer?.cancel();
    _cacheProgressTimer = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (_closed || !Pref.shortDramaPreload) return;
      final p = player;
      final r = currentPlayResult.value;
      if (p == null || r == null || r.type != PlayType.direct) return;
      final dur = p.duration.value;
      if (dur <= 0) return;
      // r.url 命中缓存后是 /vp/ 代理；用 rawUrl/rawHeaders 还原预载键。
      final url = r.rawUrl ?? r.url;
      final headers = r.rawHeaders ?? r.headers;
      final fraction = VideoPreloadService.cachedFraction(url, headers);
      final sec = (dur * fraction).round();
      // 同值不写：避免 GetX 每 400ms 无谓通知导致进度条重建
      if (p.cachedUntil.value != sec) p.cachedUntil.value = sec;
    });
  }

  /// 选集面板「显示」顺序：正序/倒序，仅影响选集列表的排版。
  /// 播放方向恒按集号由小到大：playPrev / playNext / 自动连播 / 预取下一集
  /// 一律走原始索引序列，不随显示倒序翻转（2026-12-01 用户拍板：倒序下
  /// 播完第 9 集应接第 10 集，而不是第 8 集）。
  final orderReversed = false.obs;

  /// 循环模式：播完停止/顺序播放/列表循环/单集循环（控制栏循环按钮切换）
  final repeatMode = PlayRepeatMode.sequence.obs;

  final isFavorite = false.obs;

  /// 当前内核（Rx：控制栏内核切换后播放区 Obx 随 rxKernel 重建视图）
  final rxKernel = Rxn<PlayerKernel>();
  PlayerKernel? get player => rxKernel.value;
  set player(PlayerKernel? value) => rxKernel.value = value;

  // 弹幕（只读，docs/player/DANMAKU-DESIGN.md）
  final danmaku = DanmakuViewController();
  final danmakuHasItems = false.obs;

  /// 外挂字幕会话状态（docs/player/SUBTITLE-DESIGN.md §4.1）：纯状态 +
  /// cue 驱动；内核挂载/互斥编排在本类 selectSubtitle 链
  final subtitle = ExternalSubController();

  /// 按设置创建内核（共享 helper，电视页同源，docs/player/LIVE-DESIGN.md）
  Future<PlayerKernel> createKernel() => KernelFactory.create();

  /// 取活内核（2026-10-17 死实例检测）：字段实例可能已被销毁（切内核
  /// release→dispose 窗口、降级重建等）——死实例上 setDataSource 静默
  /// 失败且无报错，是「视频没加载出来/换台失效、切一次内核才恢复」的
  /// 根因之一。检测到即重建（带 [result] 走 DASH 预判分支）并回写字段
  Future<PlayerKernel> ensureLiveKernel({T4PlayResult? result}) async {
    final k = player;
    if (k != null && !k.isClosed) return k;
    final fresh = result != null
        ? await _createKernelFor(result)
        : await createKernel();
    player = fresh;
    // 切内核重建后 standby 已被 teardown 丢弃；若下一集解析结果已在手，
    // 立即重建预热——否则无缝在整段切内核播放中永不命中（真机日志实证：
    // prepared 有、committed 0）。预热走内存缓存，命中即零网络开销。
    if (shouldReprimeAfterSwitch(
      seamlessSupported: fresh.capabilities.seamless,
      seamlessEnabled: Pref.seamlessPlayback,
      preloadEnabled: Pref.preloadNextEpisode,
    )) {
      _reprimeSeamlessOnFreshKernel(fresh);
    }
    return fresh;
  }

  /// 新内核就绪后从已解析缓存重建无缝预热（不阻塞起播）。
  Future<void> _reprimeSeamlessOnFreshKernel(PlayerKernel fresh) async {
    if (_closed) return;
    final nextEp = episodeIndex.value + 1;
    final key = '${lineIndex.value}:$nextEp';
    final cached = _prefetched[key];
    if (cached == null) return;
    try {
      final effective = await _usePreloadedResult(cached);
      final playUrl = qualityUrlOf(effective);
      if (!isSafePrimeUrl(playUrl)) return;
      await fresh.prepareSeamlessNext(
        NetworkSource(videoSource: playUrl),
        key: key,
        httpHeaders: effective.headers,
        speed: fresh.basePlaybackSpeed,
      );
    } catch (_) {
      // 重建失败静默：回落单实例过桥帧
    }
  }

  /// 按播放产物预判内核（Web 源设计 §14.5「DASH 选核」）：DASH MPD（.mpd，
  /// Web data: 落盘改写后的形态）仅 Exo 支持解码调度——用户默认内核为
  /// MPV 时本次播放一次性切 Exo（persistPref 不写，RTMP 电视同款纪律；
  /// 降级链不受影响，Exo 起播失败仍走既有 watchdog）。仅内核未建时生效。
  Future<PlayerKernel> _createKernelFor(T4PlayResult result) async {
    if (isDashPlayUrl(qualityUrlOf(result)) &&
        Pref.playerKernel == KernelId.mpv) {
      try {
        final exo = await KernelFactory.createByKernel(KernelId.exo);
        PlayDiag.preset('web.dash.kernel', 'exo');
        return exo;
      } catch (_) {
        // Exo 建失败回落默认链（create 内含插件回退）
      }
    }
    return createKernel();
  }

  int _lastRecordPos = 0;
  bool _autoNextCounting = false;

  /// 页面退出代际（幽灵播放根治，2026-10-01）：onClose 置真后，所有播放
  /// 启动汇聚点（_startPlay / _handlePlayStall / _audioFallbackCheck）与
  /// playEpisode 各长等待后检查此标志直接中止——退出发生在解析/嗅探
  /// 窗口（最长 20s）内时，onClose 的 pause 打在空 player 或打早了，
  /// 迟到的 _startPlay→setDataSource(autoplay) 会把播放拉起，页面已卸
  /// 只剩声音（搜剧快进快出实锤）
  bool _closed = false;

  /// 切集编排中标志（隔集跳过修复，2026-09-13）：playEpisode 同步区置真、
  /// 整个编排结束（含 _startPlay 完成/解析失败提前返回）在 finally 清除。
  /// 编排窗口内旧内核仍在跑（无预解析缓存时解析数秒），其迟到的 completed /
  /// position 事件一律丢弃——否则与已被重置的 _autoNextCounting 叠加造成
  /// 连播状态机双重触发（跳片尾触发 + 迟到 completed、或 ExoKernel
  /// setDataSource 重置 playerStatus=paused 时旧 vc pause tick 重发
  /// completed），实测症状为短剧 1→3→5 隔集跳过 + 进度串集污染。
  bool _switching = false;

  // ---- 代理播放防污染自愈（2026-09-12）----
  /// 代理端点失效（源站不支持 unified-proxy/下线）时全部直链都会打在
  /// 死代理上——某用户设备「同源全部视频无法播」的实锤闭环。本集
  /// 改写前的原始直链由 T4PlayResult.rawUrl 携带，error 后直连重试一次
  Worker? _dsWorker;
  bool _proxyFallbackDone = false;

  // ---- 合并分类（mergeList，docs/t4/MERGE-LIST-DESIGN.md）----
  /// 合并模式生效中（site.mergeList 且有 tid；生效后线路恒为单条「合并播放」）
  bool _mergeMode = false;

  /// 合并分类 tid：入口 categoryTid 优先，历史存档 mergeTid 兜底（历史页
  /// 重进）。'' = 推荐流合并（推荐页入口），null = 无合并上下文
  String? _mergeTid;

  /// 合并线路名后缀（来源分类名/「推荐」）：入口优先，历史存档兜底
  String? _mergeCategoryName;

  /// 入参条目 id：合并列表初始选中锚点（被点条目默认选中开播）
  String? _entryVodId;

  /// 初始选中集名（DetailArgs.initialEpisode 透传，Web fm mark 映射；
  /// lines 就绪后按名匹配优先于历史恢复，miss 回退第 1 集）
  String? _initialEpisode;

  /// 书架入口自动全屏阅读（DetailArgs.autoReader，2026-09-17 需求）
  bool _autoReader = false;

  /// 来源列表快照（todo9#3 续播下一部）：进详情时登记表的状态，播完结点
  /// 查相邻项。收藏/历史/推流等入口不经注册列表 → 空表，续播静默不启用
  late final List<T4Vod> _sourceQueue = DetailSourceQueue.snapshot();

  /// 全新开始（续播下一部标记）：跳过历史集数/进度恢复
  bool _freshStart = false;

  /// 特化标签页 id（DetailArgs.tabId 透传；null = 全局入口）
  String? _tabId;

  /// 书架入口的「过渡态」标志（2026-09-21 用户需求：丝滑进入，无感不闪详情页）。
  ///
  /// true = 正在等解析结果、随后会直接跳全屏阅读 —— 详情页据此**只渲染
  /// 纯色底 + 进度指示，不渲染任何详情内容**（头部/选集/骨架都不出），
  /// 用户感知是"点书 → 转一下 → 直接进阅读"，看不到详情页闪一下。
  ///
  /// 跳转发起即置 false（见 _openReaderForAuto），让用户从阅读返回时能看到
  /// 正常的详情页（此时详情数据已就绪，无需再等）。
  /// 非书架入口恒 false（默认走普通详情页渲染）。
  final rxAutoReaderTransition = false.obs;

  /// merge 集真实播放目标缓存（键 = 合并列表索引）：detail(vodId) 只取一次
  final Map<int, ({String url, String flag})> _mergePlayUrlCache = {};

  /// 合并拉取护栏：翻页 / 条目双上限，防脏源死循环与超大列表卡顿
  static const int _mergeMaxPages = 20;
  static const int _mergeMaxEpisodes = 500;

  // 跳过片头/片尾（秒）：片记忆 > 全局默认 > 0
  int _headSkip = 0;
  int _tailSkip = 0;
  // 最后一次「显式标记」时间戳（WebDAV 跨设备合并片头/片尾记忆用）
  int _headSkipAt = 0;
  int _tailSkipAt = 0;

  /// 跳过片头（秒），播放视图进度条区段用
  int get headSkip => _headSkip;

  /// 跳过片尾（秒），播放视图进度条区段用
  int get tailSkip => _tailSkip;

  void init(T4Site site, T4Vod input) {
    this.site = site;
    vod = input;
    client = T4Client(site);
    resolver = PlayResolver(client);
    // 主动进入观看 = 解除历史删除墓碑（播放中删除的影片不再被 record 复活）
    HistoryService.to.revive(site.key, input.vodId);
  }

  @override
  void onInit() {
    super.onInit();
    NetSpeedMonitor.start();
    BackgroundPlay.startIfEnabled();
    VideoPreloadService.addCacheListener(_onPreloadCacheChanged);
    _startCacheProgressTicker();
    // 定时关闭服务回调注入（全局单例，DetailController 存续期间有效）：
    // pause/isPlaying 直接走当前内核实例（静态 currentKernel 只有 Exo
    // 赋值，MPV 走静态通道恒 null——真机实测到点暂停失效），
    // flush = 进度记录。注意不能用级联：..onPause = () => ... 的后续
    // 级联会被吃进闭包体
    sleepTimerService.onPause = () {
      player?.pause();
    };
    sleepTimerService.isPlaying = () =>
        player?.playerStatus.value.isPlaying ?? false;
    sleepTimerService.flushProgress = _record;
    final Object? raw = Get.arguments;
    final DetailArgs args;
    if (raw is DetailArgs) {
      args = raw;
    } else if (raw is T4Vod) {
      final cur = SiteController.to.current.value;
      args = DetailArgs(
        siteKey: cur?.key ?? '',
        vod: raw,
      );
    } else {
      loading.value = false;
      error.value = '参数错误';
      return;
    }
    final siteArg = SiteController.to.byKey(args.siteKey);
    if (siteArg == null) {
      loading.value = false;
      error.value = '源不存在或已被删除';
      return;
    }
    init(siteArg, args.vod);
    // 匿名统计埋点（DISCLAIMER.md §9.1）：一次整数比较，绝大多数情况立即返回
    // （services/media/traffic_stat.dart；失败静默、不阻塞交互）
    TrafficStat.onFeatureUse('#detail');
    // mergeList 合并上下文（docs/t4/MERGE-LIST-DESIGN.md §三）：入口 tid 优先，
    // 历史存档 mergeTid 兜底在 _fetchDetail 里补（历史页重进无入口 tid）
    _mergeTid = args.categoryTid;
    _mergeCategoryName = args.categoryName;
    _entryVodId = args.vod.vodId;
    _initialEpisode = args.initialEpisode;
    // 自动全屏阅读触发（2026-10-13 推广到全部入口）：书架直点显式传入 ∨
    // 偏好开且源是小说/漫画类（resolveSourceKind ≠ video，图片源随漫画类）
    _autoReader = args.autoReader ||
        (Pref.readerAutoFullscreen &&
            resolveSourceKind(siteArg) != SourceKind.video);
    _freshStart = args.freshStart;
    _tabId = args.tabId;
    rxAutoReaderTransition.value = _autoReader;
    isFavorite.value = FavoriteService.to.isFav(site.key, vod.vodId);
    // 循环模式：用户显式选过存 playRepeatMode；从未设置则由旧全局开关推导
    final saved = Pref.playRepeatMode;
    repeatMode.value = saved >= 0
        ? PlayRepeatMode.values[saved.clamp(0, PlayRepeatMode.values.length - 1)]
        : (Pref.autoNextEpisode ? PlayRepeatMode.sequence : PlayRepeatMode.stop);
    // 源内动作条目（vod_tag=action，如设置中心的功能卡）不可播：不发
    // detail 请求（避免打在 action id 上，SOURCE-COMPAT #8）。转 action
    // 流程由 detail_page 兜底执行（openActionEntry），此处静默不置错误——
    // action 已全面支持，任何入口漏网到详情也应是「转正确页面」而非报错
    if (vod.isAction) {
      loading.value = false;
      return;
    }
    _fetchDetail();
  }

  Future<void> _fetchDetail() async {
    loading.value = true;
    error.value = '';
    try {
      // 历史提前读：merge 源需先于并行拉取判定合并上下文（入口 tid 优先，
      // 历史存档 mergeTid 兜底——历史页重进无入口 tid；'' 为推荐流存档）
      final history = HistoryService.to.get(site.key, vod.vodId);
      if (site.mergeList && _mergeTid == null && history != null) {
        final archived = history['mergeTid'] as String?;
        if (archived != null) _mergeTid = archived;
        // 线路名后缀随存档兜底（历史页重进无入口 categoryName）
        _mergeCategoryName ??= history['mergeCategoryName'] as String?;
      }
      final merging = site.mergeList && _mergeTid != null;
      // merge 源：详情元数据与合并列表并行拉取，两者就绪后一次性呈现——
      // 串行会先渲染单集再被合并线路覆盖（UI 跳变，真机验收实锤）
      final mergeLine =
          merging ? _loadMergedLine() : Future<T4PlayLine?>.value();
      final detail = await client.detail(vod.vodId);
      if (detail == null) {
        loading.value = false;
        error.value = '获取详情失败';
        return;
      }
      // 入口名兜底：push_agent 等源 detail 不回 vod_name，覆盖前保存
      // （推送内容实锤：不兜底则详情标题/历史记录片名空白）
      final entryName = vod.vodName;
      vod = detail.withPicFallback(vod.vodPic); // detail 缺图回退列表卡片图
      if (vod.vodName.isEmpty && entryName.isNotEmpty) {
        vod = vod.copyWith(vodName: entryName);
      }
      final merged = await mergeLine;
      if (merged != null && merged.episodes.isNotEmpty) {
        _mergeMode = true;
        lines.value = [merged];
      } else {
        // 分类/推荐流拉取失败或为空：静默降级普通单集详情，不报死
        _mergeMode = false;
        _mergeTid = null;
        lines.value = detail.lines;
      }
      loading.value = false;
      // freshStart 一次性消费：**先取局部再重置**（2026-09-23 无限续播实锤：
      // 原先重置在历史恢复判断之前，!_freshStart 恒 true，续播下一部的
      // 「恒第 1 集 0 秒」语义完全失效——每部都恢复到历史集+片尾进度，
      // 8 秒播完又跳下一部无限循环打转，源被打出 500）
      final freshStart = _freshStart;
      _freshStart = false;
      debugPrint('[DSDEBUG] detail-restore: freshStart=$freshStart '
          'history=${history != null} vodId=${vod.vodId}');
      if (lines.isEmpty) {
        error.value = '该影片没有可播放的线路';
        return;
      }
      // 恢复历史进度（线路/集数/位置）+ 跳过片头片尾记忆。
      // 索引先归零：换源场景旧源 lineIndex 残留会在单线路新源上越界
      // （lines[旧idx] RangeError → 整详情报错没法播，2026-09-19 todo4#12
      // 实锤根因）；merge 模式恒单线路同理吃残留
      var pos = 0;
      lineIndex.value = 0;
      episodeIndex.value = 0;
      previewLine.value = -1; // 换源后查看态失效：选集区回到播放线路
      // Web initialEpisode 优先（fm.vodInline mark 映射，Web 源设计 §14.2）：
      // 页面推列表时点开的那集就是目标集——压过历史恢复（mark 语义即
      // 「播这集」，历史锚定的是旧列表）
      final initEp = _initialEpisode;
      if (initEp != null && initEp.isNotEmpty) {
        final eps = lines.first.episodes;
        final hit = eps.indexWhere((e) => e.name == initEp);
        episodeIndex.value = hit < 0 ? 0 : hit;
      } else if (!freshStart && history != null) {
        lineIndex.value = (history['lineIndex'] as int? ?? 0)
            .clamp(0, lines.length - 1);
        final eps = lines[lineIndex.value].episodes;
        // merge 模式优先按 mergeVodId 锚定索引（源列表更新导致位置漂移
        // 也不怕错位，vodId 是稳定锚点），miss 回退 episodeIndex
        var idx = -1;
        if (_mergeMode) {
          final mergeVodId = history['mergeVodId'] as String?;
          if (mergeVodId != null && mergeVodId.isNotEmpty) {
            idx = eps.indexWhere((e) => e.url == mergeVodId);
          }
        }
        if (idx < 0) {
          idx = (history['episodeIndex'] as int? ?? 0)
              .clamp(0, eps.isEmpty ? 0 : eps.length - 1);
        }
        episodeIndex.value = idx;
        pos = history['position'] as int? ?? 0;
      } else if (!freshStart && _mergeMode) {
        // 无历史：默认选中被点条目（miss 回退第 1 条）
        final eps = lines.first.episodes;
        final hit = _entryVodId == null
            ? -1
            : eps.indexWhere((e) => e.url == _entryVodId);
        episodeIndex.value = hit < 0 ? 0 : hit;
      }
      _loadSkipMemory(history);
      playEpisode(lineIndex.value, episodeIndex.value, seekSeconds: pos);
    } catch (e) {
      loading.value = false;
      error.value = '加载失败：$e';
    }
  }

  /// 片记忆 > 全局默认 > 0
  void _loadSkipMemory(Map<String, dynamic>? history) {
    _headSkip = history?['headSkip'] as int? ?? Pref.skipHeadSeconds;
    _tailSkip = history?['tailSkip'] as int? ?? Pref.skipTailSeconds;
    _headSkipAt = history?['headSkipAt'] as int? ?? 0;
    _tailSkipAt = history?['tailSkipAt'] as int? ?? 0;
  }

  /// 合并列表全量拉取（docs/t4/MERGE-LIST-DESIGN.md §二）：ac=list 循环翻页
  /// （复用 hasNext 判定），护栏 20 页 / 500 条，超出截断 toast。
  /// tid = 分类 id 或 ''（推荐流）；null = 无合并上下文（调用方降级）。
  /// 返回 null = 拉取失败或为空（调用方降级普通单集详情）
  Future<T4PlayLine?> _loadMergedLine() async {
    final tid = _mergeTid;
    if (tid == null) return null;
    final items = <T4Vod>[];
    var truncated = false;
    try {
      for (var pg = 1; pg <= _mergeMaxPages; pg++) {
        final page = await client.category(tid: tid, pg: pg);
        items.addAll(page.list);
        if (items.length >= _mergeMaxEpisodes) {
          truncated = true;
          break;
        }
        if (!page.hasNext) break;
      }
    } catch (_) {
      // 部分页失败：已有数据仍参与并表；一页未得则走降级
    }
    if (items.isEmpty) return null;
    if (truncated || items.length > _mergeMaxEpisodes) {
      SmartDialog.showToast('已合并前 $_mergeMaxEpisodes 条');
    }
    // 线路名带来源：合并播放-儿歌 / 合并播放-推荐（无后缀退化「合并播放」）
    final suffix = _mergeCategoryName?.trim() ?? '';
    return buildMergedLine(
      items.take(_mergeMaxEpisodes).toList(),
      lineName: suffix.isEmpty ? '合并播放' : '合并播放-$suffix',
    );
  }

  /// merge 集 → 真实播放目标（结果按合并列表索引缓存：切回已看集不再
  /// 重复 detail 请求）。detail 失败/全空线路返回 null（调用方提示换集）
  Future<({String url, String flag})?> _resolveMergePlayUrl(int episode) async {
    final cached = _mergePlayUrlCache[episode];
    if (cached != null) return cached;
    final eps = lines[lineIndex.value].episodes;
    if (episode < 0 || episode >= eps.length) return null;
    final d = await client.detail(eps[episode].url);
    final target = d == null ? null : mergedPlayTarget(d);
    if (target == null || target.url.isEmpty) return null;
    _mergePlayUrlCache[episode] = target;
    return target;
  }

  /// 预解析缓存（移植老三影视 drama_page 的预取思路）：点哪一集就从哪一集
  /// 开始，依次预取播放序列中从当前集往后的所有集，切集命中时跳过 resolver.resolve。
  /// 短剧预载在解析产物落袋后再拉视频字节；嗅探型无法后台预取，跳过。
  /// key = lineIndex:episodeIndex，保留多集结果供后续切集直接命中。
  final Map<String, T4PlayResult> _prefetched = <String, T4PlayResult>{};
  final Set<String> _prefetching = <String>{};
  bool _prefetchDraining = false;
  /// 整部播完（末集结束 / 停止模式）后锁住预载队列：此时会清掉当集缓存，
  /// generation 回调不能让队列把刚删的字节重新拉回来。下一次 playEpisode
  /// 显式解锁。
  bool _preloadStoppedAfterFinish = false;

  /// 每集字节缓存尝试次数：解析成功但下载失败（超时/超预算）的集需要重试，
  /// 否则选集面板永远灰着那一格（用户反馈「跳跃式缓存」）。设上限防死循环。
  final Map<String, int> _byteAttempts = <String, int>{};
  static const int _maxByteAttempts = 3;
  /// 上次观察到的缓存代际：clearCache/_evict 删字节后 generation 递增，
  /// 据此清掉失效的绿标与重试计数，让被淘汰的集重新进入预载队列。
  int _seenCacheGeneration = 0;

  /// 缓存被清/淘汰时由 VideoPreloadService 回调：立即重启预载队列。
  /// 队列内部有 _prefetchDraining 防重入，淘汰发生在队列内时本次回调会被挡住、
  /// 由循环下一轮的 generation 检查接管；手动清缓存（队列已停）时能真正重启。
  void _onPreloadCacheChanged() {
    if (_closed) return;
    unawaited(_prefetchNext());
  }

  /// 已看过（标记已清除）的集，其磁盘缓存也要删除，形成真正的滚动窗口：
  /// 只保留「当前集及之后未播」的字节，身后的缓存随播放推进即时释放，
  /// 不必等缓存大小上限触发淘汰，也不用手动点清理。
  ///
  /// 时机：必须在起播「成功之后」调用——命中缓存的当前集正从 127.0.0.1/vp
  /// 读盘，删早了会掐断正在播的流。因此只删集号 < 当前集的缓存，当前集
  /// 原样保留。删除走 [VideoPreloadService.removeCache]，会递增代际并回调
  /// _onPreloadCacheChanged 让队列续跑（随后 _prefetched 里失效项被清掉）。
  /// [includeCurrent] 只在整部播完、播放器已停的终局清理时置 true。
  void _removeWatchedCache(int line, int episode, {bool includeCurrent = false}) {
    if (!Pref.shortDramaPreload) return;
    final prefix = '$line:';
    // 先收集再统一处理：必须从 _prefetched/cachedEpisodes 移除「之后」才删
    // 文件。因为 removeCache 会同步回调队列，若先删文件，队列 generation
    // 检查会看到「字节没了但标记还在」的集，误判为被淘汰而重新缓存。
    final stale = <T4PlayResult>[];
    for (final entry in _prefetched.entries.toList()) {
      final k = entry.key;
      if (!k.startsWith(prefix)) continue;
      final ep = int.tryParse(k.substring(prefix.length)) ?? -1;
      // 默认只删集号 < 当前集（当前集可能正从 vp 代理读盘）；
      // includeCurrent 仅供整部播完、内核已停的终局清理使用。
      if (ep < 0 || (includeCurrent ? ep > episode : ep >= episode)) continue;
      cachedEpisodes.remove(k);
      _prefetched.remove(k);
      stale.add(entry.value);
    }
    for (final r in stale) {
      VideoPreloadService.removeCache(r.url, r.headers);
    }
  }

  /// 整部播完的终局清理：连最后一集的磁盘缓存一起删掉。
  /// 先锁住预载队列再删——removeCache 的 generation 回调会重启队列，
  /// 不锁的话队列会立刻把刚删的当集重新下回来。下一次 playEpisode 解锁。
  void _clearFinishedEpisodeCache() {
    if (!Pref.shortDramaPreload) return;
    _preloadStoppedAfterFinish = true;
    _removeWatchedCache(
      lineIndex.value,
      episodeIndex.value,
      includeCurrent: true,
    );
  }

  /// 已完成字节缓存、但还没播到的集（选集面板标绿用）。
  /// key = lineIndex:episodeIndex，与 _prefetched 同一键；Rx 让选集 UI 实时刷新。
  /// 只在 warm 完整落盘后置位；播到该集时移除（Watching 态不再算「待播缓存」）。
  final RxSet<String> cachedEpisodes = RxSet<String>();

  bool isEpisodeCached(int line, int episode) =>
      cachedEpisodes.contains('$line:$episode');

  /// 当前线路已缓存未播的集索引（选集面板标绿）：从 line:ep 集合中筛出本线路。
  /// 播放线路再过滤掉「当前集及之前」——预载下载是异步的，可能在用户已经
  /// 播过/跳过该集之后才落盘，此时内存标记会被重新加回；这里按实时进度
  /// 兜底过滤，保证绿只出现在真正待播的后续集上（截图里 1580/1581 落后
  /// 于当前 1585 还显示绿色的根因）。
  Set<int> cachedIndicesForLine(int line) {
    final indices = cachedEpisodes
        .where((k) => k.startsWith('$line:'))
        .map((k) => int.tryParse(k.split(':').last) ?? -1)
        .where((i) => i >= 0)
        .toSet();
    if (line == lineIndex.value) {
      final current = episodeIndex.value;
      return indices.where((i) => i > current).toSet();
    }
    return indices;
  }

  /// 起播后启动/续跑串行预取队列：从当前集（用户点的那集）开始，
  /// 一次只解析一集，避免瞬间打爆源站。
  /// 队列在每轮循环里重新计算从当前集往后的集，用户中途切集后自动跟到新位置。
  Future<void> _prefetchNext() async {
    if (!Pref.preloadNextEpisode && !Pref.shortDramaPreload) return;
    if (_prefetchDraining || _preloadStoppedAfterFinish) return;
    _prefetchDraining = true;
    try {
      while (true) {
        // 离开播放页（返回/删收藏/删历史）后 _closed=true：立即收手，
        // 不再解析/下载后续集。onClose 另调 cancelActive 掐断在飞下载。
        if (_closed) break;
        // 播完终局清理会置位：正在飞的队列也要立刻收手，别把刚清的集补回来
        if (_preloadStoppedAfterFinish) break;
        // 缓存被清/被淘汰后 generation 递增：清掉失效的绿标与重试计数，
        // 让这些集重新进入队列。否则用户清缓存后队列误以为「都处理完了」，
        // 再也不往后预载（清图片缓存重启 controller 才恢复的现象即源于此）。
        final gen = VideoPreloadService.cacheGeneration;
        if (gen != _seenCacheGeneration) {
          _seenCacheGeneration = gen;
          // 只处理「字节已不在」的集：移掉绿标、重置其失败计数（它曾成功过，
          // 是淘汰/清理导致字节丢失，应当重新缓存），并丢弃解析缓存让它
          // 重新解析（直链可能已刷新）。曾失败但从未成功的集不动计数，
          // 避免坏源借淘汰无限重试。
          for (final k in _prefetched.keys.toList()) {
            final r = _prefetched[k]!;
            if (!VideoPreloadService.isReady(r.url, r.headers)) {
              // 曾成功缓存（绿标在）→ 淘汰/清理导致字节丢失，允许重新缓存
              final wasCached = cachedEpisodes.contains(k);
              cachedEpisodes.remove(k);
              if (wasCached) _byteAttempts[k] = 0;
              _prefetched.remove(k); // 直链可能已刷新，重新解析
            }
          }
        }
        final lineIdx = lineIndex.value;
        if (lineIdx >= lines.length) break;
        final seq = playSequence();
        final pos = seq.indexOf(episodeIndex.value);
        if (pos < 0 || pos >= seq.length) break;
        String? key;
        int? episode;
        // 从当前集开始（含当前集）：用户点哪集就从哪集缓存，
        // 已播/跳过的集由下面的进度复核挡掉，不会倒回去补。
        for (final ep in seq.skip(pos)) {
          final k = '$lineIdx:$ep';
          if (_prefetching.contains(k)) continue;
          final cached = _prefetched[k];
          // 无缝预热不依附「本轮是否要解析/下载」：下一集即使早已缓存，
          // 也必须在播放当前集期间预置到第二播放器。旧实现只在
          // _prefetchOne 真正解析下一集时预热，预载队列一旦跑在播放前面，
          // 后续集全部命中缓存被跳过，committed 永远为 0（真机实锤）。
          // 内核侧对同 key+同源幂等，重复触发零开销。
          if (shouldPrimeCachedNext(
            isNextEpisode: ep == episodeIndex.value + 1,
            hasResult: cached != null,
          )) {
            unawaited(_primeSeamlessNext(k, cached!));
          }
          if (cached == null) {
            // 尚未解析 → 需要预取
            key = k;
            episode = ep;
            break;
          }
          // 已解析但字节未落盘（上次下载失败/被淘汰）→ 有限次重试，
          // 补齐被跳过的集；超过上限放弃，避免坏源导致队列死转。
          if (Pref.shortDramaPreload &&
              !VideoPreloadService.isReady(cached.url, cached.headers) &&
              (_byteAttempts[k] ?? 0) < _maxByteAttempts) {
            key = k;
            episode = ep;
            break;
          }
        }
        if (key == null || episode == null) break;
        _prefetching.add(key);
        await _prefetchOne(lineIdx, episode, key);
        _prefetching.remove(key);
        // 让出带宽给当前集：一集完整落盘后稍歇一会再预下一集，
        // 避免长时间占满上行/下行连接导致正片反复缓冲。
        await Future.delayed(const Duration(seconds: 3));
      }
    } finally {
      _prefetchDraining = false;
    }
  }

  Future<void> _prefetchOne(int lineIdx, int episode, String key) async {
    try {
      // 解析结果已有（上次解析成功但字节没下下来）→ 复用，别再打接口；
      // 只有失败重试且字节仍不 ready 时才走到这里，重打接口纯属浪费源站。
      T4PlayResult? result = _prefetched[key];
      if (result == null) {
        final line = lines[lineIdx];
        var playUrl = line.episodes[episode].url;
        var playFlag = line.name;
        // merge 线路：同样先前置换真（缓存命中则零开销）
        if (_mergeMode) {
          final real = await _resolveMergePlayUrl(episode);
          if (_closed || lineIdx != lineIndex.value || real == null) return;
          playUrl = real.url;
          playFlag = real.flag;
        }
        if (lineIdx != lineIndex.value) return;
        // 预取是后台动作，预算可比前台起播更紧：本地引擎源仍跟档位走
        //（档位是用户对「等源多久」的显式选择，后台预取不该偷偷截断它）
        result = await LocalSourceLimits.runForSite<T4PlayResult>(
          site,
          resolver.resolve(playUrl: playUrl, flag: playFlag),
          'play',
          httpFallback: const Duration(seconds: 20),
        );
        if (_closed || lineIdx != lineIndex.value) return;
        // 嗅探型（parse=1 页面地址 / 非 http 源内标识）后台做不了，不缓存
        if (result.type == PlayType.sniff ||
            (result.type == PlayType.direct &&
                !result.url.startsWith('http') &&
                result.qualities.isEmpty)) {
          return;
        }
        _prefetched[key] = result;
      } else if (lineIdx != lineIndex.value) {
        return;
      } else if (VideoPreloadService.isReady(result.url, result.headers)) {
        // 字节已就绪（别的路径刚下好）：无需重试
        return;
      }
      // 解析期间用户可能已连播/跳过好几集：落盘前再校验一次，别把流量
      // 花在已经播过的集上，更不能在播过之后把绿标重新贴回去。
      // 当前集也在缓存范围内（点哪集从哪集开始），只允许漏掉已经播过的集
      if (_closed || lineIdx != lineIndex.value ||
          episode < episodeIndex.value) {
        return;
      }
      // 短剧预载：解析产物落袋后再拉视频字节，失败不影响正常切集。
      // 必须 await：否则队列会一边解析下一集、一边并行下载多集字节，
      // 与当前集播放抢带宽/连接（HLS 尤其明显，表现为正片转圈）。
      if (Pref.shortDramaPreload) {
        _byteAttempts[key] = (_byteAttempts[key] ?? 0) + 1;
        await _preloadBytes(result, episode, key);
      }
      // 双实例无缝：紧邻的下一集预置到第二播放器，停在首帧待交接。
      // 只在直链可播 + 开关开 + 预载开时生效；失败静默回落单实例。
      if (episode == episodeIndex.value + 1) {
        await _primeSeamlessNext(key, result);
      }
    } catch (_) {
      // 预取失败静默：真切到该集时走正常解析
    }
  }

  /// 预置下一集到 MPV 第二播放器实例（无缝换集，对照 ds_player 1.3.4）。
  /// 用与正式播放完全一致的 URL（含短剧回环代理改写）open 并停在首帧，
  /// 这样用户点「下一集」时内核可直接原子交接，省掉 open + 首帧等待黑屏。
  Future<void> _primeSeamlessNext(String key, T4PlayResult result) async {
    final plPlayer = player;
    if (plPlayer == null || !plPlayer.capabilities.seamless) return;
    if (!canPrimeSeamless(
      seamlessEnabled: Pref.seamlessPlayback,
      preloadEnabled: Pref.preloadNextEpisode,
      isDirectPlayable:
          result.type == PlayType.direct && result.url.startsWith('http'),
    )) {
      return;
    }
    if (_closed || lineIndex.value.toString() != key.split(':').first) return;
    try {
      final effective = await _usePreloadedResult(result);
      final playUrl = qualityUrlOf(effective);
      // 不对本地插件网关预热：第二实例会持续占着网关与本集解析/缓存抢连接，
      // 正是 20s 超时与 -138 断连的放大器（真机日志实证）。只缓存命中（/vp/）
      // 或外部直链才预热；字节缓存稍后就绪时预载队列会再触发一次。
      if (!isSafePrimeUrl(playUrl)) return;
      await plPlayer.prepareSeamlessNext(
        NetworkSource(videoSource: playUrl),
        key: key,
        httpHeaders: effective.headers,
        speed: plPlayer.basePlaybackSpeed,
      );
    } catch (_) {
      // 预置失败静默：正常切集链路不受影响
    }
  }

  /// 短剧预载：把解析出的直链字节落盘。时长限制按集生效：
  /// m3u8 由清单 EXTINF 判定；渐进流用 HEAD 的 Content-Length 做预算过滤。
  /// 缓存总量由用户在设置页填的「缓存大小上限」硬卡——到达上限后
  /// VideoPreloadService._evict 按最旧优先淘汰，不会无限往后缓存。
  Future<void> _preloadBytes(
      T4PlayResult result, int fromEpisode, String key) async {
    if (!Pref.shortDramaPreload) return;
    if (result.type != PlayType.direct || !result.url.startsWith('http')) return;
    // 下载可能耗时数十秒：入口和落盘后都要按「当前播放进度」复核。
    // 从用户点的当集开始缓存（fromEpisode == 当前集允许），
    // 但已经播过/跳过的集不再补，避免异步落盘把绿标贴回旧集。
    if (lineIndex.value.toString() != key.split(':').first ||
        fromEpisode < episodeIndex.value) {
      return;
    }
    final limit = Pref.shortDramaPreloadMinutes;
    // 总预算 = 用户设置的缓存大小上限（MB→字节），不再按剩余集数放大。
    // 触碰上限即 _evict 淘汰最旧的，形成滚动窗口（无需用户手动清理）。
    final total = Pref.shortDramaPreloadMaxMb * 1024 * 1024;
    // 单集预算 = 缓存上限本身。旧实现用「时长上限×4MB/分钟」（15分钟档仅
    // 60MB），1080p 短剧单集常超 60MB → withinBudget 直接跳过 → 选集面板
    // 跳跃式发灰（166/167 绿、168 灰…）。既有总量上限兜底，单集不必再卡
    // 小阈值；只有超过整个缓存上限的异常大文件才跳过。m3u8 仍由 EXTINF
    // 时长判定（maxSeconds）拦截超档位的集。
    final effPerEpisode = total;
    final within = await VideoPreloadService.withinBudget(
        result.url, result.headers, effPerEpisode);
    if (_closed || !within) return;
    final ok = await VideoPreloadService.warm(
      result.url,
      result.headers,
      maxBytes: effPerEpisode,
      maxSeconds: limit * 60,
      totalBudgetBytes: total,
    );
    // 下载期间用户可能已退出页面：不再贴绿标/改内核进度（controller 已废）
    if (_closed) return;
    // 完整落盘才标记，选集面板据此把「已缓存未播」的集标绿。
    // 落盘期间用户可能已播到/越过该集，复核进度，绝不把绿标贴回已播集。
    if (ok &&
        VideoPreloadService.isReady(result.url, result.headers) &&
        lineIndex.value.toString() == key.split(':').first &&
        fromEpisode >= episodeIndex.value) {
      cachedEpisodes.add(key);
      // 当前集后台补绿：起播时字节还没落盘，_startPlay 只能按直链把
      // isFullyCached 判为 false。现在整集已在本地，补上进度条整条绿，
      // 让「点哪一集就从哪一集缓存」有可见反馈——尤其最后一集没有后续
      // 集可标绿，不补这一下用户会以为压根没缓存。切集时 _startPlay 会
      // 按新 URL 重算，不会把绿标残留到下一集。
      if (fromEpisode == episodeIndex.value) {
        final p = player;
        if (p != null) {
          p.isFullyCached.value = true;
          p.cachedUntil.value = p.duration.value;
        }
      }
    }
  }

  /// 命中预载缓存：把播放 URL 换成回环代理（请求头由代理注入播放器不可见），
  /// 未命中原样返回。rawUrl/rawHeaders 保留，代理异常时宿主仍可直连自愈。
  Future<T4PlayResult> _usePreloadedResult(T4PlayResult result) async {
    if (!Pref.shortDramaPreload) return result;
    if (result.type != PlayType.direct || !result.url.startsWith('http')) {
      return result;
    }
    if (!VideoPreloadService.isReady(result.url, result.headers)) return result;
    final qualities = <T4Quality>[];
    for (final q in result.qualities) {
      if (q.url.startsWith('http') &&
          VideoPreloadService.isReady(q.url, result.headers)) {
        qualities.add(T4Quality(
          name: q.name,
          url: await VideoPreloadService.playableUrl(q.url, result.headers),
        ));
      } else {
        qualities.add(q);
      }
    }
    return T4PlayResult(
      type: result.type,
      url: await VideoPreloadService.playableUrl(result.url, result.headers),
      qualities: qualities,
      headers: const {},
      danmakuUrl: result.danmakuUrl,
      sniffScript: result.sniffScript,
      parseExtra: result.parseExtra,
      parseUrl: result.parseUrl,
      lrc: result.lrc,
      pic: result.pic,
      musicHint: result.musicHint,
      subs: result.subs,
      rawUrl: result.rawUrl ?? result.url,
      rawHeaders: result.rawHeaders ?? result.headers,
    );
  }

  Future<void> playEpisode(
    int line,
    int episode, {
    int seekSeconds = 0,
    bool keepPosition = false,
  }) async {
    debugPrint('[DSDEBUG] playEpisode: line=$line ep=$episode '
        'seek=$seekSeconds keepPos=$keepPosition cur=${StackTrace.current}');
    if (line >= lines.length) return;
    final episodes = lines[line].episodes;
    if (episode >= episodes.length) return;
    // 新一轮播放解锁「播完停预载」闸门（含重播当集 / 续播下一部）
    _preloadStoppedAfterFinish = false;
    // 匿名统计埋点（DISCLAIMER.md §9.1）：起播=「进详情→播放」主路径的真实
    // 第二行为（services/media/traffic_stat.dart）
    TrafficStat.onFeatureUse('#play');
    lineIndex.value = line;
    episodeIndex.value = episode;
    // 播放动作收口查看态：选集区跳回播放线路
    previewLine.value = -1;
    // 投屏会话接管（DLNA-CAST §6「重进同片投屏钮仍高亮」）：会话是别的
    // 实例留下的、投的还是本片 → 接管（owner 换本实例），本地不起播
    // （电视继续播），播放区显示投屏占位；此后切集走正常编排（换投）。
    // 必须在 _switching=true 之前拦截，防编排标志残留
    if (CastService.to.active &&
        !identical(CastService.to.owner, this) &&
        CastService.to.castVodId == vod.vodId) {
      CastService.to.owner = this;
      castTakeover.value = true;
      resolving.value = false;
      playing.value = false;
      SmartDialog.showToast(
          '该影片正在投屏到 ${CastService.to.device.value?.name ?? '设备'}');
      return;
    }
    final ep = episodes[episode];
    _autoNextCounting = false;
    // 在飞 watchdog 取消 + 降级预算复位：新一轮编排绝不继承旧轮降级态
    //（§5.2-5：降级机制不得成为新的竞态源）
    _disarmFirstFrameWatch();
    _degradeExhausted = false;
    // 切集编排起点：旧内核的迟到 completed/position 事件从此刻起丢弃
    //（详见 _switching 字段注释； finally 收口清除，覆盖全部提前返回路径）
    _switching = true;
    // 字幕清理（SUBTITLE-DESIGN.md §4.5）：换集/换源/换线路统一清外挂
    _clearSubtitleForNewEpisode();
    // 播放链路归因 + 解析耗时计量（审计 play.start 用）
    LogBus.instance.beginTrace('play.start');
    final sw = Stopwatch()..start();
    // 新一轮播放使进行中的旧解析编排过期（解析中切换解析器/切集防竞态）
    final seq = ++_playSeq;
    // 切集过桥帧（2026-12-08 竞态修复）：只预约信号，由内核 setDataSource
    // 在 open() 前抓旧帧——那一刻旧帧还在，避免宿主异步抓帧被 clearFrozenFrame
    // 清掉或被 firstFrameAt 守卫丢弃（旧实现过桥帧从未真正显示过）。
    if (resolveSourceKind(site) == SourceKind.video) {
      player?.prepareSwitchFrame();
    }
    // 控制栏手选解析器（D6）：单跑语义，取用即清（resolve 非 jx 时自然丢弃）
    final manualParserId = _manualParserId;
    _manualParserId = null;

    // 跳过片头：历史进度未越过片头（< headSkip+5）才生效，取大者防回看被跳
    if (_headSkip > 0 && !keepPosition && seekSeconds < _headSkip + 5) {
      seekSeconds = math.max(seekSeconds, _headSkip);
    }

    // 提前创建内核（2026-09-12 播放器机制优化）：视频源点选集即挂载播放
    // 视图——嗅探/解析中控制栏可正常唤起（旧实现整个播放区被 loading 容器
    // 替换，手势层一起消失）。阅读源豁免（novel/comic 不创建内核）
    resolveStage.value = ResolveStage.fetching;
    playedViaParser.value = false; // 每集重置：直链/嗅探集不该显示解析入口
    activeParse.value = null; // 在用解析每集重置（弹窗展示态）
    tryingParse.value = null; // 尝试中解析每集重置（弹窗诊断态）
    currentParseUrl.value = ''; // jx 待解析 url 每集重置（弹窗两行门控）
    isJxEpisode.value = false; // jx 类标记每集重置（_playJxResult 重新置真）
    _proxyFallbackDone = false; // 代理回退每集一次
    _musicTakeoverDone = false; // 音乐接管每集一次（分流/兜底共用）
    audioTakeover.value = false; // 播放区封面态每集重置（音乐接管后置真）
    castTakeover.value = false; // 投屏占位态每集重置（换投/本地起播后按需置真）
    if (resolveSourceKind(site) == SourceKind.video) {
      await ensureLiveKernel(); // 死实例（切内核 release 窗口）检测重建
    }
    // 内核创建窗口可慢（插件 dlopen），用户在此窗口退出则链路就地中止
    if (_closed) return;
    resolving.value = true;
    playing.value = true;
    // 已播集的缓存清理推迟到 finally：此处到起播完成之间 result 尚未写回
    // _prefetched，过早删缓存触发的代际回调会让后台重复解析当前集。
    int? watchedCleanupEpisode;
    try {
      // merge 线路前置换真（docs/t4/MERGE-LIST-DESIGN.md §三）：episode.url
      // 暂存条目 vodId，先 detail 取首个非空线路第一集（url+线路名 flag）；
      // 换真后直链/嗅探/解析（jx）/push 链路与普通源完全同路径，零改写
      var playUrl = ep.url;
      var playFlag = lines[line].name;
      if (_mergeMode) {
        try {
          final real = await _resolveMergePlayUrl(episode);
          if (real == null) {
            resolving.value = false;
            playing.value = false;
            SmartDialog.showToast('该集获取播放地址失败，可换其他集');
            return;
          }
          playUrl = real.url;
          playFlag = real.flag;
        } catch (_) {
          resolving.value = false;
          playing.value = false;
          SmartDialog.showToast('该集获取播放地址失败，可换其他集');
          return;
        }
      }
      // 命中预解析缓存（_prefetchNext 预取的后续集）直接跳过解析接口
      final prefetchKey = '$line:$episode';
      var result = _prefetched[prefetchKey] ??
          // 整体解析超时（2026-10-17 本地源限速全局生效）：本地引擎源
          // （py/qjs/dr3）按档位表裁决——「无限制」档下用户明确选择了等
          // 源自然跑完，这里再用 20s 硬超时就是偷偷截断；HTTP 源（t4/cms）
          // 仍是 20s 快速失败（部分源上游解析接口挂 60-90s，dio 自身
          // 30s×重试会让页面无限转圈）
          await LocalSourceLimits.runForSite<T4PlayResult>(
              site,
              resolver.resolve(playUrl: playUrl, flag: playFlag),
              'play',
              httpFallback: const Duration(seconds: 20),
            );
      // 解析窗口（最长 20s）是快进快出退出的高发段：迟到结果不再起播
      if (_closed) return;
      _prefetched.remove(prefetchKey);
      // 正在播的集不再算「已缓存未播」，选集面板去掉它的绿标
      cachedEpisodes.remove(prefetchKey);
      // 已看过（标记已清除）的集磁盘缓存一并删除，推迟到 finally 执行：
      // 此刻 result 尚未写回 _prefetched，过早删会触发后台重复解析当前集。
      // 只删集号 < 当前集的，当前集可能正从 vp 代理读盘，原样保留。
      watchedCleanupEpisode = episode;

      // 嗅探：parse=1 页面地址、或直链解析后仍非 http 的源内标识（如 co_xxx）
      if (result.type == PlayType.sniff ||
          (result.type == PlayType.direct &&
              !result.url.startsWith('http') &&
              result.qualities.isEmpty)) {
        resolveStage.value = ResolveStage.sniff;
        final outcome = await SniffRunner.webSniff(
          result.url.isEmpty ? playUrl : result.url,
          timeoutMs: Pref.snifferTimeoutMs,
          siteKey: site.key,
          headers: result.headers,
        );
        if (outcome?.isHit == true) {
          result = PlayResolver.applyPlayRewrites(
            T4PlayResult(
              type: PlayType.direct,
              url: outcome!.url!,
              // 嗅探 referer 合并（pup-sniffer 同款：候选流 Referer=发起
              // 请求的播放页，防盗链流命中后直接可播）。大小写感知：源侧
              // 已下发任意大小写形态的 Referer 时不注入（防双重头，
              // resolvePlayHeaders 总闸另有归一兜底）
              headers: mergeSniffHeaders(result.headers, outcome.headers),
              danmakuUrl: result.danmakuUrl,
              // 嗅探只换 url，源侧下发的字幕轨照常携带（丢 subs 是
              // 「嗅探型源协议字幕不生效」缺口，全引擎字幕覆盖补齐）
              subs: result.subs,
            ),
            site.api,
          );
        } else if (outcome?.switchLine == true) {
          resolving.value = false;
          _switchToNextLineOrToast();
          return;
        } else if (!result.url.startsWith('http')) {
          // co@ 等非 http 标识嗅探失败 → 经 push_agent 兜底一次（docs/t4/PUSH-PROTOCOL.md）
          try {
            final pushed = await resolver.resolvePush('push://${result.url}');
            if (pushed != null) {
              result = pushed;
            }
          } on PushAgentMissingException catch (e) {
            resolving.value = false;
            SmartDialog.showToast(e.message == '该源使用了推送协议，请在接口中提供 push_agent 源'
                ? '暂不支持该链接'
                : e.message);
            return;
          } catch (_) {
            resolving.value = false;
            SmartDialog.showToast('暂不支持该链接');
            return;
          }
        }
      }

      // 嗅探窗口同样可长（WebView 加载页面）：结果归属时已退出/已换轮
      // 则中止——过期轮次不写 result（防旧轮产物覆盖新轮）
      if (_closed || seq != _playSeq) return;
      currentPlayResult.value = result;
      _resultGen = seq;

      // 阅读协议分派（docs/reader/READER-DESIGN.md §3.1）：novel/pics 不创建内核，
      // 内容交 detail 域 ReaderController（内嵌视图替换播放区）
      if (result.type == PlayType.novel || result.type == PlayType.pics) {
        resolving.value = false;
        playing.value = false;
        final reader = Get.isRegistered<ReaderController>()
            ? Get.find<ReaderController>()
            : null;
        if (reader == null) {
          SmartDialog.showToast('阅读器不可用');
          return; // 过渡态由 finally 兜底解除
        }
        // 章内进度恢复（旧记录缺字段按 0）：**仅当解析章 == 历史记录章**
        // 才生效——进详情按历史自动恢复时二者相等（回到上次位置）；
        // 用户从选集板切到其他章时必须从头，否则上一章的页码/滚动比例
        // 会被带进新章（实锤：切选集新章从 33/58 开始）。
        // 阅读器内翻章走 ReaderController.openChapter，自带清零，不经此路。
        final history = HistoryService.to.get(site.key, vod.vodId);
        final sameChapter = history != null &&
            (history['episodeIndex'] as int? ?? -1) == episode;
        reader
          ..novelScrollRatio = sameChapter
                ? ((history['readerScrollRatio'] as num?)?.toDouble() ?? 0)
                : 0
          ..comicPage =
              sameChapter ? ((history['readerPage'] as int?) ?? 0) : 0
          ..accept(result);
        // 自动全屏阅读：解析出阅读内容即自动进全屏阅读路由（等价替用户点
        // 「沉浸阅读」）。**只触发一次**（跳转即复位 _autoReader，2026-10-13
        // 用户拍板）：返回详情后点选集是「窗口内嵌预览/换章」意图，不再
        // 强跳全屏——想再全屏点「沉浸阅读」入口即可
        if (_autoReader) {
          // 过渡态结束：跳转发起即置 false，让正文渲染逻辑恢复正常
          // （用户从阅读返回时详情数据已就绪，直接看到详情页而非纯色底）
          _autoReader = false;
          rxAutoReaderTransition.value = false;
          Get.toNamed(Routes.reader);
        }
        return;
      }

      // 弹幕：切集/换源 clear + 重载（清三件套须在音乐接管 return 之前，
      // 防上一集弹幕残留到封面态）。装载点在各视频分派分支内——音乐接管
      // 不碰弹幕（2026-09-22 实锤：音乐播放曾误触发接口匹配）
      danmaku.clear();
      danmakuHasItems.value = false;
      danmakuCandidates.clear();
      if (result.type == PlayType.direct && result.url.isNotEmpty) {
        // 音乐播放器单点分流（docs/music/MUSIC-PLAYER-DESIGN.md §四）：开关开且
        // 产物为音频直链 → MusicController 接管（整季懒解析入队），不创建
        // 视频内核。分流判定收口此处，禁止散落选集面板/列表入口
        if (await _tryMusicTakeover(result)) return;
        // 本集解析产物留一份给预载队列：现在从当前集开始缓存，
        // 直接复用这份结果，别为正在播的集再打一次解析接口。
        _prefetched['$line:$episode'] = result;
        _startDanmakuLoad(result);
        // 视频内容才创建内核（阅读源预判豁免，docs/reader/READER-DESIGN.md §3.6）
        final plPlayer = await ensureLiveKernel(result: result);
        qualityIndex.value = 0;
        // 命中短剧预载缓存则走本机回环代理读盘；未命中原样直连
        final effective = await _usePreloadedResult(result);
        await _startPlay(
          qualityUrlOf(effective),
          effective.headers,
          seekSeconds: keepPosition ? plPlayer.position.value : seekSeconds,
          // 无缝交接 key：续播同样命中（commit 后对新实例直接 seek，无需
          // open，不黑屏、不丢进度）。仅 keepPosition（换面/切轨保进度）
          // 不传——那是同源重载，不该跳到预置的其它实例。
          seamlessKey: !keepPosition ? '$line:$episode' : null,
        );
        Audit.log('play.start',
            target: '${site.name}·${vod.vodName} ${ep.name}',
            after: {'resolve': '${sw.elapsedMilliseconds}ms'});
        unawaited(_prefetchNext());
      } else if (result.type == PlayType.parse && result.parseUrl != null) {
        _startDanmakuLoad(result);
        await _playJxResult(
          result,
          seq: seq,
          manualParserId: manualParserId,
          keepPosition: keepPosition,
          seekSeconds: seekSeconds,
        );
      } else {
        resolving.value = false;
        SmartDialog.showToast(
          result.type == PlayType.sniff
              ? '嗅探失败：该源需网页播放，可尝试换线路或换源'
              : '未获取到有效播放地址，可尝试换线路',
        );
      }
    } catch (e) {
      resolving.value = false;
      if (e is PushAgentMissingException) {
        SmartDialog.showToast(e.message);
      } else if (e is TimeoutException) {
        SmartDialog.showToast('解析超时，该源响应过慢，可重试或切换线路/源');
      } else {
        SmartDialog.showToast('播放失败：$e');
        if (Pref.proxyPlayEnabled) {
          SmartDialog.showToast('代理不可用，可关闭代理播放');
        }
      }
    } finally {
      // 编排终局（新源已接管或失败返回）恢复事件处理。正常路径此时
      // _startPlay 已完成、监听器已重绑到新源；解析失败路径也必须清，
      // 否则状态机永久短路（后续手动切集播完不再连播）。
      // 代际守卫：本编排已被更新的切集取代（seq 过期）时不清——快速连点
      // 切集下旧编排的 finally 晚于新编排启动执行，抢先清会重开事件窗口
      if (seq == _playSeq) _switching = false;
      // 过渡态兜底（书架入口）：编排结束仍未跳走 = 解析失败/被换线路拦下/
      // 源类型不是阅读 —— 必须解除，否则详情页停在纯色底空转。
      // 成功跳转的路径已在跳转前置 false（幂等，重复置无副作用）；
      // 代际守卫同样适用：过期编排不得解除新一代的过渡态。
      if (seq == _playSeq && rxAutoReaderTransition.value) {
        rxAutoReaderTransition.value = false;
      }
      // 已看过（标记已清除）的集，磁盘缓存也删除：起播完成后才执行，
      // 只删集号 < 当前集的，当前集可能正从 vp 代理读盘，原样保留。
      // 代际守卫：过期编排不得替新编排删缓存。
      if (seq == _playSeq && watchedCleanupEpisode != null) {
        _removeWatchedCache(line, watchedCleanupEpisode);
      }
    }
  }

  /// 控制栏手选解析器待消费 id（switchParser 置入，playEpisode 取用即清）
  String? _manualParserId;

  /// 播放代际号：每次 playEpisode 递增。解析中用户切换解析器/切集会重入
  /// playEpisode，旧编排的迟到结果按 seq 过期丢弃（防旧解析抢内核双开播）
  int _playSeq = 0;

  /// 当前 [currentPlayResult] 的归属代际（2026-10-17 切内核竞态根修）：
  /// result 赋值时记 `_playSeq`，换片清 -1。切内核据此判断 result 是否
  /// 属当前轮——属当前轮走「同源续播」快路径；换集/解析/嗅探编排进行中
  /// （result 还是上一集的）走「重走当前集完整编排」，防旧集起播覆盖
  int _resultGen = -1;

  // ---- 首帧 watchdog 与静默降级状态机（HARMONY-DIAG-DESIGN §5，宿主编排层，
  //      播放逻辑不进内核基类以下）----
  /// 首帧 watchdog：_startPlay 完成后武装，12s 无首帧触发降级；playEpisode
  /// 重入即取消——在飞 watchdog 绝不跨轮存活（§5.2-5，降级自身不造竞态）
  Timer? _firstFrameWatch;

  /// 连续降级计数（出画即清零；≥2 停止，防降级风暴 §5.2-1）
  int _degradeCount = 0;

  /// 降级预算耗尽：已落 error 态呈 ErrorRetry，本轮不再重入
  bool _degradeExhausted = false;

  /// 最近一次 _startPlay 的 URL/headers（降级重试同 URL 复现用）
  String? _lastPlayUrl;
  Map<String, String> _lastPlayHeaders = const {};

  /// 投屏消费（docs/player/DLNA-CAST-DESIGN.md §3/§5）：最近一次起播的
  /// URL/headers——投屏只消费解析产物，与内核选择无关（勿动 play_resolver）
  String? get lastPlayUrl => _lastPlayUrl;
  Map<String, String> get lastPlayHeaders => _lastPlayHeaders;

  /// 投屏面板/设备显示标题（片名 · 集名）
  String get castDisplayTitle {
    final name = stripNameHtml(vod.vodName);
    final line = lineIndex.value;
    if (line < 0 || line >= lines.length) return name;
    final eps = lines[line].episodes;
    final ep = episodeIndex.value;
    if (ep < 0 || ep >= eps.length) return name;
    return '$name · ${eps[ep].name}';
  }

  /// 播放控制层标题：剧名 · 第N集（第N集按选集序号，与源侧集名写法无关）。
  /// 内部读 Rx，控制层顶栏在 Obx 中调用闭包即可随切集/切线路实时更新。
  /// 多季资源读**播放线路**（lineIndex，非查看线路 previewLine）的季名，避免
  /// 源详情固定剧名（如「第九季」）与实际播放线路（如「第十一季」）不一致。
  String get playerDisplayTitle {
    final line = lineIndex.value;
    final lineName =
        line >= 0 && line < lines.length ? lines[line].name : null;
    return formatPlayerTitle(
      vod.vodName,
      episodeIndex.value,
      lineName: lineName,
    );
  }

  /// 播放控制层/常驻屏显标题（带总集数）：「剧名 · 第N集/全N集」。
  /// 总集数取当前播放线路（非查看线路）的集数；线路未就绪时退化为不带总数。
  String get playerDisplayTitleWithTotal {
    final line = lineIndex.value;
    final active = line >= 0 && line < lines.length ? lines[line] : null;
    return formatPlayerTitle(
      vod.vodName,
      episodeIndex.value,
      lineName: active?.name,
      totalEpisodes: active?.episodes.length,
    );
  }

  /// 武装首帧 watchdog：捕获当轮代际号，触发前二次校验（§5.2-5）
  void _armFirstFrameWatch() {
    _firstFrameWatch?.cancel();
    final seq = _playSeq;
    _firstFrameWatch = Timer(const Duration(seconds: 12), () {
      unawaited(_handlePlayStall(seq, '首帧超时12s'));
    });
  }

  void _disarmFirstFrameWatch() {
    _firstFrameWatch?.cancel();
    _firstFrameWatch = null;
  }

  /// watchdog 超时 / 内核显式 error 共同降级入口（§5.1 状态机，决策在
  /// degrade_policy 纯函数）。代际守卫：seq != _playSeq 直接放弃——解析
  /// 窗口内用户已切集/换解析器的，旧轮 watchdog 严禁抢占新轮内核（§5.2-5）
  Future<void> _handlePlayStall(int seq, String reason) async {
    // 页面已退出：不再 rebuild 内核/换内核/起播（onClose 与 watchdog 武装
    // 存在交错窗口，仅靠 disarm 不能全挡）
    if (_closed || seq != _playSeq) return;
    if (_switching || _degradeExhausted) return;
    final kernel = player;
    if (kernel == null) return;
    // 已出画判定补兜底（连播中断回归修复）：firstFrameAt 挂在 Exo 尺寸
    // 事件上，HLS 流尺寸可能迟到/恒 0x0 而画面正常（exo_kernel 内注释
    // 实锤的常态），单看它会把健康播放误判成静默挂起 → 误降级打断连播。
    // 位置在走即在播；真正起播挂死的视频位置恒 0。中途卡顿另有
    // _stallTicks/refreshPlayer 重试链兜底，不归 watchdog 管
    if (kernel.firstFrameAt != null || kernel.positionInMilliseconds > 0) {
      return;
    }
    final url = _lastPlayUrl;
    if (url == null) return;
    final kernelId = KernelId.parse(
        PlayDiag.current?.kernel ?? Pref.playerKernel.name);
    final sig = PlayDiag.sanitizeUrl(url);
    final action = degradeDecide(
      kernelId: kernelId,
      hwRenderOn: Pref.hwRender,
      // mpv 路径已可用（正在跑）；exo 路径才探测插件
      mpvAvailable: kernelId == KernelId.mpv ||
          await KernelPluginManager.ensureMpvLoaded() == null,
      degradeCount: _degradeCount,
      autoSwitchAllowed: Pref.autoSwitchKernel,
    );
    // 代际复检（§5.2-5）：ensureMpvLoaded 的 await 窗口内用户已切集/换
    // 解析器的，此轮降级整体作废——决策后必须复查才能执行
    if (seq != _playSeq) return;
    // 换内核快照（对齐控制栏 switchKernel resume 契约）：降级换面后
    // 原位续播不丢进度/倍速/全屏与方向。倍速取 basePlaybackSpeed：
    // 长按加压中降级，临时 3x 不能带进新内核
    final positionMs = kernel.positionInMilliseconds;
    final speed = kernel.basePlaybackSpeed;
    final wasFullScreen = kernel.isFullScreen.value;
    final wasVertical = kernel.isVertical.value;
    switch (action) {
      case DegradeAction.none:
        return;
      case DegradeAction.giveUp:
        PlayDiag.event('degrade.exhausted', '预算耗尽/不可降级');
        _surfaceDegradeFailure(
          kernel,
          Pref.autoSwitchKernel ? '连续降级仍无画面' : '播放失败（自动切换内核已关）',
        );
      case DegradeAction.hintExo:
        // D3：软解仍无首帧——不自动反向切 Exo（§5.2-1），提示用户
        PlayDiag.event('degrade.exhausted', 'mpv 软解仍无首帧');
        _surfaceDegradeFailure(kernel, '播放持续无画面，可切换 Exo 内核重试');
      case DegradeAction.softRebuild:
        // D1：硬解→软解重建（§5.1）。会话内记住该源须软解，重进免超时
        _degradeCount++;
        PlayDiag.event('degrade.trigger',
            'from=$kernelId reason=$reason count=$_degradeCount');
        PlayDiag.sessionEnd('timeout');
        _disarmFirstFrameWatch();
        PlayDiag.memoPut(sig, 'soft');
        await kernel.pause(notify: false);
        kernel.releasePlayCount();
        final fresh = await KernelFactory.rebuildSoftDecode();
        if (seq != _playSeq) return; // 重建窗口内已重入切集
        _restoreKernelViewState(fresh,
            wasFullScreen: wasFullScreen, wasVertical: wasVertical);
        player = fresh;
        // D6 设备级记忆登记（§5）：降级成功收口才计数，distinct 源去重
        PlayDiag.deviceMemoPut(sig);
        PlayDiag.preset('degrade.retry', 'D1 mpv硬解→软解 reason=$reason');
        await _startPlay(
          url,
          _lastPlayHeaders,
          seekSeconds: positionMs ~/ 1000,
          speed: speed,
          silent: true,
        );
        _armFirstFrameWatch();
      case DegradeAction.switchMpv:
        // D2：Exo→MPV 单向静默切换（§5.1）
        _degradeCount++;
        PlayDiag.event('degrade.trigger',
            'from=$kernelId reason=$reason count=$_degradeCount');
        PlayDiag.sessionEnd('timeout');
        _disarmFirstFrameWatch();
        final err = await KernelPluginManager.ensureMpvLoaded();
        if (err != null) {
          PlayDiag.event('degrade.exhausted', 'mpv 插件不可用: $err');
          _surfaceDegradeFailure(kernel, '播放失败，可安装 MPV 内核插件后重试');
          return;
        }
        if (seq != _playSeq) return; // 插件加载窗口内已重入切集
        PlayDiag.memoPut(sig, 'mpv');
        PlayDiag.preset('degrade.retry', 'D2 exo→mpv reason=$reason');
        await KernelSwitcher.switchKernel(
          current: kernel,
          target: KernelId.mpv,
          currentKey: KernelId.exo,
          // 静默降级不持久化：不改写用户的默认内核选择（本次混乱实锤：
          // 降级把用户设的 Exo 静默写成 MPV，重启后仍是 MPV）
          persistPref: false,
          resume: _kernelSwapResume(wasFullScreen, wasVertical),
        );
        if (seq != _playSeq) return; // 切换窗口内用户已重入切集
        // D6 设备级记忆登记（§5）：D2 切换收口才计数
        PlayDiag.deviceMemoPut(sig);
        SmartDialog.showToast('已切换兼容内核');
        await _startPlay(
          url,
          _lastPlayHeaders,
          seekSeconds: positionMs ~/ 1000,
          speed: speed,
          silent: true,
        );
        _armFirstFrameWatch();
    }
  }

  /// 换内核视图态回填（对齐控制栏 switchKernel resume 契约 §4.2）：全屏
  /// 标志先于 player 赋值落位——全屏路由页随 rxKernel 原位重建时直接按
  /// 全屏形态渲染，方向延续防竖屏源被误判横屏闪错
  void _restoreKernelViewState(
    PlayerKernel fresh, {
    required bool wasFullScreen,
    required bool wasVertical,
  }) {
    if (wasFullScreen) {
      fresh.isFullScreen.value = true;
      fresh.isVertical.value = wasVertical;
    }
  }

  /// 换内核换面回调（D2 降级 / memo 快路径同构上提，P2-2）：视图态回填 +
  /// player 换面；续播由调用方随后的 _startPlay 接管。
  Future<void> Function(PlayerKernel fresh) _kernelSwapResume(
          bool wasFullScreen, bool wasVertical) =>
      (fresh) async {
        _restoreKernelViewState(fresh,
            wasFullScreen: wasFullScreen, wasVertical: wasVertical);
        player = fresh;
      };

  /// 当前画质直链（qualities 空/越界回退 result.url）——起播/手动切内核/
  /// 播放链接弹窗/IDM 下载的统一取值口径（P2-2 上提，四处重复归一）
  String qualityUrlOf(T4PlayResult result) {
    final qs = result.qualities;
    if (qs.isEmpty) return result.url;
    return qs[qualityIndex.value.clamp(0, qs.length - 1)].url;
  }

  /// 批量下载直链解析（IDM+ url_list）：只解析用户勾选的 episodeIdxs
  /// （线路默认播放线路，可传查看线路——所见即所得）。逐集 resolve 只收
  /// direct http 直链（jx/嗅探集链接短期有效或非直链，跳过不阻塞），
  /// 与播放同路径 applyProxy 包代理（headers 编进 URL，IDM 直达实测可用）。
  /// onProgress(done,total) 报进度；cancelRequested 返回 true 时中止
  /// （已完成部分保留由调用方决定去向）。逐集 8s 超时快失败。
  Future<({List<String> urls, List<String> names, int skipped})>
      resolveDownloadUrls(
    List<int> episodeIdxs, {
    int? line,
    void Function(int done, int total)? onProgress,
    bool Function()? cancelRequested,
  }) async {
    final urls = <String>[];
    final names = <String>[];
    var skipped = 0;
    if (lines.isEmpty || episodeIdxs.isEmpty) {
      return (urls: urls, names: names, skipped: skipped);
    }
    final lineIdx = (line ?? lineIndex.value).clamp(0, lines.length - 1);
    final playLine = lines[lineIdx];
    final eps = playLine.episodes;
    for (var k = 0; k < episodeIdxs.length; k++) {
      final i = episodeIdxs[k];
      if (cancelRequested?.call() == true) break;
      if (i < 0 || i >= eps.length) {
        skipped++;
        onProgress?.call(k + 1, episodeIdxs.length);
        continue;
      }
      var playUrl = eps[i].url;
      // flag 与 playEpisode 同口径：merge 线路换真 flag（按 flag 路由的源
      // 如 DS音乐不带真 flag 会拿到不同结果），普通源 = 线路名
      var playFlag = playLine.name;
      if (_mergeMode) {
        try {
          final real = await _resolveMergePlayUrl(i);
          if (real == null) {
            skipped++;
            onProgress?.call(k + 1, episodeIdxs.length);
            continue;
          }
          playUrl = real.url;
          playFlag = real.flag;
        } catch (_) {
          skipped++;
          onProgress?.call(k + 1, episodeIdxs.length);
          continue;
        }
      }
      try {
        // 批量导链：本地引擎源跟「本地源限速」档位（无限制档不截断，
        // 用户取消按钮是唯一出口）；HTTP 源保持 8s 快失败——整批几十集，
        // 单集慢拖住全部没有意义
        final result = await LocalSourceLimits.runForSite(
          site,
          resolver.resolve(playUrl: playUrl, flag: playFlag),
          'play',
          httpFallback: const Duration(seconds: 8),
        );
        var url = result.url;
        if (result.qualities.isNotEmpty) url = result.qualities.first.url;
        if (result.type == PlayType.direct && url.startsWith('http')) {
          // 下载链路仅 applyProxy 不套 applyFixAd（FIXAD-M3U8-DESIGN）：
          // IDM+ 对清单的消费行为不可控，下载场景保持代理模板口径
          final proxied = PlayResolver.applyProxy(
            T4PlayResult(
              type: PlayType.direct,
              url: url,
              headers: result.headers,
            ),
            site.api,
          );
          urls.add(proxied.url);
          names.add(IdmDownloader.buildFilename(
                vodName: vod.vodName,
                epName: eps[i].name,
                url: proxied.url,
              ) ??
              '第${i + 1}集');
        } else {
          skipped++;
        }
      } catch (_) {
        skipped++;
      }
      onProgress?.call(k + 1, episodeIdxs.length);
    }
    return (urls: urls, names: names, skipped: skipped);
  }

  /// 换片/换源共用重置链（_playNextVod/_applySwitchedSite 近逐行重复上提，
  /// P2-2）：停播 + 清预取 + 终止音乐接管 + 清播放/merge/弹幕匹配上下文 +
  /// 重置收藏/列表态并重新拉详情。差异项（freshStart/toast/入口 id/history
  /// revive）由调用方各自补。
  void _resetForReloading(T4Vod newVod) {
    player?.pause();
    // 旧片的网关段缓存清空（PERF B0-5）：解密产物对新片无意义，立即释内存
    clearDrpy3SegCache();
    _prefetched.clear();
    _prefetching.clear();
    cachedEpisodes.clear();
    // 音乐接管态随片/源失效：audioTakeover 卡 true 时播放区永远显示封面
    // 不渲染内核（「没法播」的视觉根因）；接管中的旧队列属旧 vod，即行
    // 终止（新片/源为音乐源时会在接管时重建队列）
    if (audioTakeover.value) {
      audioTakeover.value = false;
      _musicTakeoverDone = false;
      if (Get.isRegistered<MusicController>()) {
        unawaited(MusicController.to.stopAndClear());
      }
    }
    // 清阅读/播放状态：防旧 currentPlayResult 残留渲染旧内容
    currentPlayResult.value = null;
    _resultGen = -1;
    // merge 上下文随片/源失效（防旧 tid 打到新源的 category 接口上）
    _mergeMode = false;
    _mergeTid = null;
    _mergeCategoryName = null;
    _mergePlayUrlCache.clear();
    vod = newVod;
    isFavorite.value = FavoriteService.to.isFav(site.key, vod.vodId);
    lines.value = [];
    loading.value = true;
    error.value = '';
    _fetchDetail();
  }

  /// 降级预算耗尽/不可降级：落 error 态呈 ErrorRetry（现状 UI），附诊断指引
  void _surfaceDegradeFailure(PlayerKernel kernel, String hint) {
    _degradeExhausted = true;
    SmartDialog.showToast('$hint，可到关于页生成诊断报告');
    kernel.dataStatus.value = DataStatus.error;
  }

  /// 降级记忆消费（§5.2-2）：该源曾证实须软解/须换内核 → 起播前直接应用，
  /// 不再踩一遍 12s 超时等待。无记忆零开销（一次 LRU 查表）；前置条件
  /// 天然防重复应用（D1 后 hwRender 已关、D2 后内核已是 mpv）
  Future<void> _applyDegradeMemo(String url) async {
    final memo = PlayDiag.memoFor(PlayDiag.sanitizeUrl(url));
    final kernelId = KernelId.parseOrNull(PlayDiag.current?.kernel);
    final k = player;
    if (k == null) return;
    final wasFullScreen = k.isFullScreen.value;
    final wasVertical = k.isVertical.value;
    // D6 设备级短路（HARMONY-EXO-COMPAT-DESIGN §5）：会话内 ≥2 个不同源
    // Exo 解码失败并完成降级后，后续 Exo 起播前直接快路径换 MPV——同病
    // 相怜的源不再逐个重踩完整降级链（切内核黑帧 + toast）。等价用户手选
    // MPV 但**不写 Pref.playerKernel**（会话级记忆不持久化，冷启动即失效；
    // 手动切内核已在 switchKernel 清零）。快路径换面失败则留在 Exo 走正常
    // watchdog 降级链兜底。autoSwitchKernel 关：连 memo 快路径一并禁止，
    // 让 Exo 失败原样暴露（用户要求）
    if (PlayDiag.deviceMemoHot &&
        kernelId == KernelId.exo &&
        Pref.autoSwitchKernel) {
      PlayDiag.preset('degrade.memo', 'hit=device exo→mpv 快路径');
      final err = await KernelPluginManager.ensureMpvLoaded();
      if (err != null) return;
      await k.pause(notify: false);
      k.releasePlayCount();
      try {
        final fresh = await KernelFactory.createByKernel(KernelId.mpv);
        _restoreKernelViewState(fresh,
            wasFullScreen: wasFullScreen, wasVertical: wasVertical);
        player = fresh;
      } catch (e) {
        PlayDiag.preset('degrade.memo', 'hit=device 重建失败回 Exo: $e');
        // D6 分支前置条件 kernelId==exo（桌面恒 MPV 不可达），回退必为 Android Exo
        player = await KernelFactory.createByKernel(KernelId.exo);
      }
      return;
    }
    if (memo == null) return;
    if (memo == 'soft' && kernelId == KernelId.mpv && Pref.hwRender) {
      PlayDiag.preset('degrade.memo', 'hit=soft 起播前重建软解');
      await k.pause(notify: false);
      k.releasePlayCount();
      final fresh = await KernelFactory.rebuildSoftDecode();
      _restoreKernelViewState(fresh,
          wasFullScreen: wasFullScreen, wasVertical: wasVertical);
      player = fresh;
    } else if (memo == 'mpv' &&
        kernelId == KernelId.exo &&
        Pref.autoSwitchKernel) {
      final err = await KernelPluginManager.ensureMpvLoaded();
      if (err != null) return;
      PlayDiag.preset('degrade.memo', 'hit=mpv 起播前直切');
      await KernelSwitcher.switchKernel(
        current: k,
        target: KernelId.mpv,
        currentKey: KernelId.exo,
        persistPref: false, // 会话级记忆快路径：同 D2 不写默认内核
        resume: _kernelSwapResume(wasFullScreen, wasVertical),
      );
    }
  }

  /// jx=1 编排（docs/t4/PARSE-MANAGE-DESIGN.md §3.2）：官源判定 = jx url（响应
  /// url）命中平台域名（2026-09-08 优化，对齐 DrPlayer 正版规则）——正版走
  /// 解析器编排禁嗅探兜底；非官源解析池轮询后回落现状嗅探兜底（零回归）
  Future<void> _playJxResult(
    T4PlayResult result, {
    required int seq,
    required String? manualParserId,
    required bool keepPosition,
    required int seekSeconds,
  }) async {
    final parseUrl = result.parseUrl!;
    resolveStage.value = ResolveStage.jx;
    isJxEpisode.value = true; // 本集属解析类：失败也保持解析按钮可重试
    currentParseUrl.value = parseUrl; // 弹窗「解析链接」数据源（解析中即显示）
    tryingParse.value = null; // 新一轮轮询从零开始
    final flag = OfficialPlatforms.matchFlag(parseUrl);
    final outcome = await ParserPoller.poll(
      parseUrl: parseUrl,
      pool: ParseManager.to.resolvePool(),
      platformFlag: flag,
      manualId: manualParserId,
      sniff: _parseSniffer,
      // 过期即停（PERF B1-3）：旧轮询不再逐个开 WebView 空烧
      isStale: () => seq != _playSeq,
      // 弹窗诊断态：每个解析器开试前记录「谁 + 完整解析请求串」
      // （seq 过期守卫：解析中切集/换解析器，旧轮回调不得写入新轮状态）
      onTrying: (p, requestUrl) {
        if (seq != _playSeq) return;
        tryingParse.value = ActiveParse(
          name: p.name,
          parserUrl: p.url,
          isJson: p.isJson,
        );
      },
    );
    // 解析期间用户切换解析器/切集 → 本轮编排已过期，结果作废
    if (seq != _playSeq) return;
    switch (outcome) {
      case ParserPollHit(:final parser, :final direct):
        await _playParserDirect(
          parser: parser,
          directUrl: direct.url,
          directHeaders: direct.headers,
          sourceResult: result,
          seq: seq,
          keepPosition: keepPosition,
          seekSeconds: seekSeconds,
        );
      case ParserPollNeedConfig():
        // 防污染自愈（2026-09-12）：官源常规池失败后用停用中的解析器
        // 再搏一轮——一键探活在弱网设备会把全部解析器误杀并永久落库，
        // 此路径是自愈出口（命中即自动复活该解析器）
        if (await _parserDisabledPoolFallback(
          parseUrl: parseUrl,
          sourceResult: result,
          seq: seq,
          keepPosition: keepPosition,
          seekSeconds: seekSeconds,
        )) {
          return;
        }
        resolving.value = false;
        SmartDialog.showToast('该平台需要专用解析接口，请到 设置-播放-解析管理 配置');
      case ParserPollAllFailed():
        if (await _parserDisabledPoolFallback(
          parseUrl: parseUrl,
          sourceResult: result,
          seq: seq,
          keepPosition: keepPosition,
          seekSeconds: seekSeconds,
        )) {
          return;
        }
        resolving.value = false;
        SmartDialog.showToast('该平台的解析接口均失败，可换线路或更换解析接口');
      case ParserPollSingleFailed():
        resolving.value = false;
        SmartDialog.showToast('该解析接口未获取到视频地址，可尝试其他解析接口或换线路');
      case ParserPollStale():
        // 轮询过期中断（PERF B1-3）：用户已切集/换解析器，静默让位——
        // resolving 归新一轮编排管理，此处不动
        return;
      case ParserPollExhausted():
        // 现状兜底零回归：直接嗅探解析页（webSniff 内部含一次自动重载重试）
        final sniffed = await SniffRunner.webSniff(
          parseUrl,
          timeoutMs: Pref.snifferTimeoutMs,
          siteKey: site.key,
        );
        // 嗅探期间用户切换解析器/切集 → 过期结果作废（resolving 归新轮次管）
        if (seq != _playSeq) return;
        if (sniffed?.isHit == true) {
          final plPlayer = await ensureLiveKernel();
          // 兜底直连也算解析（2026-09-13 用户裁决）：解析池全败后嗅探原页
          // 命中同样置解析态——否则「本该有解析按钮的视频按钮消失」，且
          // 用户无从切换解析器重试
          playedViaParser.value = true;
          activeParse.value = const ActiveParse(name: '兜底直连');
          await _startPlay(
            sniffed!.url!,
            mergeSniffHeaders(result.headers, sniffed.headers),
            seekSeconds: keepPosition ? plPlayer.position.value : seekSeconds,
          );
          Audit.log('play.start',
              target:
                  '${site.name}·${vod.vodName} ${lines[lineIndex.value].episodes[episodeIndex.value].name}',
              after: {'via': 'jx-sniff'});
          // 从当前集开始缓存：复用兜底嗅探出的直链，别再解析一遍
          _prefetched['${lineIndex.value}:${episodeIndex.value}'] = T4PlayResult(
            type: PlayType.direct,
            url: sniffed.url!,
            headers: mergeSniffHeaders(result.headers, sniffed.headers),
          );
          unawaited(_prefetchNext());
        } else if (sniffed?.switchLine == true) {
          resolving.value = false;
          _switchToNextLineOrToast();
        } else {
          resolving.value = false;
          SmartDialog.showToast('该集需要网页解析，暂未获取到视频地址，可尝试换线路');
        }
    }
  }

  /// jx 解析命中后的开播（Hit 分支与停用池兜底轮共用，2026-09-12 抽取）
  Future<void> _playParserDirect({
    required T4Parser parser,
    required String directUrl,
    required Map<String, String> directHeaders,
    required T4PlayResult sourceResult,
    required int seq,
    required bool keepPosition,
    required int seekSeconds,
  }) async {
    // web 型命中补 Referer（2026-09-13 适配）：嗅探到的直链常带跨域防盗链，
    // 缺 Referer 会 403/403 样式卡住；解析站 origin 兜底，json 型响应 header
    // 已按 D7 透传不在此列（显式声明优先，不覆盖）
    final mergedDirect = Map.of(directHeaders);
    if (!parser.isJson &&
        !mergedDirect.keys.any((k) => k.toLowerCase() == 'referer')) {
      final u = Uri.tryParse(parser.url);
      if (u != null && u.host.isNotEmpty) {
        mergedDirect['Referer'] = '${u.scheme}://${u.host}';
      }
    }
    // TVBox header 透传（D7）：解析响应 header 并入播放请求头
    final directResult = PlayResolver.applyPlayRewrites(
      T4PlayResult(
        type: PlayType.direct,
        url: directUrl,
        headers: {...sourceResult.headers, ...mergedDirect},
        danmakuUrl: sourceResult.danmakuUrl,
        // 同嗅探重建：jx 解析只换 url，源侧 subs 照常携带
        subs: sourceResult.subs,
      ),
      site.api,
    );
    final plPlayer = await ensureLiveKernel();
    if (seq != _playSeq) return; // 解析窗口内已换集/换轮：本轮作废防抢内核
    qualityIndex.value = 0;
    currentPlayResult.value = directResult;
    _resultGen = seq;
    playedViaParser.value = true; // 本集经 jx 解析播放（按钮门控依据）
    activeParse.value =
        ActiveParse(name: parser.name, parserUrl: parser.url, isJson: parser.isJson);
    SmartDialog.showToast('解析成功：${parser.name}');
    await _startPlay(
      directResult.url,
      directResult.headers,
      seekSeconds: keepPosition ? plPlayer.position.value : seekSeconds,
    );
    Audit.log('play.start',
        target:
            '${site.name}·${vod.vodName} ${lines[lineIndex.value].episodes[episodeIndex.value].name}',
        after: {'via': 'jx:${parser.name}'});
    // 从当前集开始缓存：复用解析出的直链，别再解析一遍
    _prefetched['${lineIndex.value}:${episodeIndex.value}'] = directResult;
    unawaited(_prefetchNext());
  }

  /// 解析兜底轮（2026-09-12 防污染自愈）：官源常规池失败后，用**停用中**
  /// 的解析器再搏一轮——一键探活在弱网/DNS 分流设备会把全部解析器误杀并
  /// 永久落库，此路径是自愈出口；命中即自动复活该解析器。
  /// 返回 true = 已处理（开播成功或已过期），调用方不再落失败提示
  Future<bool> _parserDisabledPoolFallback({
    required String parseUrl,
    required T4PlayResult sourceResult,
    required int seq,
    required bool keepPosition,
    required int seekSeconds,
  }) async {
    final pool = ParseManager.to.disabledPool();
    if (pool.isEmpty) return false;
    SmartDialog.showToast('正在尝试已停用的解析接口…');
    final outcome = await ParserPoller.poll(
      parseUrl: parseUrl,
      pool: pool,
      sniff: _parseSniffer,
      isStale: () => seq != _playSeq,
    );
    if (seq != _playSeq) return true; // 过期：新轮次已接管
    if (outcome is! ParserPollHit) return false;
    ParseManager.to.revive(outcome.parser);
    SmartDialog.showToast('解析接口「${outcome.parser.name}」已自动恢复');
    await _playParserDirect(
      parser: outcome.parser,
      directUrl: outcome.direct.url,
      directHeaders: outcome.direct.headers,
      sourceResult: sourceResult,
      seq: seq,
      keepPosition: keepPosition,
      seekSeconds: seekSeconds,
    );
    return true;
  }

  /// 嗅探能力注入适配（SniffOutcome → String? 收口，parse_manager 不依赖
  /// pages/）；headers 透传解析器 p.header 给嗅探页（UA/Referer 注入）
  Future<String?> _parseSniffer(
    String url, {
    Duration? timeout,
    Map<String, String> headers = const {},
  }) async {
    final outcome = await SniffRunner.webSniff(
      url,
      timeoutMs: timeout?.inMilliseconds ?? Pref.snifferTimeoutMs,
      siteKey: site.key,
      headers: headers,
    );
    return outcome?.isHit == true ? outcome!.url : null;
  }

  /// 控制栏「解析」按钮可见性（§3.3）：当前结果 jx 待解析 或 解析池非空
  bool get showParserButton {
    // 仅 jx 解析类显示解析入口（2026-09-12 播放器机制优化）：直链/嗅探等
    // 非解析播放一律不显示——「全局解析池非空即显示」会让非解析源误挂
    // 解析组件。判定依据：
    // · 本集经 jx 解析播放（playedViaParser）——解析成功后 currentPlayResult
    //   已被直链结果覆盖，不能以 type==parse 判定播放中的集
    // · 本集属 jx 解析类（isJxEpisode）——解析失败（手选嗅探型未命中等）
    //   也保持按钮可见，用户可换解析器重试（2026-09-13 W1 实锤）
    // · 正在 jx 解析轮询中（结果未出，用户可中途换解析器）
    return playedViaParser.value ||
        isJxEpisode.value ||
        (resolving.value && resolveStage.value == ResolveStage.jx);
  }

  /// 控制栏手选解析器（D6）：记忆手选 → 仅用该解析器重解析当前集
  /// （失败不轮询，明确指定语义）；解析中画面不断，_startPlay 续播原进度
  Future<void> switchParser(String id) async {
    ParseManager.to.select(id);
    _manualParserId = id;
    await playEpisode(lineIndex.value, episodeIndex.value, keepPosition: true);
  }

  /// 解析器切换 bottom sheet（宿主 context，exo/mpv 控制栏共用入口）
  Future<void> switchParserPrompt(BuildContext context) async {
    await showParserSheet(context, this);
  }

  /// 控制栏内核切换（docs/player/CONTROL-BAR-UNIFY-DESIGN.md §4.2）：
  /// 快照（进度/倍速/播放态）→ 停旧 → 写回 Pref → 创建新内核 → 同 DataSource
  /// 续播；失败由 KernelSwitcher 自动回退原内核原位续播。
  ///
  /// 2026-10-17 用户诉求「视频没加载出来不应阻止切内核」：移除原解析态
  /// 拒绝与「非直链暂不支持」拒绝——起播中/失败后/解析编排中均可切，
  /// resume 按 [currentPlayResult] 归属分流：
  /// · result 属当前轮（_resultGen == _playSeq）且直链 → 同源续播快路径；
  /// · else（解析/嗅探/换集编排进行中，result 还是上一集的产物）→ 重走
  ///   当前集完整编排（playEpisode：含重新解析/嗅探）——语义 = 切内核即
  ///   播放管线整体重来，慢一点但绝不播错集。编排窗口内用户换集的（代际
  ///   已变）同样落此分支：新内核 + 用户的新集，两个操作都生效
  Future<void> switchKernel(KernelId target) async {
    final seq = _playSeq;
    var kernel = player;
    if (kernel != null && kernel.isClosed) {
      // 死实例（切内核 release 窗口）：清字段防 KernelSwitcher 操作已
      // 销毁实例（Rx 写已销毁对象抛异常），按无会话返回——真正的播放
      // 链会在下次换集/换源时经 ensureLiveKernel 重建
      player = null;
      kernel = null;
    }
    if (kernel == null) return;
    // 快照先行：换面过程中控制层/手势会异步读这些状态
    final positionMs = kernel.positionInMilliseconds;
    // 长按临时加压中切内核：带加压前的基准速度（带 3x 过去 = 新内核
    // 永久 3x，且旧内核的手势已断无人复位）
    final speed = kernel.basePlaybackSpeed;
    final wasPlaying = kernel.playerStatus.value.isPlaying;
    final wasFullScreen = kernel.isFullScreen.value;
    // 播放方向一并快照：新内核的 isVertical 由视频尺寸事件异步判定，
    // 换面时不写回会先闪一次错误方向的画面
    final wasVertical = kernel.isVertical.value;
    // D6 边界（HARMONY-EXO-COMPAT-DESIGN §5）：手动切内核 = 用户显式否决
    // 设备级快路径，会话级记忆清零（防单一坏源把整台设备的 Exo 打入冷宫）
    PlayDiag.deviceMemoReset();

    resolving.value = true;
    try {
      // §4.2 全屏中切换 = **原位换面**：全屏路由页（KernelFullscreenPage）
      // Obx 监听 rxKernel，下面 resume 里 `player = fresh` 一赋值全屏视图
      // 即随新内核原位重建——不 pop 路由、不重置方向/系统栏（D1 状态无缝：
      // 仅一次换面黑帧）。旧实现「退全屏→换→重进全屏」会横屏→竖屏→横屏
      // 闪现，已废弃
      await KernelSwitcher.switchKernel(
        current: kernel,
        target: target,
        currentKey: Pref.playerKernel,
        resume: (fresh) async {
          _restoreKernelViewState(fresh,
              wasFullScreen: wasFullScreen, wasVertical: wasVertical);
          player = fresh;
          final r = currentPlayResult.value;
          if (_resultGen == _playSeq &&
              r != null &&
              r.type == PlayType.direct &&
              r.url.isNotEmpty) {
            // 快路径：结果属当前轮 → 同源换面续播（不重新解析）
            await _startPlay(
              qualityUrlOf(r),
              r.headers,
              seekSeconds: positionMs ~/ 1000,
              speed: speed,
              autoplay: wasPlaying,
              silent: true,
            );
          } else {
            // 解析/嗅探/换集编排进行中：result 不属当前轮 → 重走当前集
            // 完整编排（新内核上重新解析/嗅探；代际更迭令在飞旧链整体
            // 让位，防旧集起播覆盖）。进度不传：编排中本未起播，换集
            // 语义为从新集头部开始
            await playEpisode(lineIndex.value, episodeIndex.value);
          }
        },
      );
    } catch (e) {
      SmartDialog.showToast('切换失败：$e');
    } finally {
      // 走 playEpisode 分支时它已递增代际（自管 resolving），勿误清
      if (seq == _playSeq) resolving.value = false;
    }
  }

  /// 解码方式切换（docs/player/EXO-DECODER-MODE-DESIGN.md §4）：仅 Exo 内核；写
  /// Pref + 通道下发 + 当前集进度续播——native 偏好在 controller 创建时
  /// 读取，不重播不生效（对齐 switchQuality 编排）。强制语义 = 尽力并回退
  /// （hw 失败仍回退软解，toast/菜单明示），见设计文档 §3 语义矩阵。
  Future<void> switchDecoderMode(String mode) async {
    // 模拟器无视频硬解（转译环境硬解初始化有 native crash 风险），hw 拦截
    final normalized = ExoKernel.normalizeMode(mode);
    if (normalized != mode) {
      SmartDialog.showToast('模拟器无硬件解码，已保持自动');
      mode = normalized;
    }
    if (Pref.exoDecoderMode == mode) return;
    final kernel = player;
    final result = currentPlayResult.value;
    // 2026-10-17 口径对齐 switchKernel：解析态拒绝改精确代际判断——
    // result 属当前轮（起播中/失败后）即可切；换集/解析编排中 result
    // 还是上一集的产物，续播会播错集
    if (resolving.value && _resultGen != _playSeq) {
      SmartDialog.showToast('正在解析播放地址，请稍后再试');
      return;
    }
    if (kernel is! ExoKernel ||
        result == null ||
        result.type != PlayType.direct ||
        result.url.isEmpty) {
      SmartDialog.showToast('当前内容不支持切换解码方式');
      return;
    }
    Pref.exoDecoderMode = mode;
    final positionMs = kernel.positionInMilliseconds;
    // 长按加压中切解码方式：带基准速度，别把临时 3x 固化
    final speed = kernel.basePlaybackSpeed;
    await _startPlay(
      result.url,
      result.headers,
      seekSeconds: positionMs ~/ 1000,
      speed: speed,
      silent: true,
    );
  }

  void _switchToNextLineOrToast() {
    if (lineIndex.value + 1 < lines.length) {      playEpisode(lineIndex.value + 1, 0);
    } else {
      SmartDialog.showToast('已是最后一条线路');
    }
  }

  /// 音乐接管兜底标记（每轮 playEpisode 重置；_startPlay 的 isAudioTrack
  /// 延迟检查与直链分流共用，防二次接管）
  bool _musicTakeoverDone = false;

  /// 弹幕接口匹配（todo4#11）：当前集候选列表与挂载防竞态标记
  final danmakuCandidates = <DanmakuCandidate>[];
  DanmakuCandidate? _danmakuPicked;

  /// 当前选中的匹配候选（弹幕列表面板高亮用）
  DanmakuCandidate? get danmakuPicked => _danmakuPicked;

  /// 源未回弹幕时异步匹配（搜索→择优→拉取→注入），全程静默：
  /// 开关关直接跳过；接口不可达/零候选无感。挂载前校验集未切换，
  /// 防慢接口回包错挂到别的集。
  /// 零候选提示去重（danmu-search）：每部片只提示一次手动搜索，防连播刷屏
  String? _danmakuHintFor;

  /// 手动匹配记忆键（danmu-search）：源+片+集粒度，跨线路稳定（不用播放
  /// url——换线路/换画质会变）
  String danmakuManualKey(int epIdx) => '${site.key}:${vod.vodId}|$epIdx';

  /// 弹幕装载入口（仅直链/解析两类视频产物调用，音乐接管态到不了这里）：
  /// 源显式给 danmaku 直接下载（源的明确意图，不受时长门槛约束）；否则走
  /// 接口自动匹配（todo4#11，异步挂载不阻塞起播；开关关/接口不可达静默）
  void _startDanmakuLoad(T4PlayResult result) {
    if (result.danmakuUrl.isNotEmpty) {
      danmaku.load(result.danmakuUrl).then((_) {
        danmakuHasItems.value = danmaku.hasDanmaku;
      });
    } else {
      _matchDanmakuAsync();
    }
  }

  /// 自动匹配时长门槛（2026-09-22）：等内核报出视频时长（起播后 duration
  /// 才非 0），低于 [Pref.danmakuMinDurationMin] 分钟即放弃——短剧/短内容
  /// 不发无谓的接口请求。返回 true = 通过。最多等 15s 拿不到时长（极慢
  /// 起播/坏流）按不通过处理，保守方向是宁可不匹配。
  Future<bool> _waitDanmakuDurationGate(String vodId, int epIdx) async {
    final minMin = Pref.danmakuMinDurationMin;
    if (minMin <= 0) return true; // 门槛关闭
    for (var i = 0; i < 30; i++) {
      final dur = player?.duration.value ?? 0;
      if (dur > 0) return DanmakuMatchService.passDurationGate(dur, minMin);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      // 等待期间切集/换源/音乐接管 → 中止（口径同回包校验）
      if (episodeIndex.value != epIdx ||
          currentPlayResult.value == null ||
          audioTakeover.value) {
        return false;
      }
    }
    debugPrint('[DanmakuMatch] duration not ready in 15s, skip auto match');
    return false;
  }

  Future<void> _matchDanmakuAsync() async {
    if (!Pref.danmakuAutoMatch || audioTakeover.value) return;
    final vodId = vod.vodId;
    final epIdx = episodeIndex.value;
    String epName = '';
    try {
      epName = lines[lineIndex.value].episodes[epIdx].name;
    } catch (_) {}
    // 手动匹配记忆优先（danmu-search）：用户搜过并选中的映射直接用，
    // 不再自动搜索（用户明确选过的候选权威性高于择优算法）
    final manual = DanmakuCandidate.fromJsonOrNull(
        Pref.danmakuManualMap[danmakuManualKey(epIdx)] ?? '');
    if (manual != null) {
      _danmakuPicked = manual;
      final items = await DanmakuMatchService.loadByCandidate(manual);
      // 回包时可能已切集/换源/音乐接管：状态变了就丢弃
      if (vod.vodId != vodId ||
          episodeIndex.value != epIdx ||
          currentPlayResult.value == null ||
          audioTakeover.value) {
        return;
      }
      if (items.isNotEmpty) {
        danmaku.setItems(items);
        danmakuHasItems.value = true;
      }
      return;
    }
    try {
      // 时长门槛（手动记忆不设——用户明确配置过的映射权威高于启发式）
      if (!await _waitDanmakuDurationGate(vodId, epIdx)) return;
      // 标题回退链（清洗版 → 原始版）：源侧标题常带【更新至xx集】等后缀，
      // 直接搜必空（2026-09-21 依 danmu_api 文档 §4.2 补齐）
      final candidates = await DanmakuMatchService.searchWithFallback(
        vod.vodName,
        episodeHint: epName,
      );
      danmakuCandidates
        ..clear()
        ..addAll(candidates);
      if (candidates.isEmpty) {
        // 零候选引导（danmu-search）：每部片只提示一次，防连播刷屏
        if (_danmakuHintFor != vodId) {
          _danmakuHintFor = vodId;
          SmartDialog.showToast('未匹配到弹幕，可在弹幕列表面板手动搜索');
        }
        return;
      }
      final picked = DanmakuMatchService.pickEpisode(
          candidates, vod.vodName, epName);
      if (picked == null) return;
      _danmakuPicked = picked;
      // 一步式候选带 directUrl，两跳式带 episodeId —— loadByCandidate 分流
      final items = await DanmakuMatchService.loadByCandidate(picked);
      // 回包时可能已切集/换源/音乐接管：状态变了就丢弃
      if (vod.vodId != vodId ||
          episodeIndex.value != epIdx ||
          currentPlayResult.value == null ||
          audioTakeover.value) {
        return;
      }
      if (items.isNotEmpty) {
        danmaku.setItems(items);
        danmakuHasItems.value = true;
      }
    } catch (e) {
      debugPrint('[DanmakuMatch] auto match failed: $e');
    }
  }

  /// 弹幕列表面板切换匹配候选（同名不同类型的解法）：切换后注入该集弹幕
  Future<void> switchDanmakuCandidate(DanmakuCandidate c) async {
    _danmakuPicked = c;
    final items = await DanmakuMatchService.loadByCandidate(c);
    if (items.isEmpty) {
      SmartDialog.showToast('该候选暂无弹幕');
      return;
    }
    danmaku.setItems(items);
    danmakuHasItems.value = true;
    Pref.saveDanmakuManual(
        danmakuManualKey(episodeIndex.value), JsonUtils.encode(c.toJson()));
    SmartDialog.showToast('已切换：${c.label}');
  }

  /// 弹幕手动搜索（danmu-search）：关键词由用户输入，不走标题回退链
  Future<List<DanmakuCandidate>> searchDanmaku(String keyword) =>
      DanmakuMatchService.search(keyword);

  /// 应用手动搜索选中的候选：注入 + 按「源+片+集」记忆（下次播放同集直接
  /// 用，优先于自动匹配）。返回结果 toast 文案。
  Future<String> applyManualDanmaku(DanmakuCandidate c) async {
    _danmakuPicked = c;
    final items = await DanmakuMatchService.loadByCandidate(c);
    if (items.isEmpty) return '该候选暂无弹幕，换个候选试试';
    danmaku.setItems(items);
    danmakuHasItems.value = true;
    try {
      Pref.saveDanmakuManual(
          danmakuManualKey(episodeIndex.value), JsonUtils.encode(c.toJson()));
    } catch (_) {}
    return '已加载 ${items.length} 条弹幕（已记住匹配）';
  }

  /// 清除当前集的手动映射并重新自动匹配（danmu-search）
  Future<void> resetDanmakuToAuto() async {
    Pref.removeDanmakuManual(danmakuManualKey(episodeIndex.value));
    danmaku.setItems(const []);
    danmakuHasItems.value = false;
    _danmakuPicked = null;
    SmartDialog.showToast('已清除手动匹配，正在重新自动匹配');
    unawaited(_matchDanmakuAsync());
  }

  /// 音乐接管态（播放区 UI 分叉用）：true = 本集已交音乐播放器起播，
  /// 内核视图不再渲染（黑屏+加载中难看），播放区原位显示封面图
  final audioTakeover = false.obs;

  /// 投屏接管态（DLNA-CAST §6，播放区 UI 分叉用）：true = 本片正投在
  /// 电视上且本地无内核实例（重进同片接管 / 接管态切集换投），播放区
  /// 原位显示「投屏中」占位而非空态转圈；断投后随 CastService.active
  /// 变 false 自动回落
  final castTakeover = false.obs;

  /// 音乐接管态选集联动（todo8#2）：挂件/播放页/通知栏切歌时
  /// MusicController.index 变化 → 同步选集选中态（episodeIndex），否则
  /// 选集板高亮停在接管时的那一集。接管发生时注册（页面销毁随 worker
  /// 释放），仅同部影片（vodKey 匹配）回写，跨详情页的队列不联动
  Worker? _musicIndexWorker;

  void _ensureMusicIndexWorker() {
    if (_musicIndexWorker != null) return;
    if (!Get.isRegistered<MusicController>()) return;
    _musicIndexWorker = ever<int>(MusicController.to.index, (_) {
      if (!audioTakeover.value) return;
      final t = MusicController.to.current;
      final epIdx = t?.episodeIndex;
      if (t == null || epIdx == null) return;
      if (t.vodKey != '${site.key}:${vod.vodId}') return;
      final line = lines[lineIndex.value.clamp(0, lines.length - 1)];
      if (epIdx < line.episodes.length) {
        episodeIndex.value = epIdx;
      }
    });
  }

  /// 音乐源判定（drpyS `类型` 字段 + 源名 [听] 标签，DS音乐[听] 实锤）：
  /// 音乐源的 direct 产物语义上就是音频——php 中转/无后缀直链常态存在
  /// （kg.php?type=mp3 302→mp3），后缀白名单会整类漏掉，故音乐源免后缀
  /// 门禁直接接管（非音乐源仍严格走白名单，防普通影视误分流）
  bool _isMusicSite() =>
      const ['音乐', '听', '听书'].contains(site.category) ||
      site.name.contains('[听]');

  /// 音乐分流判定 + 接管（docs/music/MUSIC-PLAYER-DESIGN.md §四，单点收口）：
  /// 开关关 / 产物非音频直链返回 false（照旧视频）。判定链 §六：
  /// type=direct（到达此分支已是）+ 后缀白名单（主 url，其次画质列表）；
  /// 音乐源产物免后缀门禁（见 _isMusicSite）；`music://` 前缀剥离产物
  /// （musicHint）为源显式音频声明，同样免门禁。命中即把整季选集交
  /// MusicController 懒解析入队并起播本集。
  Future<bool> _tryMusicTakeover(T4PlayResult result) async {
    if (!Pref.musicPlayerEnabled || _musicTakeoverDone) return false;
    var url = result.url;
    var ext = musicAudioExtOf(url);
    if (ext == null && result.qualities.isNotEmpty) {
      // 多画质：逐个找首个音频后缀命中项
      for (final q in result.qualities) {
        final e = musicAudioExtOf(q.url);
        if (e != null) {
          url = q.url;
          ext = e;
          break;
        }
      }
    }
    final isMusicSite = _isMusicSite();
    if (ext == null && !isMusicSite && !result.musicHint) return false;
    _musicTakeoverDone = true;
    audioTakeover.value = true;
    _ensureMusicIndexWorker();
    resolving.value = false;
    playing.value = false;
    Audit.log('play.start',
        target: '${site.name}·${vod.vodName} ${lines[lineIndex.value].episodes[episodeIndex.value].name}',
        after: {
          'via': 'music',
          'ext': ext ?? (result.musicHint ? 'music://' : 'site'),
        });
    await MusicController.to.openFromDetail(
      site: site,
      vod: vod,
      episodes: lines[lineIndex.value].episodes,
      startIndex: episodeIndex.value,
      lineName: lines[lineIndex.value].name,
      // 产物原样透传：音乐源 lazy 附带的 lrc/pic 随直链入轨（歌词/单曲封面）
      resolvedStart: result,
      mergeMode: _mergeMode,
    );
    return true;
  }

  /// 产物 URL 尾部带明确视频容器后缀（含 `#.mp4` fragment 形态）→ 视频意图
  /// 明确，P1 兜底不接管。MPV 对代理流常先起 rawaudio demux（音频轨先就绪、
  /// 视频轨迟到），isAudioTrack 的 2s 窗口在此误判——红果果短剧实锤（视频
  /// 起播变音乐，2026-09-22）。只豁免确定性视频容器；ts/m3u8/mpd 等流形态
  /// 不豁免（纯音频 HLS 场景仍靠接管）
  static bool _videoExtHintOf(String url) {
    return RegExp(
      r'\.(mp4|mkv|avi|mov|webm|flv)([?#].*)?$',
      caseSensitive: false,
    ).hasMatch(url.trim());
  }

  /// P1 兜底接管（设计 §四分流判定 2）：产物为嗅探/HLS/无后缀类（未命中
  /// 后缀白名单），内核起播 2s 后 `isAudioTrack` 判真（纯音频流）→ 交
  /// MusicController 接管（可播但非直链不可收藏，audioExt='' 置灰）。
  /// 视频暂停让渡，音乐页路由由接管方打开。
  Future<void> _audioFallbackCheck() async {
    if (!Pref.musicPlayerEnabled || _musicTakeoverDone) return;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (_musicTakeoverDone) return;
    final p = player;
    final result = currentPlayResult.value;
    if (p == null ||
        result == null ||
        result.type != PlayType.direct ||
        result.url.isEmpty ||
        _videoExtHintOf(result.url) ||
        !p.isAudioTrack.value) {
      return;
    }
    // 页面已退出：起播后 2s 的迟到检查不得再触发音乐接管
    if (_closed) return;
    _musicTakeoverDone = true;
    // 视频先让渡（abts 实锤 2026-09-22）：接管方起播/解析可能耗时甚至
    // 跳歌链长跑，pause/封面态切换若排在 await 之后，跳歌期间视频音乐
    // 并存播放。先停视频、切封面态、清弹幕，再交音乐核心起播
    await p.pause(); // 让渡音频焦点
    audioTakeover.value = true;
    // 音频流不留弹幕（2026-09-22）：直链装载的弹幕（含自动匹配）可能已
    // 在 2s 窗口内注入，接管即弃——播放区已换封面态，弹幕无意义
    danmaku.clear();
    danmakuHasItems.value = false;
    _ensureMusicIndexWorker();
    await MusicController.to.takeoverFromVideo(
      site: site,
      vod: vod,
      episodes: lines[lineIndex.value].episodes,
      startIndex: episodeIndex.value,
      lineName: lines[lineIndex.value].name,
      url: result.url,
      headers: result.headers,
    );
    resolving.value = false;
    playing.value = false;
  }

  Future<void> _startPlay(
    String url,
    Map<String, String> headers, {
    int seekSeconds = 0,
    double? speed,
    bool autoplay = true,
    bool silent = false,
    String? seamlessKey,
  }) async {
    // 页面已退出：direct/jx/降级 rebuild/switchQuality 全部启动汇聚于此，
    // 一处守卫挡住全部「onClose 后迟到起播」的幽灵播放复活
    if (_closed) return;
    // 投屏会话联动（DLNA-CAST §6，启动汇聚点一处收口全链）：
    // - 会话属本页（owner==this）：切集/换线路/换源/换画质 = 换投，本地
    //   不起播（设备从头播，进度清零）；换投失败=设备已死，断投降级本地
    // - 会话属其它页（新片起播）：自动断投防双播分裂，本地正常起播
    if (CastService.to.active) {
      if (identical(CastService.to.owner, this)) {
        resolving.value = false;
        final switched = await CastService.to.switchTo(
          url: url,
          headers: headers,
          displayTitle: castDisplayTitle,
        );
        if (switched) {
          // 本地无内核（投屏接管态进入）→ 播放区显示投屏占位而非空态
          if (player == null) castTakeover.value = true;
          return;
        }
      }
      await CastService.to.disconnect();
    }
    // 降级记忆命中则先换内核再起播（§5.2-2，无记忆零开销）
    await _applyDegradeMemo(url);
    // 极速播放（2026-10-17 用户需求）：投屏分支之后收口——投屏/换投投给
    // 设备的是直连原址（电视够不到本机回环代理）；health 探活通过才包，
    // 失败静默直连。url 变量保持原址：_lastPlayUrl/记录/rawUrl 存档全不受
    // 影响（error 自愈用直连复现）。
    // upstream 传代理改写前的原始直链：m3u8/HLS 豁免靠它补判（自定义代理
    // 模板没带 {type} 时改写后地址已看不出清单形态）
    final fastPlayUrl = await FastPlayService.wrapIfNeeded(
      url,
      headers,
      upstream: currentPlayResult.value?.rawUrl,
    );
    final plPlayer = player!;
    // 当前集是否命中短剧预载缓存：命中则走本机回环代理（/vp/ 路径），
    // 进度条据此把整条标绿（用户口径「已缓存就整条绿」）。每次起播重算。
    plPlayer.isFullyCached.value =
        url.startsWith('http://127.0.0.1:') && url.contains('/vp/');
    // 切集重置：旧集「缓存到哪」的秒数不能残留到新集；新集进度由 ticker 重算。
    plPlayer.cachedUntil.value = 0;
    // 视频互斥（docs/music/MUSIC-PLAYER-DESIGN.md §三）：视频起播让渡音频焦点，
    // 返回不自动恢复
    if (Get.isRegistered<MusicController>()) {
      unawaited(MusicController.to.pauseForVideo());
    }
    // ignore: cascade_invocations
    plPlayer
      ..removeStatusLister(_onStatusChanged)
      ..removePositionListener(_onPositionChanged)
      ..addStatusLister(_onStatusChanged)
      ..addPositionListener(_onPositionChanged)
      // D5 内嵌字幕 cue 直通（Exo 通道 → live cue 模式；非 Exo 内核无 sink
      // 恒 null 零开销；幂等重绑随内核实例换绑）
      ..embeddedCueSink = subtitle.pushEmbeddedCue;
    // dataStatus 错误监听随内核实例换绑（切内核后旧实例 worker 失效）
    _dsWorker?.dispose();
    _dsWorker = ever(plPlayer.dataStatus, _onDataStatusChanged);

    PlayerKernel.setPlayCallBack(plPlayer.play);

    // ===== 双实例无缝换集（对照 ds_player 1.3.4）=====
    // 若第二播放器已预置好这一集（key 精确匹配、首帧已就绪），直接原子
    // 交接——省掉 open + 首帧等待，切集全程无黑屏。seek/续播/换画质等
    // 场景不传 seamlessKey（或不命中），原样走 setDataSource。
    final effectiveSpeed = speed ?? plPlayer.basePlaybackSpeed;
    void onReady() {
      resolving.value = false;
      if (!silent && seekSeconds > 5) {
        SmartDialog.showToast(
          '已恢复到上次进度 ${Duration(seconds: seekSeconds).inMinutes}分${seekSeconds % 60}秒',
        );
      }
      // 源侧协议字幕自动挂载（SUBTITLE-DESIGN.md §八 P2，开关默认开）
      unawaited(autoLoadProtocolSubs());
    }

    final committed = seamlessKey != null &&
            canCommitWithSeek(seekSeconds)
        ? await plPlayer.commitSeamlessNext(
            key: seamlessKey,
            autoplay: autoplay,
            speed: effectiveSpeed,
            seekSeconds: seekSeconds > 0 ? seekSeconds : 0,
          )
        : false;

    if (!committed) {
      // ignore: cascade_invocations
      await plPlayer.setDataSource(
        NetworkSource(videoSource: fastPlayUrl),
        autoplay: autoplay,
        // 带上当前倍速：换集重建 controller 后不回落 1x（UI 显示与实际一致）；
        // 内核切换传快照倍速（speed 参数）。**取 basePlaybackSpeed**：长按
        // 临时加压中切内核/换集时，临时的 3x 不能当成用户设置带进新会话
        //（否则新会话永久 3x，且手势事件已断无人复位——实测通道）
        speed: effectiveSpeed,
        seekTo: seekSeconds > 0 ? Duration(seconds: seekSeconds) : null,
        // isVertical 不传：内核按实际分辨率自动判定（短剧竖屏全屏适配）
        onInit: onReady,
        httpHeaders: resolvePlayHeaders(headers, url: url),
      );
    } else {
      // commit 已把内核状态切到新集（loaded/首帧），执行等价的宿主副作用
      onReady();
    }
    // 切集即落库：5 秒位置节流的 _lastRecordPos 跨集残留旧值（上一集播到
    // 25s 则新集要到 30s 才 record），短视频/儿歌类整集播完都不触发，
    // 杀进程后历史回退上一集——mergeList 合并儿歌源真机实锤
    _lastRecordPos = 0;
    _record(seekSeconds);
    // P1 兜底：非音频直链产物（HLS/无后缀）起播 2s 后按 isAudioTrack 判定
    // 是否纯音频 → 音乐接管（判定内部自检开关，视频流无感知）
    unawaited(_audioFallbackCheck());
    // 首帧 watchdog（§5.1）：捕获当轮代际，12s 无首帧触发降级状态机
    _lastPlayUrl = url;
    _lastPlayHeaders = headers;
    _armFirstFrameWatch();
  }

  /// 多画质切换：换 URL 重播并保持进度
  Future<void> switchQuality(int index) async {
    final result = currentPlayResult.value;
    if (result == null || index >= result.qualities.length) return;
    qualityIndex.value = index;
    final plPlayer = player;
    if (plPlayer == null) return;
    await _startPlay(
      result.qualities[index].url,
      result.headers,
      seekSeconds: plPlayer.position.value,
    );
  }

  /// 智能去广告开关切换（FIXAD-M3U8-DESIGN）：写全局 Pref；当前正在播
  /// m3u8 时保进度重载（重走 playEpisode 收口，按新开关值改写 URL），
  /// 否则仅写状态，下次起播生效
  Future<void> setM3u8FixAd(bool on) async {
    GStorage.setting.put(SettingBoxKey.m3u8FixAd, on);
    final result = currentPlayResult.value;
    if (player == null || result == null) return;
    // 是否 m3u8 在播：优先按改写前原始直链判定（口径单点在 FixAdService.isM3u8Url）
    if (!FixAdService.isM3u8Url(result.rawUrl ?? result.url)) return;
    SmartDialog.showToast(on ? '智能去广告已开启，正在重载' : '智能去广告已关闭，正在重载');
    await playEpisode(
      lineIndex.value,
      episodeIndex.value,
      keepPosition: true,
    );
  }

  /// 极速播放开关切换（2026-10-17）：写全局 Pref；正在播 http 直链时保
  /// 进度重载（重走 playEpisode 收口按新开关值包装代理地址），否则仅写
  /// 状态、下次起播生效。开关打开时顺手预热 mediaProxy 探活
  Future<void> setFastPlay(bool on) async {
    GStorage.setting.put(SettingBoxKey.fastPlay, on);
    if (on) unawaited(FastPlayService.refresh());
    final result = currentPlayResult.value;
    if (player == null || result == null) return;
    if (!(result.rawUrl ?? result.url).startsWith('http')) return;
    SmartDialog.showToast(on ? '极速播放已开启，正在重载' : '极速播放已关闭，正在重载');
    await playEpisode(
      lineIndex.value,
      episodeIndex.value,
      keepPosition: true,
    );
  }

  void _onStatusChanged(PlayerStatus status) {
    // 投屏防双播（DLNA-CAST §6）：会话属本页时本地内核被手动恢复播放
    // 立即压回暂停——「回本地看」走面板断开（P1 断开回迁续播），不允许
    // 双端同播分裂
    if (status == PlayerStatus.playing &&
        CastService.to.active &&
        identical(CastService.to.owner, this)) {
      unawaited(player?.pause());
      SmartDialog.showToast('正在投屏中，已停止本地播放');
      return;
    }
    // 弹幕暂停冻结/恢复
    if (status == PlayerStatus.playing) {
      danmaku.resume();
    } else {
      danmaku.pause();
    }
    // 连播断链诊断留痕（2026-09-23）：completed 到达时两道闸门的状态——
    // 有这行没 episodeEnd = completed 被本函数丢弃；没这行 = 内核没发
    if (status == PlayerStatus.completed) {
      debugPrint('[DSDEBUG] host completed: switching=$_switching '
          'autoNext=$_autoNextCounting');
    }
    // 切集编排中：旧内核迟到的 completed 不驱动连播状态机（隔集跳过根因，
    // 详见 _switching 注释）。典型重入路径：跳片尾已触发 playEpisode(下一集)
    // 并重置 _autoNextCounting，旧视频解析窗口内播完 → completed 再触发一次
    if (_switching) return;
    // 单集播完：按循环模式决定后续（停止/连播/回环/重播）
    if (status == PlayerStatus.completed && !_autoNextCounting) {
      _autoNextCounting = true;
      _record();
      _onEpisodeEnd();
    }
  }

  /// 代理播放防污染自愈（2026-09-12）：内核报 dataStatus=error 且本集
  /// 携带改写前的原始直链时，直连重试一次——代理端点失效不再扩散
  /// 成「全部视频无法播」。resolving=true 说明是新一轮编排，忽略旧错误。
  /// rawUrl 由 applyProxy/applyFixAd 改写时携带（非改写结果恒 null），
  /// raw 非空即自愈——不再依赖单一开关判定（fixad 与代理模板独立开关）
  void _onDataStatusChanged(DataStatus ds) {
    if (ds != DataStatus.error || resolving.value) {
      return;
    }
    if (!_proxyFallbackDone) {
      final result = currentPlayResult.value;
      final raw = result?.rawUrl;
      if (raw != null && raw.isNotEmpty) {
        _proxyFallbackDone = true;
        SmartDialog.showToast('代理播放失败，已回退直连重试');
        unawaited(_startPlay(raw, result?.rawHeaders ?? const {}));
        return;
      }
    }
    // 显式 init.error 也走降级状态机（§5.1 watchdog「或 init.error」分支；
    // 代际校验在 _handlePlayStall 内置，已耗尽态幂等短路）
    unawaited(_handlePlayStall(_playSeq, 'init.error'));
  }

  /// 当前线路「播放序列」：恒为原始索引 0..n-1（集号由小到大）。
  /// 选集面板的正/倒序只翻显示，不翻播放方向——否则倒序下「下一集」与
  /// 自动连播都会倒着走（播完第 9 集接着播第 8 集）。
  /// 自动连播、下一集/上一集按钮、列表循环、预取下一集、上下滑切集
  /// 全部经由本方法与 _seqNeighbor，改这里即全链路生效。
  List<int> playSequence() {
    if (lines.isEmpty) return const [];
    return List<int>.generate(
        lines[lineIndex.value].episodes.length, (i) => i);
  }

  /// 播放序列中当前集的相邻集；越界返回 null
  int? _seqNeighbor(int delta) {
    final seq = playSequence();
    if (seq.isEmpty) return null;
    final pos = seq.indexOf(episodeIndex.value);
    if (pos < 0) return null;
    final next = pos + delta;
    return (next >= 0 && next < seq.length) ? seq[next] : null;
  }

  /// 单集播完/跳片尾到点：循环模式状态机
  void _onEpisodeEnd() {
    // 定时关闭「等待播完」拦截（§4.1）：到点时正在播，播完事件先走定时
    // 服务（暂停/退出APP），不进循环状态机
    if (sleepTimerService.isWaiting) {
      _autoNextCounting = false;
      sleepTimerService.handleWaiting();
      return;
    }
    debugPrint('[DSDEBUG] episodeEnd mode=${repeatMode.value} '
        'line=${lineIndex.value} ep=${episodeIndex.value}');
    switch (repeatMode.value) {
      case PlayRepeatMode.stop:
        _autoNextCounting = false; // 播完停止
        _musicVideoStopped();
        // 播完即清：连当集缓存一起删，锁住预载队列防止回补
        _clearFinishedEpisodeCache();
        _maybeAutoNextVod();
      case PlayRepeatMode.oneLoop:
        SmartDialog.showToast('单集循环');
        playEpisode(lineIndex.value, episodeIndex.value); // 重播当前集
      case PlayRepeatMode.sequence || PlayRepeatMode.listLoop:
        final next = _seqNeighbor(1);
        if (next != null) {
          // 自动连播不再弹提示：切集画面本身即是反馈，toast 反而打断沉浸
          // 切集时 playEpisode 会清掉「< 下一集」的缓存，末集自然包含在内
          playEpisode(lineIndex.value, next);
        } else if (repeatMode.value == PlayRepeatMode.listLoop &&
            playSequence().isNotEmpty) {
          SmartDialog.showToast('列表循环，从头播放');
          // 末集回卷到第一集：playEpisode(0) 删不到任何「< 0」的集，
          // 先按终局清掉刚播完的当集，再从头起播。
          _clearFinishedEpisodeCache();
          playEpisode(lineIndex.value, playSequence().first);
        } else {
          _autoNextCounting = false;
          SmartDialog.showToast('播放完毕');
          _musicVideoStopped();
          _clearFinishedEpisodeCache();
          _maybeAutoNextVod();
        }
    }
  }

  /// 整部播完结点（todo9#3，2026-09-22）：续播开关开 → 原地换片为来源
  /// 列表的下一部。入参兜底：开关关/无快照/入口不经注册列表静默，已到
  /// 列表尾提示后停住。
  /// 曾加「60s 连跳熔断」防无限跳，2026-09-23 用户拍板删除：无限跳根因
  /// （freshStart 重置顺序回归）已根修，熔断窗口与用户快进验证节奏（每部
  /// 5-10 秒拉最后一集）无法区分，纯误伤。循环若再现靠诊断日志定位
  void _maybeAutoNextVod() {
    if (!Pref.autoPlayNextVod || _sourceQueue.isEmpty) return;
    // 入口 id 优先查表：detail 响应可能把 vod.vodId 覆盖成源侧另一形态，
    // 注册列表存的是入口卡片 id（红果果查不到实锤 2026-09-22）
    final lookupId = _entryVodId ?? vod.vodId;
    var idx = DetailSourceQueue.indexOf(_sourceQueue, lookupId);
    if (idx < 0 && lookupId != vod.vodId) {
      idx = DetailSourceQueue.indexOf(_sourceQueue, vod.vodId);
    }
    if (idx < 0) return;
    final next = DetailSourceQueue.itemAt(_sourceQueue, idx + 1);
    if (next == null) {
      SmartDialog.showToast('已是来源列表最后一部');
      return;
    }
    _playNextVod(next);
  }

  /// 续播原地换片（对齐 _applySwitchedSite 重置口径）。**不走路由替换**：
  /// 同名路由 pushReplacement 在 GetX 下 binding 与旧路由销毁存在竞态
  /// （Get.put 覆盖旧实例不 onClose、旧 route dispose 又会 delete 新实例，
  /// 实锤返回卡顿与显示旧详情，2026-09-22）——详情页常驻单例换数据，
  /// 内核单例 setDataSource 换流，无路由/内核重建开销
  void _playNextVod(T4Vod next) {
    // 全新开始：无视下一部的历史集数/进度，恒第 1 集 0 秒（用户拍板）
    _freshStart = true;
    debugPrint('[DSDEBUG] vod-hop: freshStart=true next=${next.vodId} '
        'name=${next.vodName}');
    _entryVodId = next.vodId; // 入口 id 随片更新（下一跳查表用）
    // 清弹幕状态：防旧片残留渲染
    _danmakuPicked = null;
    danmaku.clear();
    danmakuHasItems.value = false;
    danmakuCandidates.clear();
    HistoryService.to.revive(site.key, next.vodId);
    _resetForReloading(next);
  }

  /// 续播开关（海报下按钮行，todo9#3）：翻转并持久化。来源列表快照为空
  /// （不经注册列表的入口）时开启无意义，提示不开
  void toggleAutoPlayNextVod() {
    final next = !Pref.autoPlayNextVod;
    if (next && _sourceQueue.isEmpty) {
      SmartDialog.showToast('当前入口无来源列表，续播不可用');
      return;
    }
    Pref.autoPlayNextVod = next;
    SmartDialog.showToast(
        next ? '已开启续播：播完自动播放来源列表下一部' : '已关闭续播');
  }

  /// 视频播放终止（播完停止/整列表播完）：音乐挂件回前台（融合篇 §三）
  void _musicVideoStopped() {
    if (Get.isRegistered<MusicController>()) MusicController.to.videoStopped();
  }

  /// 控制栏循环按钮：循环切换模式并持久化（显式选择后不再由旧开关推导）
  void cycleRepeatMode() {
    repeatMode.value = repeatMode.value.next;
    Pref.setPlayRepeatMode(repeatMode.value.index);
    SmartDialog.showToast('播放模式：${repeatMode.value.title}');
  }

  /// 面板选播放顺序（§7.1）：设值 + 持久化 + toast（与 cycleRepeatMode 同收口）
  void selectRepeatMode(PlayRepeatMode mode) {
    repeatMode.value = mode;
    Pref.setPlayRepeatMode(mode.index);
    SmartDialog.showToast('播放模式：${mode.title}');
  }

  /// 选集面板正/倒序切换（仅翻显示；播放方向恒按集号由小到大）
  void toggleOrder() {
    orderReversed.value = !orderReversed.value;
    SmartDialog.showToast(
        orderReversed.value ? '已切为倒序显示（播放仍按正序）' : '已切为正序显示');
  }

  /// 抖音式上下滑切集（竖屏全屏手势，规则按模式分派）：
  /// 单集循环 → 上下滑都重播当前集（重走解析/嗅探链路）；
  /// 其余模式 → 上滑=下一集、下滑=上一集（恒按集号由小到大）
  void swipeSwitchEpisode({required bool up}) {
    if (repeatMode.value == PlayRepeatMode.oneLoop) {
      SmartDialog.showToast('单集循环，重新播放本集');
      playEpisode(lineIndex.value, episodeIndex.value);
    } else {
      up ? playNext() : playPrev();
    }
  }

  /// 跳过片尾/播完是否自动续播（stop 模式一律不自动动）
  bool get _shouldAutoNext => repeatMode.value != PlayRepeatMode.stop;

  void _onPositionChanged(Duration position) {
    // 切集编排中：旧内核迟到 position 一律丢弃——5s 进度节流会把旧集画面
    // 进度写进新集历史（串集污染），跳片尾条件也会对旧集重入（同
    // _onStatusChanged 的隔集跳过根因）
    if (_switching) return;
    // 降级后真实出画（position 在走）：恢复连续降级预算（§5.2-1 连续语义）
    if (_degradeCount > 0 && (player?.firstFrameAt != null)) {
      _degradeCount = 0;
    }
    // 每 5 秒记录一次进度
    final seconds = position.inSeconds;
    danmaku.onPosition(seconds);
    // 外挂字幕 cue 驱动（自绘管线；弹幕同款广播链）
    subtitle.onPosition(position);
    if (seconds - _lastRecordPos >= 5) {
      _lastRecordPos = seconds;
      _record(seconds);
    }
    // 跳过片尾：到达 duration - tailSkip 自动续播（防重入同款标志）
    if (_tailSkip > 0 && !_autoNextCounting && _shouldAutoNext) {
      final duration = player?.duration.value ?? 0;
      if (duration > 60 && seconds >= duration - _tailSkip) {
        _autoNextCounting = true;
        _record();
        _onEpisodeEnd();
      }
    }
  }

  /// merge 模式下当前播放条目的 vodId（历史恢复稳定锚点，docs/t4/MERGE-LIST-DESIGN.md）；
  /// 非 merge / 越界返回 null
  String? get _currentMergeVodId {
    if (!_mergeMode) return null;
    final eps = lines[lineIndex.value].episodes;
    if (episodeIndex.value < 0 || episodeIndex.value >= eps.length) return null;
    return eps[episodeIndex.value].url;
  }

  void _record([int? seconds]) {
    final plPlayer = player;
    HistoryService.to.record(
      tuple: SiteTuple(key: site.key, api: site.api, ext: site.ext, sourceType: site.sourceType),
      vod: vod,
      lineIndex: lineIndex.value,
      episodeIndex: episodeIndex.value,
      positionSeconds: seconds ?? plPlayer?.position.value ?? 0,
      durationSeconds: plPlayer?.duration.value,
      headSkip: _headSkip,
      headSkipAt: _headSkipAt,
      tailSkip: _tailSkip,
      tailSkipAt: _tailSkipAt,
      mergeVodId: _currentMergeVodId,
      mergeTid: _mergeMode ? _mergeTid : null,
      mergeCategoryName: _mergeMode ? _mergeCategoryName : null,
      // merge 历史 key 用入口条目 id：部分源 detail 回显的 vod_id 与列表
      // 不一致（贝乐虎尾缀 f_png 差异实锤），回显 id 做 key 会导致恢复查
      // 不到历史；入口 id 恢复时天然在手
      historyKey: _mergeMode ? _entryVodId : null,
    );
  }

  // ===== 外挂字幕（docs/player/SUBTITLE-DESIGN.md §四）=====

  /// 轨道面板统一入口：内嵌轨/外挂轨/关闭三分支，互斥语义在此收口——
  /// 选外挂 → 内核挂载（mpv sid 切到外挂轨；Exo 顺发 select(-1) 回禁选态）；
  /// 选内嵌 → 先清外挂状态再切内核轨（Exo 内嵌 cue 走 live 模式直写
  /// currentCue，activate 后 Overlay 渲染条件成立）；关闭 → mpv 内嵌轨回
  /// auto / Exo 禁选
  Future<void> selectSubtitle(SubEntry? entry) async {
    final kernel = player;
    if (entry == null) {
      subtitle.activate(null);
      await kernel?.loadExternalSubtitle(null);
      return;
    }
    if (entry.origin == SubOrigin.embedded) {
      // activate(embedded 条目) = live cue 模式：_cues 空表使 onPosition
      // 短路，currentCue 只由内核 cue 直写；Overlay 的 hasActiveSub 随之成立
      subtitle.activate(entry);
      await kernel?.loadExternalSubtitle(null);
      await kernel?.selectEmbeddedSubtitle(entry);
      return;
    }
    subtitle.activate(entry);
    await kernel?.loadExternalSubtitle(entry);
  }

  /// 加载本地字幕（轨道面板入口）：PathPicker（SAF）选 srt/ass/vtt →
  /// Loader 装载归一 → 激活
  Future<void> loadLocalSubtitle() async {
    final path = await PathPicker.pickFile();
    if (path == null || path.isEmpty) return;
    await loadSubtitleFromPath(path);
  }

  /// 按已知路径装载并激活字幕（[loadLocalSubtitle] 的路径直通版）：
  /// TV 盒子无 DocumentsUI（当贝实锤「没有应用可执行此操作」），SAF
  /// 通道不可达，自动化/文件管理器外部分享走此入口
  Future<void> loadSubtitleFromPath(String path) async {
    final name = path.split(RegExp(r'[\\/]')).last;
    try {
      final entry = await subtitle.addExternal(SubEntry(
        id: 'ext${subtitle.entries.length}',
        name: name,
        origin: SubOrigin.external,
        source: path,
        isLocal: true,
      ));
      await selectSubtitle(entry);
      SmartDialog.showToast('已挂载字幕：$name');
    } catch (e) {
      SmartDialog.showToast('字幕加载失败：$e');
    }
  }

  /// 轨道面板打开时刷新内嵌轨列表：mpv 轨道列表 loaded 时机不定（open 后
  /// 异步加载），开面板实时拉取最准，不做定时回填
  void refreshEmbeddedSubs() {
    subtitle.setEmbedded(player?.embeddedSubtitles ?? const []);
  }

  /// 换集/换源/换线路统一清理（§4.5）：外挂表/激活态/cue 全清 + 内核
  /// loadExternalSubtitle(null)（mpv 内嵌轨回 auto；Exo 回禁选态）
  void _clearSubtitleForNewEpisode() {
    subtitle.resetForNewEpisode();
    player?.loadExternalSubtitle(null);
  }

  /// 源侧 subs 协议字幕自动挂载（SUBTITLE-DESIGN.md §八 P2）：起播成功后
  /// 挂第一条（Pref.subtitleAutoLoadProtocol 可关）。装载失败静默——协议
  /// 字幕是增强特性，不干扰起播主链；换集清理代际（resetForNewEpisode）
  /// 已把过期装载作废
  Future<void> autoLoadProtocolSubs() async {
    if (!Pref.subtitleAutoLoadProtocol) return;
    final result = currentPlayResult.value;
    final subs = result?.subs ?? const [];
    if (subs.isEmpty) return;
    try {
      final first = subs.first;
      final loaded = await subtitle.addExternal(
        SubEntry(
          id: 'proto0',
          name: first.name.isEmpty ? '协议字幕' : first.name,
          origin: SubOrigin.external,
          lang: first.lang.isEmpty ? null : first.lang,
          source: first.url,
        ),
        // 字幕与视频同域防防盗链：代理开时用原始头（rawHeaders），否则产物头
        headers: (result?.rawHeaders?.isNotEmpty == true)
            ? result!.rawHeaders!
            : (result?.headers ?? const {}),
      );
      debugPrint('[DSDEBUG] autoLoadProtocolSubs: id=${loaded.id} '
          'cues=${loaded.cueCount} entries=${subtitle.entries.length}');
      await selectSubtitle(loaded);
    } catch (_) {
      // 静默：协议字幕缺失/下载失败不影响播放
    }
  }

  /// 「更多」菜单：跳过片头/片尾设置（滑条 UI 在 widgets/detail_dialogs.dart）。
  /// 写当前片记忆并立即生效（片头即时 seek，片尾等下次到点）。
  Future<void> editSkipPrompt() async {
    final (head, tail) = await showSkipPromptDialog(_headSkip, _tailSkip);
    if (head == null || tail == null) return;
    final oldTail = _tailSkip;
    _headSkip = head;
    _tailSkip = tail;
    final markAt = DateTime.now().millisecondsSinceEpoch;
    _headSkipAt = markAt;
    _tailSkipAt = markAt;
    _record(); // 立即写回历史记录（含 headSkip/tailSkip 字段）
    SmartDialog.showToast('已保存本片跳过设置');
    // 片头立即生效：当前仍在片头内则 seek 过去
    if (_headSkip > 0 && (player?.position.value ?? 0) < _headSkip + 5) {
      await player?.seekTo(Duration(seconds: _headSkip));
    }
    if (_tailSkip > oldTail) {
      SmartDialog.showToast('片尾将在结束前 $_tailSkip 秒自动跳过');
    }
  }

  /// 控制栏「片头 / 片尾」快捷记忆（2026-12-01 用户需求）：
  /// 点一次按当前播放位置写入本片历史，再点一次按新位置覆盖更新。
  /// 片头传当前秒数，片尾传「总时长 − 当前秒数」（保持既有 tailSkip 语义）。
  Future<void> markSkip(bool head, int seconds) async {
    if (seconds < 0) return;
    if (head) {
      _headSkip = seconds;
      _headSkipAt = DateTime.now().millisecondsSinceEpoch;
      _record();
      SmartDialog.showToast(
        seconds > 0 ? '片头已记为 ${seconds}s，再点可更新' : '片头标记已清除',
      );
      // 仍在片头区间内立即跳到新记位点
      if ((player?.position.value ?? 0) < _headSkip + 5) {
        await player?.seekTo(Duration(seconds: _headSkip));
      }
    } else {
      _tailSkip = seconds;
      _tailSkipAt = DateTime.now().millisecondsSinceEpoch;
      _record();
      SmartDialog.showToast(
        seconds > 0 ? '片尾已记为结束前 ${seconds}s，再点可更新' : '片尾标记已清除',
      );
    }
  }

  /// 倍速记忆收口：菜单变速写回全局默认（长按临时倍速不经过此）。
  void persistSpeed(double v) {
    if (Pref.rememberSpeed) {
      GStorage.video.put(VideoBoxKey.playSpeedDefault, v);
    }
  }

  /// 分享当前集（刷剧 chrome 动作列，docs/ui/BINGE-WATCH-DESIGN.md §4.3）：
  /// 只有拿到 http(s) 直链才拉起系统分享；嗅探/待解析源没有可分享地址，
  /// 明确 toast 而不是分享一段空链接。播放状态机零改动
  Future<void> shareCurrentEpisode() async {
    final result = currentPlayResult.value;
    final url = result == null ? '' : qualityUrlOf(result);
    if (url.isEmpty || !url.startsWith('http')) {
      SmartDialog.showToast('当前集地址不可分享');
      return;
    }
    final line = lines.isEmpty
        ? null
        : lines[lineIndex.value.clamp(0, lines.length - 1)];
    final ep = line == null || line.episodes.isEmpty
        ? null
        : line.episodes[episodeIndex.value.clamp(0, line.episodes.length - 1)];
    final name = stripNameHtml(vod.vodName);
    final text = ep == null ? '$name\n$url' : '$name ${ep.name}\n$url';
    await SharePlus.instance.share(ShareParams(text: text));
  }

  /// 移动端进画中画（顶栏按钮与 autoPiP 统一入口，docs/player/PLAYER-FIX-BATCH4-DESIGN.md
  /// -DESIGN.md §一）：先登记 PiP 小窗视图——纯播放视图 + 切集回调、隐藏
  /// 控制层（不传 sheets/pip/全屏钮，壳子 UI 不进小窗），再触发系统 PiP。
  /// 覆盖路由的推/弹由 PipService 依原生 pipModeChanged 驱动
  Future<void> enterPip() async {
    // 小窗被点叉关闭（PipService 一次性回调）：销毁播放，杜绝后台出声
    PipService.onClosed = _stopForPipClosed;
    final kernel = player;
    if (kernel != null) {
      kernel.showControls.value = false;
      PipService.pipViewBuilder = () => buildKernelView(
            kernel,
            KernelViewConfig(
              title: () => playerDisplayTitleWithTotal,
              coverUrl: vod.vodPic,
              onPrevEpisode: playPrev,
              onNextEpisode: playNext,
              onSwipeEpisode: (up) => swipeSwitchEpisode(up: up),
              // 纯播放视图：不抢占内核的全屏入口注册表（归内嵌实例所有）
              registerEntries: false,
            ),
          );
    }
    final ok = await PipService.enterPip();
    if (ok && kernel != null && kernel.isVertical.value) {
      // 竖屏剧小窗按 9:16（默认 16:9 两条大黑边）
      await PipService.setAspectRatio(9, 16);
    }
    if (!ok && PlatformUtils.isAndroid) {
      SmartDialog.showToast('当前设备不支持画中画');
    }
  }

  /// PiP 小窗被点叉关闭的收尾（系统只退出 PiP 不停播）：销毁播放器实例，
  /// 先停后释放同 onClose 次序；页面本身保留，回 app 停留在详情页
  void _stopForPipClosed() {
    final k = player;
    if (k == null) return;
    player = null; // 先断视图（播放区切回未播态），再销毁实例
    k
      ..pause()
      ..releasePlayCount();
    BackgroundPlay.stop();
    if (Get.isRegistered<MusicController>()) MusicController.to.videoStopped();
  }

  /// 投上即停本地（DLNA-CAST §6，对齐 FongMi onCasted）：pause 本地内核
  /// （不出声不出帧）+ 摘后台播放。**不销毁内核实例**——顶栏投屏钮高亮/
  /// 「会话 active 直达面板」（§4）都依赖内核视图存活，销毁实例会把顶栏
  /// 一起摘掉（真机实锤：投出后再点投屏钮「未找到控件 player.cast」）。
  /// 详情页保留可继续浏览/切集；切集/换线后续走 _startPlay 入口换投分支。
  /// （PiP 小窗无顶栏，UI 路径天然不可达投屏钮；自动化触发时本方法同样
  /// 安全——pause 不依赖窗口形态）
  void stopLocalForCast() {
    final k = player;
    if (k == null) return;
    if (k.isFullScreen.value) {
      // 全屏中投出（自动化路径）：先退全屏，面板入口回内嵌顶栏
      k.triggerFullScreen(status: false);
    }
    k.pause();
    BackgroundPlay.stop();
    if (Get.isRegistered<MusicController>()) MusicController.to.videoStopped();
  }

  void toggleFavorite() {
    FavoriteService.to.toggle(
      SiteTuple(key: site.key, api: site.api, ext: site.ext, sourceType: site.sourceType),
      vod,
    );
    isFavorite.value = FavoriteService.to.isFav(site.key, vod.vodId);
    // 统一书柜联动（docs/reader/BOOKSHELF-DESIGN.md §3.3）：小说/漫画源收藏时
    // 书架同步生成在线条目（「我的收藏」行为不变）；取消收藏同步摘除，
    // 已下载/本地导入的条目仅摘标记保留
    final kind = resolveSourceKind(site);
    if (kind != SourceKind.video && !vod.isAction) {
      final tuple =
          SiteTuple(key: site.key, api: site.api, ext: site.ext, sourceType: site.sourceType);
      if (isFavorite.value) {
        NovelDownloadService.to.addOnlineEntry(
          tuple: tuple,
          vodId: vod.vodId,
          vodName: vod.vodName,
          vodPic: vod.vodPic,
          author: vod.director,
          sourceKind: kind == SourceKind.comic ? 'comic' : 'novel',
        );
      } else {
        NovelDownloadService.to
            .removeOnlineEntry(tuple: tuple, vodId: vod.vodId);
      }
    }
  }

  /// 换源入口：弹出站源选择 → 搜索同名影片切换
  Future<void> switchSitePrompt(BuildContext context) async {
    // 特化 tab 链（docs/ui/CUSTOM-NAV-TAB-DESIGN.md §三）：换源收敛在该
    // tab 过滤域内、applyCurrent:false 不污染全局 current，选中后写 tab
    // 作用域记忆。tab 已删/停用（反查落空）退化全局行为，天然兜底
    final cfg = _scopeConfig;
    if (cfg != null) {
      final picked = await showSitePicker(
        context,
        filter: (s) => matchCustomTab(cfg, s),
        currentSiteKey: site.key,
        applyCurrent: false,
        scopeLabel: cfg.label,
      );
      if (picked == null || picked.key == site.key) return;
      SiteController.to.setScopedSite(cfg.id, picked);
      await switchSite(picked);
      return;
    }
    final picked = await showSitePicker(context);
    if (picked == null || picked.key == site.key) return;
    await switchSite(picked);
  }

  /// args.tabId 反查当前配置（ShellController 持有；壳未注册/查无 = 已删
  /// 或停用 → null 走全局换源）
  CustomTabConfig? get _scopeConfig {
    if (_tabId == null || !Get.isRegistered<ShellController>()) return null;
    return ShellController.to.customTabById(_tabId!);
  }

  /// 换源：在 [newSite] 中搜索同名影片，精确同名优先；
  /// 多个候选时弹列表让用户选择。整体在 controller 内重置，无路由竞态。
  Future<void> switchSite(T4Site newSite) async {
    if (newSite.key == site.key) return;
    // 换源 = 放弃旧源：清 py 引擎繁忙标记（同 VodController._initFromSite，
    // 2026-10-17 用户实锤切源被「引擎繁忙」拦）
    PyPluginManager.clearBusy();
    final oldSite = site;
    // 剧名可能带源插的 <em> 标签，剥掉再当搜索词
    final keyword = stripNameHtml(vod.vodName);
    // 先切换，失败回滚
    site = newSite;
    client = T4Client(newSite);
    resolver = PlayResolver(client);
    SmartDialog.showLoading(msg: '正在 ${newSite.name} 搜索同名影片…');
    List<T4Vod> candidates;
    try {
      // 换源搜索：本地引擎源按档位（新源冷启动可能 45s+，30s 会误杀并
      // 谎报「未找到」直接回滚旧源）；HTTP 源保持 30s
      final page = await LocalSourceLimits.runForSite(
        newSite,
        client.search(keyword, pg: 1),
        'search',
        httpFallback: const Duration(seconds: 30),
      );
      candidates = page.list;
    } catch (e) {
      candidates = [];
    }
    SmartDialog.dismiss(status: SmartStatus.loading);
    if (candidates.isEmpty) {
      // 回滚
      _rollbackSwitch(oldSite);
      SmartDialog.showToast('该源未找到「$keyword」，已保留原源');
      return;
    }
    final exact = candidates.where((e) => e.vodName == keyword).toList();
    if (exact.length == 1 || candidates.length == 1) {
      _applySwitchedSite(exact.isNotEmpty ? exact.first : candidates.first);
      return;
    }
    // 多候选：弹选择列表
    final chosen = await showSwitchCandidateDialog(newSite.name, candidates);
    if (chosen == null) {
      _rollbackSwitch(oldSite);
      return;
    }
    _applySwitchedSite(chosen);
  }

  void _rollbackSwitch(T4Site oldSite) {
    site = oldSite;
    client = T4Client(oldSite);
    resolver = PlayResolver(client);
  }

  void _applySwitchedSite(T4Vod newVod) {
    _resetForReloading(newVod);
    SmartDialog.showToast('已切换到 ${site.name}');
  }

  void playPrev() {
    final prev = _seqNeighbor(-1);
    if (prev != null) {
      playEpisode(lineIndex.value, prev);
      return;
    }
    // 跨线路回退：播放恒按集号由小到大，第 1 集再往前回到上一条线路末集
    if (lineIndex.value > 0) {
      final prevLine = lineIndex.value - 1;
      if (lines[prevLine].episodes.isNotEmpty) {
        playEpisode(prevLine, lines[prevLine].episodes.length - 1);
        return;
      }
    }
    SmartDialog.showToast('已经是第一集了');
  }

  void playNext() {
    final next = _seqNeighbor(1);
    if (next != null) {
      playEpisode(lineIndex.value, next);
      return;
    }
    SmartDialog.showToast('已经是最后一集了');
  }

  @override
  void onClose() {
    debugPrint('[DSDEBUG] detail onClose: player=${player != null} '
        'kernel=${PlayerKernel.currentKernel != null} '
        'pos=${player?.position.value}');
    // 先置退出代际再停播放：防在飞播放链（解析/嗅探/降级 rebuild）迟到
    // 的 _startPlay 复活播放（见 _closed 注释）
    _closed = true;
    _record();
    // 离开播放页立即掐断在飞预载：cancelGeneration 递增使 warm/_saveResponse
    // 的下载循环丢弃半文件、停止拉流（在磁盘的字节保留供下次命中）。
    VideoPreloadService.cancelActive();
    VideoPreloadService.removeCacheListener(_onPreloadCacheChanged);
    _cacheProgressTimer?.cancel();
    _disarmFirstFrameWatch(); // 宿主销毁：在飞 watchdog 一并取消
    _dsWorker?.dispose();
    _musicIndexWorker?.dispose();
    // 字幕会话状态销毁（cue 表释放；position 监听随内核解绑，无独立订阅）
    subtitle.dispose();
    // 阅读进度最后兜底落盘（防抖之外的退出时机，§3.5）
    if (Get.isRegistered<ReaderController>()) {
      Get.find<ReaderController>().recordProgress();
    }
    // 定时关闭回调随页面销毁（服务单例的定时器可跨页存活，回调置空防悬挂）
    sleepTimerService
      ..onPause = null
      ..isPlaying = null
      ..flushProgress = null;
    // 先停播放再释放计数（release 可能销毁内核实例），否则 Exo/MPV 单例
    // 在页面退出后继续后台出声。死实例（切内核 release 窗口内退出页面）
    // 跳过：pause 写已销毁 Rx 抛异常，release 静态计数会误减当前单例
    final exitKernel = player;
    if (exitKernel != null && !exitKernel.isClosed) {
      exitKernel
        ..pause()
        ..removeStatusLister(_onStatusChanged)
        ..removePositionListener(_onPositionChanged)
        ..releasePlayCount();
    }
    if (player?.isFullScreen.value == true) {
      player?.triggerFullScreen(status: false);
    }
    NetSpeedMonitor.stop();
    BackgroundPlay.stop();
    // 页面销毁=视频会话结束：音乐挂件回前台（融合篇 §三）
    if (Get.isRegistered<MusicController>()) MusicController.to.videoStopped();
    super.onClose();
  }
}
