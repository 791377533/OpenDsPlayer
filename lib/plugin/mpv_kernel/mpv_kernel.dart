import 'dart:async' show Completer, StreamSubscription, Timer;
import 'dart:convert' show utf8;
import 'package:path/path.dart' as path;
import 'dart:ui' show Image;

import 'package:ds_player/common/assets.dart' show Assets;
import 'package:ds_player/models/common/super_resolution_type.dart';
import 'package:ds_player/http/browser_ua.dart';
import 'package:ds_player/models/common/audio_normalization.dart'
    show AudioNormalizationMixin;
import 'package:ds_player/models/video/play/url.dart' show Volume;
import 'package:ds_player/plugin/mpv_kernel/mpv_url.dart'
    show appendPathSuffix, splitMediaHeaders;
import 'package:ds_player/plugin/mpv_kernel/utils/mpv_write_guard.dart';
import 'package:ds_player/plugin/player_kernel/media_container.dart'
    show containerExtOf, stripUrlFragment;
import 'package:ds_player/plugin/player_kernel/models/data_source.dart';
import 'package:ds_player/plugin/player_kernel/models/data_status.dart';
import 'package:ds_player/plugin/player_kernel/models/play_status.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/diag/play_diag.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/log/log_settings.dart';
import 'package:ds_player/services/player/player_dispose_guard.dart';
import 'package:ds_player/services/player/seamless_policy.dart';
import 'package:ds_player/services/player/switch_overlay_policy.dart';
import 'package:ds_player/services/subtitle/sub_entry.dart';
import 'package:ds_player/utils/asset_utils.dart' show AssetUtils;
import 'package:ds_player/utils/path_utils.dart'
    show PathUtils, appSupportDirPath;
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, VoidCallback;
import 'package:flutter/painting.dart'
    show Color, EdgeInsets, Paint, PaintingStyle, TextStyle, FontWeight;
import 'package:ds_player/utils/extension/box_ext.dart';
import 'package:material_ui/material_ui.dart' show Colors;
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// 播放器软音量上限（mpv volume-max；放大增益场景）
const double kMpvMaxVolume = 300.0;

/// MPV 内核（De-GPL B3，2026-10-19）：基于 media_kit（MIT）直接实现的
/// 自研控制器（替代早期移植版控制器）——平台层（全屏/手势/
/// 音量亮度/长按加压/双击）全部继承 [PlayerKernel] 基类，本类只承担
/// 播放原语与 media_kit 流→内核状态的映射。
///
/// mpv 兼容性知识（配置/属性集，均来自本仓既有真机实锤，属事实参数）：
/// - fork 的 `Media` 无 httpHeaders——UA/Referer 走 `setMediaHeader` 独立
///   通道，且 open 前用 `setProperty` 复设一次（open 会重建 playlist 存在
///   property 重置窗口；Referer 是全局属性对 DASH/HLS 分片请求生效）；
/// - mpv/ffmpeg 不按 RFC 剥离 URL fragment——`#` 后整串会被发给服务器，
///   容器提示（`#.mpd`）须转成路径后缀（[appendPathSuffix]）；
/// - Android 真机不设 vo（media_kit render 上下文 + gpu-context=android），
///   模拟器例外走 mediacodec_embed 直渲（GL 桥 SIGTRAP 绕行）。
///
/// 引用计数语义（与 KernelFactory/KernelSwitcher 对齐）：getInstance 每次成功
/// 起播 +1，宿主 releasePlayCount 归零即整体销毁；disposeIfAlive 供降级链
/// （rebuildSoftDecode）完整重建。
class MpvKernel extends PlayerKernel with AudioNormalizationMixin {
  MpvKernel._();

  static MpvKernel? _instance;

  /// 活实例（net_speed 网速读数等外部消费；与 Exo/IJK 的 instance 访问面对齐）
  static MpvKernel? get instance => _instance;

  /// 活引用检查（KernelSwitcher 回滚链用）
  static bool get hasInstance => _instance != null;

  /// 完整销毁活实例（D1 软解降级重建等场景：计数直接置 1 走完整销毁分支）
  static void disposeIfAlive() {
    final inst = _instance;
    if (inst == null) return;
    inst
      .._refCount = 1
      ..releasePlayCount();
  }

  /// 取内核单例（计数 +1；isLive 影响缓冲参数集）
  static MpvKernel getInstance({bool isLive = false}) {
    final inst = _instance ??= MpvKernel._();
    PlayerKernel.currentKernel = inst;
    // **不调 kernelCommonInit()**（2026-10-19 真机实锤「全屏切内核先横后竖」）：
    // 它唯一内容是 initOrientationListener（重力姿态监听）。早期移植版显式
    // 注明不注册（见其私有构造注释），Exo/IJK 也从未调用——全屏方向统一由
    // changeOrientation 按视频竖横决定。注册后切内核瞬间监听按设备物理姿态
    // 抢先 landscapeLeftMode() 锁横屏，等 videoParams 到达才按竖屏纠正，
    // 表现为「先横着 → 过一会儿自动变竖」；预览态因 portraitUpMode 恰好与
    // 物理姿态一致而不显形。
    inst
      .._refCount += 1
      ..isLive = isLive;
    return inst;
  }

  // ===== 播放器与视频输出 =====

  Player? _mpv;
  final List<StreamSubscription<Object>> _subs = [];

  /// 播放器实例只读访问（net_speed 网速读数等外部诊断消费）
  Player? get mpvPlayer => _mpv;

