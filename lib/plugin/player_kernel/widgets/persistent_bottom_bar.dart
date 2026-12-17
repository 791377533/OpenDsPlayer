/// 屏底常驻进度条（2026-12-17 用户诉求）：控制栏自动隐藏后，画面最底部仍
/// 常驻一条细进度条（蓝=已播 / 绿=缓冲），样式与 [KernelProgressBar] 一致，
/// 可拖动 seek。开关存 `Pref.persistentBottomBar`，默认关不影响存量用户。
///
/// 与 [PersistentOsd] 同一套「单一活层」判定：内嵌实例仅非全屏绘、全屏页实例
/// （uiScope 以 _fs 结尾）仅全屏绘，避免两层叠画；控制栏可见时让位给完整
/// 底栏进度行，隐藏时才出现。IgnorePointer 不用——本条支持拖动 seek。
library;

import 'package:ds_player/common/widgets/progress_bar/audio_video_progress_bar.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/utils/feed_back.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:get/get.dart' show Obx;
import 'package:material_ui/material_ui.dart';

class PersistentBottomBar extends StatelessWidget {
  const PersistentBottomBar({
    super.key,
    required this.kernel,
    required this.active,
    this.headSkip = 0,
    this.tailSkip = 0,
  });

  final PlayerKernel kernel;

  /// 本实例是否为当前生效层（内嵌/全屏二选一）
  final bool active;
  final int headSkip;
  final int tailSkip;

  void _onDragStart(ThumbDragDetails d) {
    feedBack();
    kernel
      ..position.value = d.seconds
      ..isSeeking.value = true;
  }

  void _onDragUpdate(ThumbDragDetails d) {
    kernel.position.value = d.seconds;
  }

  void _onSeek(int milliseconds) {
    kernel
      ..onSeekEnd()
      ..seekTo(Duration(milliseconds: milliseconds), isSeek: false);
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // 无条件读 Rx，避免 GetX 判 improper use（先短路会零依赖）
      final enabled = Pref.persistentBottomBar;
      final controlsVisible = kernel.showControls.value;
      final dur = kernel.duration.value;
      if (!enabled || !active || controlsVisible || dur <= 0) {
        return const SizedBox.shrink();
      }
      final buffered = kernel.isFullyCached.value
          ? dur
          : (kernel.cachedUntil.value > kernel.buffered.value
              ? kernel.cachedUntil.value
              : kernel.buffered.value);
      // 贴屏幕最底：无左右 padding 的整条 rail，thumb 缩小到 4.5，
      // 高度 4px，视觉上是「进度指示」而非主控制条。
      return Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: Container(
          height: 14,
          color: const Color(0x66000000),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ProgressBar(
                progress: kernel.position.value,
                buffered: buffered,
                total: dur,
                progressBarColor: const Color(0xFF1677FF),
                baseBarColor: const Color(0x3DFFFFFF),
                bufferedBarColor: const Color(0xFF00E676),
                thumbColor: Colors.white,
                thumbGlowColor: const Color(0x401677FF),
                barHeight: 3.5,
                thumbRadius: 4.5,
                thumbGlowRadius: 8,
                headSkip: headSkip,
                tailSkip: tailSkip,
                onDragStart: _onDragStart,
                onDragUpdate: _onDragUpdate,
                onSeek: _onSeek,
              ),
            ],
          ),
        ),
      );
    });
  }
}