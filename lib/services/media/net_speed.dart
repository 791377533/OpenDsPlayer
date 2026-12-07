import 'dart:async';

import 'package:ds_player/plugin/mpv_kernel/mpv_kernel.dart'
    show MpvKernel;
import 'package:ds_player/services/media/video_preload_service.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:get/get.dart';

/// 播放实时网速（信息浮层显示，docs/player/CONTROL-BAR-UNIFY-DESIGN.md §5）：
/// Android 经 TrafficStats 按 uid 统计接收字节每秒差分；桌面（MPV）1s 轮询
/// media_kit/mpv 的 `cache-speed` 属性并入同一出口，读取失败保持空串静默。
abstract final class NetSpeedMonitor {
  static const _channel = MethodChannel('com.dsplayer/kernel_plugin');
  static Timer? _timer;
  static int _lastBytes = -1;
  static DateTime _lastAt = DateTime.now();
  /// 桌面预载字节差分的上一采样值（与 Android TrafficStats 计数分开，
  /// 桌面走 VideoPreloadService.totalDownloadedBytes 单调计数）。
  static int _lastPreloadBytes = -1;
  static DateTime _lastPreloadAt = DateTime.now();

  /// 形如「2.5 MB/s」，空 = 不显示
  static final speed = ''.obs;

  static void start() {
    if (_timer != null) return;
    _lastBytes = -1;
    _lastPreloadBytes = -1;
    _tick(null);
    _timer = Timer.periodic(const Duration(seconds: 1), _tick);
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _lastBytes = -1;
    _lastPreloadBytes = -1;
    speed.value = '';
  }

  static Future<void> _tick(Timer? _) async {
    try {
      if (PlatformUtils.isDesktop) {
        // 桌面：MPV 走 cache-speed；MDK/其他内核无该属性 → 回退到短剧
        // 预载的真实下载字节差分（MDK 播放缓存/边下边播时都有预载流量）。
        final mpv = await _mpvCacheSpeed();
        if (mpv.isNotEmpty) {
          speed.value = mpv;
          return;
        }
        speed.value = _preloadSpeed();
        return;
      }
      final now = await _channel.invokeMethod<int>('netRxBytes');
      if (now == null) return;
      final prev = _lastBytes;
      final prevAt = _lastAt;
      _lastBytes = now;
      _lastAt = DateTime.now();
      if (prev < 0) return;
      final seconds = _lastAt.difference(prevAt).inMilliseconds / 1000;
      if (seconds <= 0) return;
      final bytesPerSec = ((now - prev) / seconds).round();
      if (bytesPerSec < 0) return;
      speed.value = _format(bytesPerSec);
    } catch (_) {
      // 桌面端无实现/内核未就绪：保持空串，静默
    }
  }

  /// 桌面 MPV：读 cache-speed（当前播放器实例不在播放/不存在时为空）
  static Future<String> _mpvCacheSpeed() async {
    final kernel = MpvKernel.instance;
    final player = kernel?.mpvPlayer;
    if (player == null) return '';
    try {
      // fork 的 Player 即 NativePlayer（typedef Player = NativePlayer）
      final v = player.getProperty('cache-speed');
      final bytes = double.tryParse(v)?.round() ?? 0;
      if (bytes <= 0) return '';
      return _format(bytes);
    } catch (_) {
      return '';
    }
  }

  /// 桌面 MDK 回退源：按秒差分预载累计下载字节。
  /// 首帧（prev<0）只记基线不显示；无流量差分时返回空串（OSD 不渲染）。
  static String _preloadSpeed() {
    final now = VideoPreloadService.totalDownloadedBytes;
    final at = DateTime.now();
    final prev = _lastPreloadBytes;
    final prevAt = _lastPreloadAt;
    _lastPreloadBytes = now;
    _lastPreloadAt = at;
    if (prev < 0) return '';
    final seconds = at.difference(prevAt).inMilliseconds / 1000;
    if (seconds <= 0) return '';
    final delta = now - prev;
    if (delta <= 0) return '';
    return _format((delta / seconds).round());
  }

  static String _format(int bytesPerSec) => bytesPerSec >= 1024 * 1024
      ? '${(bytesPerSec / 1024 / 1024).toStringAsFixed(1)} MB/s'
      : '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
}