  // ===== 双实例无缝换集（2026-12-17，对照 ds_player 1.3.4）=====
  // 预置（standby）播放器：提前 open 下一集并停在首帧，切集时原子交换为
  // 主实例。standby 不接 _wireStreams（事件会污染当前集状态），只在就绪后
  // 由 commit 正式接管；超时/淘汰/退出统一走 _discardStandby 释放。
  Player? _standby;
  VideoController? _standbyController;
  DataSource? _standbyDataSource;
  String? _standbyKey;
  /// 预置实例的实际播放 URL：缓存落地后同一 key 会从网关直链切到 /vp/，
  /// 此时必须丢弃旧实例重新预热，否则交接后播到的是过期源。
  String? _standbySource;
  bool _standbyReady = false;
  Timer? _standbyTtl;
  /// 预载串行锁：宿主补集队列可能连续触发，第二实例同一时刻只保留一个。
  Future<bool>? _primeInFlight;

  @override
  bool get seamlessPrepared => _standbyReady && _standbyKey != null;

  /// media_kit 视频控制器（Rxn：视图/字幕层 Obx 实时读——mount 早于
  /// setDataSource 就绪的场景禁止 initState 拍照，CLAUDE.md 全屏换面实锤）
  final Rxn<VideoController> videoController = Rxn<VideoController>();

  int _refCount = 0;
  bool _hasVideoParams = false;
  bool _pendingAutoFullScreen = false;
  Timer? _autoFsFallbackTimer;

  /// 纯音频判定保护窗：duration 常早于 videoParams 到达，立即置 true 会让
  /// 「下一集起播」闪一下封面占位（封面拉不到就是黑屏 + 破图图标）。
  /// Exo 已有 2s 保护，MPV 同城保护窗 1.2s；videoParams 到达即取消。
  Timer? _audioTrackProbeTimer;
  String? _mpvUa;
  String? _mpvReferer;
  int _videoW = 0;
  int _videoH = 0;

  // ===== 内核状态（宿主消费面） =====

  @override
  final Rx<DataStatus> dataStatus = DataStatus.none.obs;
  @override
  final RxInt position = 0.obs;
  @override
  final RxInt buffered = 0.obs;
  @override
  final RxInt duration = 0.obs;
  @override
  int durationInMilliseconds = 0;
  @override
  final RxBool isBuffering = false.obs;
  @override
  final MpvPlayerStatus playerStatus = PlayerStatus.paused.obs;
  @override
  final RxBool onlyPlayAudio = false.obs;
  @override
  final RxBool isAudioTrack = false.obs;

  /// 播放速率（Rx 驱动）：控制层倍速钮的 Obx 直接读本 getter——
  /// **必须是 Rx**，普通 double 会让 Obx 零依赖 → GetX 抛 improper use
  /// → RenderErrorBox（无界约束下 100000×100000）撑爆控制层（实测根因）
  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;

  @override
  double get playbackSpeed => _playbackSpeed.value;

  @override
  DataSource get dataSource => _dataSource;
  DataSource _dataSource = NetworkSource(videoSource: '');

  // ===== 字幕（mpv sub-text 管线：内嵌轨 + 外挂 sub-add 注入轨统一经
  // media_kit SubtitleView 渲染；样式热更新 = 重写 subtitleConfig） =====

  late int subtitlePaddingH = Pref.subtitlePaddingH;
  late int subtitlePaddingB = Pref.subtitlePaddingB;
  late double subtitleBgOpacity = Pref.subtitleBgOpacity;
  late double subtitleStrokeWidth = Pref.subtitleStrokeWidth;
  late int subtitleFontWeight = Pref.subtitleFontWeight;
  late double subtitleFontScale = Pref.subtitleFontScale;
  late double subtitleFontScaleFS = Pref.subtitleFontScaleFS;

  late final bool enableDragSubtitle = Pref.enableDragSubtitle;

  TextStyle get subTitleStyle => TextStyle(
        height: 1.5,
        fontSize:
            16 * (isFullScreen.value ? subtitleFontScaleFS : subtitleFontScale),
        letterSpacing: 0.1,
        wordSpacing: 0.1,
        color: Color(Pref.subtitleTextColor),
        fontWeight: FontWeight.values[subtitleFontWeight],
        backgroundColor: subtitleBgOpacity == 0
            ? null
            : Colors.black.withValues(alpha: subtitleBgOpacity),
      );

  final Rx<SubtitleViewConfiguration> subtitleConfig =
      const SubtitleViewConfiguration(style: TextStyle()).obs;

  SubtitleViewConfiguration get subtitleConfigOf {
    final style = subTitleStyle;
    return SubtitleViewConfiguration(
      style: style,
      strokeStyle: subtitleBgOpacity == 0
          ? style.copyWith(
              color: null,
              background: null,
              backgroundColor: null,
              foreground: Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = subtitleStrokeWidth,
            )
          : null,
      padding: EdgeInsets.only(
        left: subtitlePaddingH.toDouble(),
        right: subtitlePaddingH.toDouble(),
        bottom: subtitlePaddingB.toDouble(),
      ),
      textScaleFactor: 1,
    );
  }

  @override
  void updateSubtitleStyle() {
    subtitleConfig.value = subtitleConfigOf;
  }

  /// 拖拽字幕落点持久化（SubtitleView 拖字幕回调）
  void onUpdatePadding(EdgeInsets padding) {
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    _persistSubtitleSettings();
  }

  void _persistSubtitleSettings() {
    GStorage.setting.putAllNE({
      SettingBoxKey.subtitleFontScale: subtitleFontScale,
      SettingBoxKey.subtitleFontScaleFS: subtitleFontScaleFS,
      SettingBoxKey.subtitlePaddingH: subtitlePaddingH,
      SettingBoxKey.subtitlePaddingB: subtitlePaddingB,
      SettingBoxKey.subtitleBgOpacity: subtitleBgOpacity,
      SettingBoxKey.subtitleStrokeWidth: subtitleStrokeWidth,
      SettingBoxKey.subtitleFontWeight: subtitleFontWeight,
    });
  }

