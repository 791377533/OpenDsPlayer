import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// 切集过桥层（2026-12-08）：新集首帧纹理就绪前用旧集最后一帧盖住黑底。
/// 只在宿主显式切集写入过桥帧时可见，首帧到达后内核自动回收（150ms 缓冲
/// 防 videoParams 早于纹理换帧露黑）。不参与命中，不挡控制栏。
class FrozenFrameOverlay extends StatelessWidget {
  const FrozenFrameOverlay({super.key, required this.kernel});

  final PlayerKernel kernel;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final frame = kernel.frozenFrame.value;
      if (frame == null) return const SizedBox.shrink();
      return Positioned.fill(
        child: IgnorePointer(
          child: RawImage(
            image: frame,
            fit: BoxFit.cover,
            alignment: Alignment.center,
          ),
        ),
      );
    });
  }
}