  /// 像素分辨率（原始档画面比例用；videoParams 实时更新）
  ({int w, int h})? get videoPixelDims =>
      (_videoW > 0 && _videoH > 0) ? (w: _videoW, h: _videoH) : null;

  @override
  KernelCapabilities get capabilities => const KernelCapabilities(
        superResolution: true,
        screenshot: true,
        videoFit: true,
        netSpeed: true,
        flip: true,
        listenVideo: true,
        playerVolume: true,
        seamless: true,
      );

  @override
  double? get videoAspect {
    if (_videoW <= 0 || _videoH <= 0) return null;
    return _videoW / _videoH;
  }

  // ===== 数据源加载 =====

  @override
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    Duration? seekTo,
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    bool? isVertical,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
    Map<String, String> httpHeaders = const {},
  }) async {
    // 新会话不继承长按加压态；播完态重置（守卫链与 Exo 同款教训）
    resetLongPressBoostState();
    playerStatus.value = PlayerStatus.paused;
    // 走到单实例 setDataSource 即表示本次未走无缝交接，任何预置实例已过期
    // （换画质/代理自愈/回落切集），先丢弃释放两路解码。
    _discardStandby();
    this.isLive = isLive;
    _dataSource = dataSource;
    // 与 MPV 内核一致（勿改成「仅显式值才覆盖」）：初值一律 false，方向
    // 完全交由 videoParams 按真实分辨率判定——早期移植版的「全屏切内核一次
    // 到位」正是这条时序（若保留宿主回填的竖屏快照，先收到的中间尺寸
    // 会把屏幕转横、真值到达再转竖，表现为先横后竖的两次翻转）。
    this.isVertical.value = isVertical ?? false;
    dataStatus.value = DataStatus.loading;
    isBuffering.value = true;
    isAudioTrack.value = false;
    _hasVideoParams = false;
    // 外挂字幕注入轨记录随新媒体清空（旧轨不复存在；宿主换集链负责
    // loadExternalSubtitle(null) 与重挂，SUBTITLE-DESIGN §4.5）
    _externalSubTrackIds.clear();
    firstFrameAt = null;
    clearFrozenFrame();
    _audioTrackProbeTimer?.cancel();
    _audioTrackProbeTimer = null;
    danmakuController?.clear();
    PlayDiag.sessionStart(
      dataSource.videoSource,
      kernel: 'mpv',
      isLive: isLive,
      headers: httpHeaders,
    );

    try {
      final player = await _ensurePlayer();

      // URL 形态修正（DASH/无后缀源实锤链）：剥 fragment + 容器提示转后缀
      final rawSrc = dataSource.videoSource;
      final hintExt = containerExtOf(rawSrc);
      var video = stripUrlFragment(rawSrc);
      if (hintExt != null && !video.contains(hintExt)) {
        video = appendPathSuffix(video, hintExt);
      }
      PlayDiag.event('url.into.mpv', 'tail=${_tailOf(video)}');

      // 双流源（视频+独立音频）：mpv EDL 串联（字节长度声明供 demuxer 定界）
      final extras = <String, String>{
        if (dataSource is FileSource)
          'cache': 'no'
        else if (isLive)
          ...Pref.initLiveBuffer()
        else
          ...Pref.initBuffer(speed),
      };
      if (dataSource.audioSource case final rawAudio? when rawAudio.isNotEmpty) {
        final audio = stripUrlFragment(rawAudio);
        final fileSrc = dataSource is FileSource;
        if (onlyPlayAudio.value) {
          video = audio;
        } else {
          video = 'edl://'
              '!no_chapters;'
              '%${fileSrc ? utf8.encode(video).length : video.length}%$video;'
              '!new_stream;!no_chapters;'
              '%${fileSrc ? utf8.encode(audio).length : audio.length}%$audio';
        }
        audioFilterExtras(volume, map: extras);
      }

      // 请求头三通道分离 + open 前属性复设（open 内部重建 playlist 有
      // property 重置窗口——双保险见类注释）
      if (httpHeaders.isNotEmpty) {
        final h = splitMediaHeaders(httpHeaders);
        _mpvUa = h.ua ?? BrowserUa.pc;
        _mpvReferer = h.referer;
        player.setMediaHeader(
          userAgent: _mpvUa,
          referer: _mpvReferer,
          headers: h.rest.isEmpty ? null : h.rest,
        );
      }
      if (_mpvUa != null) {
        player.setProperty('user-agent', _mpvUa!);
      }
      if (_mpvReferer != null) {
        player.setProperty('referrer', _mpvReferer!);
      }

      // 切集过桥帧（2026-12-08 竞态修复）：open() 前抓旧集最后一帧盖住
      // 即将到来的黑 texture。此刻旧帧仍在解码器（open 尚未调用），
      // 且本方法开头的 clearFrozenFrame 已执行完，不会再被清掉。
      // 抓帧失败静默回落原行为；新集 videoParams 到达后 150ms 自动撤帧。
      if (consumeSwitchFrame()) {
        try {
          final bridge = await _mpv?.screenshot();
          if (bridge != null) setFrozenFrame(bridge);
        } catch (_) {
          // 截图失败：无过桥帧，回落原行为（黑底 + 首帧到达后正常显示）
        }
      }

      await player.open(
        Media(video, start: seekTo, extras: extras.isEmpty ? null : extras),
        play: false,
      );
      if (_refCount == 0) {
        // 加载飞行中宿主已退出：不进 loaded/不回调，按失败面收尾
        PlayDiag.event('race.abort', 'open 返回后宿主已销毁(count=0)');
        dataStatus.value = DataStatus.error;
        return;
      }

      updateDuration(duration ?? player.state.duration);
      position.value = buffered.value = seekTo?.inSeconds ?? 0;
      dataStatus.value = DataStatus.loaded;

      if (autoFullScreenFlag && autoEnterFullScreen) {
        // 推迟到首帧分辨率参数到达（videoParams 监听补触发，竖屏源一次进
        // 对方向）；3s 未到按横屏兜底
        _pendingAutoFullScreen = true;
        _autoFsFallbackTimer?.cancel();
        _autoFsFallbackTimer = Timer(const Duration(seconds: 3), () {
          if (_pendingAutoFullScreen) {
            _pendingAutoFullScreen = false;
            triggerFullScreen(status: true);
          }
        });
      }

      // 会话基准倍速（宿主按 basePlaybackSpeed 传值：长按临时 3x 不带入）
      lastPlaybackSpeed = speed;
      _playbackSpeed.value = speed;
      await player.setRate(speed);
      if (autoplay) {
        await play();
      }
      onInit?.call();
    } catch (err, stackTrace) {
      dataStatus.value = DataStatus.error;
      PlayDiag.event('init.error', '$err');
      PlayDiag.sessionEnd('error');
      LogBus.instance.log(LogLevel.error, 'kernel', 'mpv init: $err',
          detail: '$stackTrace');
      if (kDebugMode) debugPrint('[mpv-kernel] setDataSource failed: $err');
    }
  }

  // ===== 播放器创建 =====

  Future<Player> _ensurePlayer() async {
    final existing = _mpv;
    if (existing != null) return existing;

    final pair = await _createPlayerPair();
    _mpv = pair.player;
    videoController.value = pair.controller;
    _wireStreams(pair.player);
    // 画质增强默认开（2026-12-07）：把持久化的超分档位下发到 shader。
    // 此前设置页开关只写 Pref、内核从不读，导致开关是摆设、超分恒 disable；
    // 现在 player 一创建就按偏好重挂 shader（disable 档走 clr 清空，零开销）。
    await setShader(Pref.superResolutionType);
    return pair.player;
  }

  /// 创建一对「播放器 + 视频输出控制器」。主实例与无缝预置实例共用同一套
  /// 参数（vo/hwdec/音量/同步），确保交接前后画质、渲染通道完全一致——
  /// 否则切集瞬间因渲染配置不同会闪一下。
  ///
  /// media_kit 以 `player.handle` 为 key 注册 controller，两个独立 Player
  /// 各自持 controller，互不冲突（NativeVideoController/AndroidVideoController
  /// 的 `_controllers` HashMap 实锤），这是双实例可行的底层前提。
  Future<({Player player, VideoController controller})> _createPlayerPair()
      async {
    final mpvOptions = <String, String>{
      'video-sync': Pref.videoSync,
      if (PlatformUtils.isAndroid) 'ao': Pref.audioOutput,
      // 移动端 mpv 内部音量恒满（实际声量=系统媒体音量）；桌面走软音量
      'volume':
          (PlatformUtils.isMobile ? 100 : volume.value * 100).toString(),
      'volume-max': kMpvMaxVolume.toString(),
      if (Pref.autosync != '0') 'autosync': Pref.autosync,
    };

    final player = await Player.create(
      configuration: PlayerConfiguration(
        logLevel: kDebugMode ? MPVLogLevel.debug : MPVLogLevel.error,
        options: mpvOptions,
      ),
    );

    // 视频输出：真机不设 vo（render 上下文 + android gpu-context）、
    // attachAfter=false；模拟器 GL 桥 SIGTRAP → mediacodec_embed 直渲绕行
    final emulator = PlatformUtils.isEmulator;
    final controller = await VideoController.create(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: emulator ? true : Pref.hwRender,
        androidAttachSurfaceAfterVideoParameters: false,
        vo: emulator ? 'mediacodec_embed' : null,
        hwdec: emulator ? 'mediacodec' : null,
      ),
    );
    // 默认 UA（无源下发时的兜底，与浏览器一致）
    player.setMediaHeader(userAgent: BrowserUa.pc);
    return (player: player, controller: controller);
  }

  // ===== 流 → 内核状态映射 =====

  void _wireStreams(Player player) {
    final s = player.stream;
    _subs.addAll([
      s.playing.listen((playing) {
        WakelockPlus.toggle(enable: playing);
        // 播放已开始但 dataStatus 仍卡 loading（duration 事件迟到）兜底
        if (playing && dataStatus.value == DataStatus.loading) {
          dataStatus.value = DataStatus.loaded;
        }
        playerStatus.value =
            playing ? PlayerStatus.playing : PlayerStatus.paused;
        for (final cb in statusListeners) {
          cb(playerStatus.value);
        }
      }),
      s.completed.listen((completed) {
        if (!completed) return;
        playerStatus.value = PlayerStatus.completed;
        PlayDiag.sessionEnd('ended');
        for (final cb in statusListeners) {
          cb(PlayerStatus.completed);
        }
      }),
      s.videoParams.listen((params) {
        final w = params.w ?? 0;
        final h = params.h ?? 0;
        if (w <= 0 || h <= 0) {
          // 无有效尺寸先不判纯音频：交给 updateDuration 的保护窗计时器，
          // 视频尺寸迟到时它被取消，切集不再闪封面/黑屏。
          return;
        }
        _audioTrackProbeTimer?.cancel();
        _audioTrackProbeTimer = null;
        _hasVideoParams = true;
        _videoW = w;
        _videoH = h;
        isAudioTrack.value = false;
        notifyFirstFrame();
        final vertical = h > w;
        if (isVertical.value != vertical) {
          isVertical.value = vertical;
          // 全屏中参数迟到：立即纠正全屏方向
          if (isFullScreen.value) {
            changeOrientation(isVertical: vertical);
          }
        }
        resolutionLabel.value = resolutionTextOf(w, h);
        if (_pendingAutoFullScreen) {
          _pendingAutoFullScreen = false;
          _autoFsFallbackTimer?.cancel();
          triggerFullScreen(status: true);
        }
      }),
      s.position.listen((pos) {
        // 切集过桥帧撤帧信号之一：position 首次推进 = demuxer/解码器已真正
        // 输出，比 videoParams（仅拿到尺寸）更接近首帧上屏。基类在无过桥帧
        // 时是零开销空操作，正常播放不受影响。
        notifyDecodedOutput();
        // 事件源加倍：有声播放 position 必然持续到达，单点 playing 未到
        // 也能解除 loading 蒙层
        if (dataStatus.value == DataStatus.loading) {
          dataStatus.value = DataStatus.loaded;
        }
        final sec = pos.inSeconds;
        if (sec != position.value && !isSeeking.value) {
          position.value = sec;
        }
        for (final cb in positionListeners) {
          cb(pos);
        }
      }),
      s.duration.listen(updateDuration),
      s.buffer.listen((buf) => buffered.value = buf.inSeconds),
      s.buffering.listen((b) => isBuffering.value = b),
      s.log.listen((log) {
        final lt = log.text.toLowerCase();
        if (lt.contains('codec') ||
            lt.contains('vdec') ||
            lt.contains('hwdec')) {
          PlayDiag.event('codec.event', '${log.prefix}: ${log.text}');
        }
        if (log.level == 'error' || log.level == 'fatal') {
          LogBus.instance.log(LogLevel.error, 'kernel',
              'mpv ${log.level}: ${log.prefix}: ${log.text}');
        } else if (LogSettings.enabled.value) {
          debugPrint(log.toString());
        }
      }),
      s.error.listen((err) {
        if (dataSource is FileSource && err.startsWith('Failed to open file')) {
          return;
        }
        final le = err.toLowerCase();
        if (le.contains('http') || le.contains('tcp') || le.contains('ssl')) {
          PlayDiag.event('net.error', err);
        }
        LogBus.instance.log(LogLevel.warn, 'kernel', 'mpv error: $err');
        // 打不开媒体（URL 失效/格式不可识别）→ 显式错误面（否则 UI 停 loading）
        if (le.contains('failed to open') || le.contains('failed to recognize')) {
          if (dataStatus.value != DataStatus.error) {
            dataStatus.value = DataStatus.error;
            PlayDiag.sessionEnd('error');
          }
        }
      }),
    ]);
  }

  void _unwireStreams() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  // ===== 字幕轨（mpv 管线：外挂 sub-add 注入 + 内嵌轨枚举/选择） =====

  /// 本会话经 sub-add 注入的 mpv 轨道 id（embeddedSubtitles 映射时排除
  /// 防双计）；换集清空
  final Set<String> _externalSubTrackIds = {};

  @override
  Future<void> loadExternalSubtitle(SubEntry? sub) async {
    final player = _mpv;
    if (player == null) return;
    // 关闭外挂：内嵌轨回 auto（mpv 自动选择语义，互斥解除）
    if (sub?.normalizedPath == null) {
      _externalSubTrackIds.clear();
      await MpvWriteGuard.async(
        'sub.close',
        () => player.setSubtitleTrack(SubtitleTrack.auto()),
      );
      return;
    }
    // 禁直挂远程 URL（SUBTITLE-DESIGN 红线 2）：normalizedPath 已是
    // Loader 归一后的本地缓存文件——mpv sub-add 带不上播放流的
    // Referer/UA，直挂必 403
    final before = player.state.tracks.subtitle.map((t) => t.id).toSet();
    await MpvWriteGuard.async(
      'sub.add',
      () => player.setSubtitleTrack(SubtitleTrack.uri(
            sub!.normalizedPath!,
            title: sub.name,
            language: sub.lang ?? 'auto',
          )),
    );
    // sub-add 落地后 track-list 事件异步到达：轮询 diff 出本次注入轨 id
    String? injectedId;
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final added = player.state.tracks.subtitle
          .where((t) =>
              !before.contains(t.id) && !_externalSubTrackIds.contains(t.id))
          .toList();
      if (added.isNotEmpty) {
        injectedId = added.first.id;
        break;
      }
    }
    if (injectedId == null) return;
    _externalSubTrackIds.add(injectedId);
    // media_kit 的 uri 分支是 `sub-add <path> cached`（加载不选中）：
    // 显式切 sid 激活（关闭外挂经上方 auto 分支恢复）
    final entry = sub;
    await MpvWriteGuard.async(
      'sub.select',
      () => player.setSubtitleTrack(
        SubtitleTrack(injectedId!, entry!.name, entry.lang),
      ),
    );
  }

  @override
  List<SubEntry> get embeddedSubtitles {
    final player = _mpv;
    if (player == null) return const [];
    final selectedId = player.state.track.subtitle.id;
    return [
      for (final t in player.state.tracks.subtitle)
        if (!_externalSubTrackIds.contains(t.id))
          SubEntry(
            id: t.id,
            name: (t.title?.isNotEmpty == true)
                ? t.title!
                : (t.language?.isNotEmpty == true)
                    ? t.language!
                    : '轨道 ${t.id}',
            origin: SubOrigin.embedded,
            lang: t.language,
            selected: t.id == selectedId,
          ),
    ];
  }

  @override
  Future<void> selectEmbeddedSubtitle(SubEntry sub) async {
    final player = _mpv;
    if (player == null) return;
    await MpvWriteGuard.async(
      'sub.embedded',
      () => player.setSubtitleTrack(SubtitleTrack(sub.id, sub.name, sub.lang)),
    );
  }

  // ===== 超分 shader（Anime4K，MIT glsl；选择不持久化——与现行为一致） =====

  String? _shadersDir;
  Future<String> get _shadersDirReady async {
    if (_shadersDir != null) return _shadersDir!;
    return _shadersDir = await AssetUtils.getOrCopy(
      'assets/shaders',
      Assets.mpvAnime4KShaders
          .followedBy(Assets.mpvAnime4KShadersLite)
          .followedBy([Assets.mpvFsrShader]),
      path.join(appSupportDirPath, 'anime_shaders'),
    );
  }

  @override
  Future<void> setShader([SuperResolutionType? type]) =>
      _applyShaderTo(_mpv, type);

  /// 把 shader 档位下发到指定播放器（主实例 / 无缝预置实例共用）。
  /// 双实例要求交接前后画质一致——预置实例 open 前也走这里挂同一档 shader。
  Future<void> _applyShaderTo(Player? player, SuperResolutionType? type) async {
    if (player == null) return;
    if (type != null) {
      superResolutionType.value = type;
      // 2026-12-09：用户选档必须落盘，否则退出播放器重进时 getter 缺省
      // quality 覆盖选择（「超分不记忆」根因）。无参调用=初始化读当前档，
      // 不写盘。写盘放在 type != null 分支，与设置页同口径。
      Pref.superResolutionType = type;
    } else {
      type = superResolutionType.value;
    }
    // 生效档位：软件渲染下 Anime4K CNN 卷积走 CPU 必卡（用户实测图片序列
    // m3u8 流「选效率仍卡」）。偏好保留在 superResolutionType，真实下发的
    // 是 effectiveSuperResolution；开硬件渲染后自动恢复用户偏好档。
    final effective = effectiveSuperResolutionOf(
      type,
      hwRender: Pref.hwRender,
    );
    effectiveSuperResolution.value = effective;
    superResolutionSuppressed.value =
        type != SuperResolutionType.disable &&
        effective == SuperResolutionType.disable;
    // glsl-shaders 写经守卫（闭包直接 await 无 catch，dispose 竞态裸抛）；
    // shader 落盘刻意留在守卫外——落盘失败是真实初始化错误须走 init.error
    switch (effective) {
      case SuperResolutionType.disable:
        await MpvWriteGuard.async(
          'glsl.clr',
          () => player.command(const ['change-list', 'glsl-shaders', 'clr', '']),
        );
      case SuperResolutionType.efficiency:
        final lite = PathUtils.buildShadersAbsolutePath(
          await _shadersDirReady,
          Assets.mpvAnime4KShadersLite,
        );
        await MpvWriteGuard.async(
          'glsl.set',
          () => player.command(['change-list', 'glsl-shaders', 'set', lite]),
        );
      case SuperResolutionType.quality:
        final full = PathUtils.buildShadersAbsolutePath(
          await _shadersDirReady,
          Assets.mpvAnime4KShaders,
        );
        await MpvWriteGuard.async(
          'glsl.set',
          () => player.command(['change-list', 'glsl-shaders', 'set', full]),
        );
      case SuperResolutionType.fsr:
        // FSRCNNX 单文件（纯 fragment hook，vo=libmpv 的 OpenGL 路径可用，
        // 不含 compute 段）。与 Anime4K 互斥，同样走 change-list set，
        // 切换档位即整组替换。
        final fsr = PathUtils.buildShadersAbsolutePath(
          await _shadersDirReady,
          const [Assets.mpvFsrShader],
        );
        await MpvWriteGuard.async(
          'glsl.set',
          () => player.command(['change-list', 'glsl-shaders', 'set', fsr]),
        );
    }
  }

  /// 时长到达（含纯音频兜底判定：duration 先于 videoParams 时延迟补判）。
  /// 立即置 true 会让新集起播先铺封面（拉不到就是破图 + 黑屏），
  /// 与 Exo 的迟到尺寸保护对齐：保护窗内 videoParams 到齐即撤销判定。
  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
    if (!shouldScheduleAudioTrackProbe(
      hasVideoParams: _hasVideoParams,
      loaded: dataStatus.value == DataStatus.loaded,
      duration: value,
    )) {
      return;
    }
    _audioTrackProbeTimer?.cancel();
    _audioTrackProbeTimer = Timer(kAudioTrackProbeDelay, () {
      if (shouldScheduleAudioTrackProbe(
        hasVideoParams: _hasVideoParams,
        loaded: dataStatus.value == DataStatus.loaded,
        duration: Duration(milliseconds: durationInMilliseconds),
      )) {
        isAudioTrack.value = true;
      }
    });
  }

  // ===== 播放原语 =====

  @override
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_refCount == 0) return;
    controls = !hideControls;
    if (repeat) {
      await seekTo(Duration.zero, isSeek: false);
    }
    await _mpv?.play();
    playerStatus.value = PlayerStatus.playing;
  }

  @override
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    await _mpv?.pause();
    playerStatus.value = PlayerStatus.paused;
  }

  @override
  Future<void> seekTo(Duration pos, {bool isSeek = true}) async {
    await _mpv?.seek(pos);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    lastPlaybackSpeed = speed;
    _playbackSpeed.value = speed;
    await _mpv?.setRate(speed);
  }

  /// 桌面软音量（0~1 → mpv 0~100；移动端音量走系统，不消费本方法）
  @override
  Future<void> kernelSetVolume(double vol) async {
    if (!PlatformUtils.isDesktop) return;
    _mpv?.setProperty(
        'volume', (vol.clamp(0.0, 1.0) * 100).toString());
  }

  @override
  Future<void> replayOrToggle() async {
    if (isCompleted) {
      await seekTo(Duration.zero, isSeek: false);
      await play();
    } else if (playerStatus.value.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  bool get isCompleted => playerStatus.value.isCompleted;

  @override
  int get positionInMilliseconds => position.value * 1000;

  // ===== 双实例无缝换集实现（对照 ds_player 1.3.4）=====

  /// 播放器当前 state 是否已有有效视频尺寸（真实解码首帧信号）
  bool _waitVideoParams(Player p) {
    final vp = p.state.videoParams;
    return (vp.w ?? 0) > 0 && (vp.h ?? 0) > 0;
  }

  /// 与 setDataSource 完全同口径的 URL/请求头处理（剥 fragment、容器后缀、
  /// UA/Referer），保证预置实例 open 的媒体与正式播放逐字节一致。
  Future<({String video, String? ua, String? referer, Map<String, String> rest})>
      _resolveMedia(DataSource dataSource, Map<String, String> headers) async {
    final rawSrc = dataSource.videoSource;
    final hintExt = containerExtOf(rawSrc);
    var video = stripUrlFragment(rawSrc);
    if (hintExt != null && !video.contains(hintExt)) {
      video = appendPathSuffix(video, hintExt);
    }
    String? ua;
    String? referer;
    Map<String, String> rest = const {};
    if (headers.isNotEmpty) {
      final h = splitMediaHeaders(headers);
      ua = h.ua ?? BrowserUa.pc;
      referer = h.referer;
      rest = h.rest;
    }
    return (video: video, ua: ua, referer: referer, rest: rest);
  }

  @override
  Future<bool> prepareSeamlessNext(
    DataSource dataSource, {
    required String key,
    required Map<String, String> httpHeaders,
    double speed = 1.0,
  }) async {
    // 串行化：补集队列连续触发时，重复调用直接复用在飞结果
    final inflight = _primeInFlight;
    if (inflight != null) return inflight;
    final task = _prepareSeamlessNext(
      dataSource,
      key: key,
      httpHeaders: httpHeaders,
      speed: speed,
    );
    _primeInFlight = task;
    try {
      return await task;
    } finally {
      if (identical(_primeInFlight, task)) _primeInFlight = null;
    }
  }

  Future<bool> _prepareSeamlessNext(
    DataSource dataSource, {
    required String key,
    required Map<String, String> httpHeaders,
    required double speed,
  }) async {
    // 已就绪同一集且同源：幂等返回；换集或缓存 URL 变化：丢弃重来
    if (canReuseStandby(
      ready: _standbyReady,
      standbyKey: _standbyKey,
      standbySource: _standbySource,
      key: key,
      source: dataSource.videoSource,
    )) {
      return true;
    }
    _discardStandby();
    if (_refCount == 0 || _mpv == null) return false;
    try {
      final pair = await _createPlayerPair();
      final player = pair.player;
      final media = await _resolveMedia(dataSource, httpHeaders);

      // 请求头：与正式播放同口径（open 前 setProperty 复设一次）
      if (media.ua != null || media.referer != null || media.rest.isNotEmpty) {
        player.setMediaHeader(
          userAgent: media.ua,
          referer: media.referer,
          headers: media.rest.isEmpty ? null : media.rest,
        );
      }
      if (media.ua != null) {
        player.setProperty('user-agent', media.ua!);
      }
      if (media.referer != null) {
        player.setProperty('referrer', media.referer!);
      }

      // 非直播缓冲参数（与 setDataSource 的 Pref.initBuffer 一致）
      final extras = <String, String>{...Pref.initBuffer(speed)};
      if (dataSource is FileSource) extras['cache'] = 'no';
      await _applyShaderTo(player, null);
      await player.setRate(speed);
      // play:false —— 停在首帧，不出声、不推进；首帧纹理已渲染就绪。
      await player.open(
        Media(media.video, extras: extras.isEmpty ? null : extras),
        play: false,
      );
      // 等待首帧真正渲染（纹理已有内容，交接后不会露黑）。
      // videoController 在 native 构造时即注册纹理并回调一次 Resize，因此
      // waitUntilFirstFrameRendered 可能早于真实视频首帧完成——再等 videoParams
      // 宽高就绪，确保解码器已出画，交接后绝不会露黑底。
      await pair.controller.waitUntilFirstFrameRendered.timeout(
        kSeamlessPrimeTimeout,
      );
      if (!_waitVideoParams(player)) {
        final vpReady = Completer<void>();
        late final StreamSubscription sub;
        sub = player.stream.videoParams.listen((p) {
          if ((p.w ?? 0) > 0 && (p.h ?? 0) > 0 && !vpReady.isCompleted) {
            vpReady.complete();
          }
        });
        // 已到达的参数再兜一次（stream 是行为Subject，订阅即回放当前值）
        if (_waitVideoParams(player)) vpReady.complete();
        try {
          await vpReady.future.timeout(kSeamlessPrimeTimeout);
        } catch (_) {
          // 超时：无视频轨/异常源，放弃无缝回落（不阻塞当前集）
        } finally {
          sub.cancel();
        }
      }
      if (_refCount == 0) {
        // 加载飞行中宿主已退出：弃用实例
        PlayerDisposeGuard.dispose(player);
        return false;
      }

      _standby = player;
      _standbyController = pair.controller;
      _standbyDataSource = dataSource;
      _standbyKey = key;
      _standbySource = dataSource.videoSource;
      _standbyReady = true;
      // 保活上限：长时间不切集（如用户停在当前集）则释放，避免两路解码常驻
      _standbyTtl?.cancel();
      _standbyTtl = Timer(kSeamlessPreparedTtl, () {
        if (_standbyKey == key) _discardStandby();
      });
      PlayDiag.event('seamless.prepared', 'key=$key');
      return true;
    } catch (e) {
      // 预载失败静默回落单实例过桥帧，绝不影响当前集播放
      _discardStandby();
      PlayDiag.event('seamless.prepare.failed', '$e');
      if (kDebugMode) debugPrint('[mpv-seamless] prepare failed: $e');
      return false;
    }
  }

  @override
  Future<bool> commitSeamlessNext({
    required String key,
    bool autoplay = true,
    double speed = 1.0,
    int seekSeconds = 0,
  }) async {
    if (!_standbyReady ||
        _standbyKey != key ||
        _standby == null ||
        _standbyController == null) {
      // 未命中留痕：真机排查 prepared 有/committed 0 的关键依据
      PlayDiag.event('seamless.commit.miss',
          'key=$key ready=$_standbyReady standby=$_standbyKey seek=$seekSeconds');
      return false;
    }
    _standbyTtl?.cancel();
    _standbyTtl = null;

    final oldPlayer = _mpv;
    final newPlayer = _standby!;
    final newController = _standbyController!;
    final newDataSource = _standbyDataSource;

    // 立即停掉旧集声音：延迟 dispose 的 120ms 内若旧实例继续播放会与
    // 新集双声叠加；pause 是同步下发的，保证交接瞬间只剩新集出声。
    oldPlayer?.pause();
    // 解绑旧主实例事件流；standby 从未 wire，此时才正式接管
    _unwireStreams();
    _mpv = newPlayer;
    if (newDataSource != null) _dataSource = newDataSource;
    videoController.value = newController;
    _wireStreams(newPlayer);
    await setRateQuiet(speed);

    // 同步新实例已就绪的解码参数到内核状态（首帧已渲染，不会再黑）
    final st = newPlayer.state;
    duration.value = st.duration.inSeconds;
    durationInMilliseconds = st.duration.inMilliseconds;
    position.value = 0;
    buffered.value = 0;
    dataStatus.value = DataStatus.loaded;
    isBuffering.value = false;
    _hasVideoParams = true;
    final w = st.videoParams.w ?? 0;
    final h = st.videoParams.h ?? 0;
    if (w > 0 && h > 0) {
      _videoW = w;
      _videoH = h;
      resolutionLabel.value = resolutionTextOf(w, h);
      final vertical = h > w;
      if (isVertical.value != vertical) {
        isVertical.value = vertical;
        if (isFullScreen.value) changeOrientation(isVertical: vertical);
      }
    }
    firstFrameAt = DateTime.now();
    clearFrozenFrame(); // 双实例首帧已在，过桥帧不再需要
    // 清掉本次切集在 playEpisode 入口预约的过桥帧信号（commit 不走
    // setDataSource 消费它），避免残留污染下一次单实例切集。
    consumeSwitchFrame();
    vcEpoch.value++; // 触发视图换绑到新纹理

    // 旧实例延迟释放：须等视图层换绑完成（下一帧），否则正在显示的旧纹理
    // 被 dispose 会闪一下；给一帧时间让 SimpleVideo 切到新 controller。
    // 走安全释放守卫：幂等 + 吞掉 media_kit 的 close 竞态（真机 -138 风暴实证）。
    // oldController 随 oldPlayer.dispose 由 media_kit 的 release 回调统一清理
    // （NativeVideoController 在 player.release 注册了 _dispose），不重复 dispose。
    if (oldPlayer != null) {
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        PlayerDisposeGuard.dispose(oldPlayer);
      });
    }

    if (autoplay) {
      await play();
    } else {
      await pause(notify: false);
    }
    // 续播：交接后直接对新 player seek，无需重新 open（黑屏根因）。
    // seek 到首帧已渲染的纹理不会闪黑；play() 已启动，seek 立即生效。
    if (seekSeconds > 0) {
      try {
        await newPlayer.seek(Duration(seconds: seekSeconds));
        position.value = seekSeconds;
      } catch (_) {
        // seek 失败不影响已交接的新集（从头播），不做降级 open
      }
    }

    // 清空预置槽位（ownership 已转给主实例）
    _standby = null;
    _standbyController = null;
    _standbyDataSource = null;
    _standbySource = null;
    _standbyKey = null;
    _standbyReady = false;
    PlayDiag.event('seamless.committed', 'key=$key');
    return true;
  }

  @override
  void discardSeamlessNext() => _discardStandby();

  void _discardStandby() {
    _standbyTtl?.cancel();
    _standbyTtl = null;
    final player = _standby;
    _standby = null;
    _standbyController = null;
    _standbyDataSource = null;
    _standbySource = null;
    _standbyKey = null;
    _standbyReady = false;
    PlayerDisposeGuard.dispose(player);
  }

  /// 设置速率但不改用户偏好记录（交接内部用）
  Future<void> setRateQuiet(double speed) async {
    lastPlaybackSpeed = speed;
    _playbackSpeed.value = speed;
    await _mpv?.setRate(speed);
  }

  /// 听视频（vid=no 关画面只出声；再开回 auto）
  @override
  Future<void> setOnlyPlayAudio(bool on) async {
    onlyPlayAudio.value = on;
    _mpv?.setProperty('vid', on ? 'no' : 'auto');
  }

  /// 截图（mpv 原生 screenshot-raw → ui.Image）
  @override
  Future<Image?> captureVideoFrame() async {
    try {
      return await _mpv?.screenshot();
    } catch (_) {
      return null;
    }
  }

  // ===== 生命周期 =====

  @override
  void releasePlayCount() {
    if (_refCount > 0) _refCount -= 1;
    if (_refCount > 0) return;
    _teardown();
  }

  void _teardown() {
    _autoFsFallbackTimer?.cancel();
    _audioTrackProbeTimer?.cancel();
    _audioTrackProbeTimer = null;
    _primeInFlight = null;
    _discardStandby(); // 双实例：页面销毁连预置实例一并释放
    _unwireStreams();
    final mpv = _mpv;
    _mpv = null;
    videoController.value = null;
    _mpvUa = null;
    _mpvReferer = null;
    _videoW = _videoH = 0;
    PlayerDisposeGuard.dispose(mpv);
    kernelCommonDispose();
    _instance = null;
    onClose();
  }

  static String _tailOf(String u) =>
      u.length <= 90 ? u : '…${u.substring(u.length - 90)}';
}
