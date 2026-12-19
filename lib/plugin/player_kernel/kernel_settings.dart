/// 播放器节条目构造（三点面板「播放器」节，§七 7.1）：
/// 内核专属条目（超分辨率/音量/翻转/听视频）全部经 KernelCapabilities
/// 能力位与基类 no-op API 驱动（AUDIT §D2/M6），本层零内核类型判断——
/// Exo 等无该能力的内核自动隐藏对应条目，通用条目保留。
library;

import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:ds_player/models/common/play_repeat_mode.dart';
import 'package:ds_player/models/common/super_resolution_type.dart';
import 'package:ds_player/plugin/player_kernel/models/video_fit_type.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/plugin/player_kernel/widgets/persistent_osd_page.dart';
import 'package:ds_player/services/media/video_preload_service.dart';
import 'package:ds_player/services/player/background_play.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫（深色下对话框仍白底），主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 切换硬件直渲（Surface 直通）：播放器面板 / 设置页 / 自动化三处同口径。
/// 写偏好 + 标记渲染管线待重建；生效仍需重进播放页（切换直通模式要重建管线）。
void toggleHwRender() {
  final next = !Pref.hwRender;
  GStorage.setting.put(SettingBoxKey.hwRender, next);
  KernelPluginManager.renderDirty = true;
  SmartDialog.showToast('已${next ? '开启' : '关闭'}硬件直渲，重新进入播放页生效');
}

/// 缓存占用展示（字节 → 人类可读），与设置页 _formatPreloadSize 同口径。
String formatPlayerPreloadSize(int bytes) {
  if (bytes <= 0) return '0 MB';
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024).toStringAsFixed(1)} KB';
}

/// 可输入数字的通用对话框（播放器面板内配置短剧预载时长/缓存上限）。
/// 输入非法或超范围时按边界 clamp，不留空值。
Future<int?> showPlayerNumberDialog(
  BuildContext context, {
  required String title,
  required String unit,
  required int current,
  required int min,
  required int max,
}) async {
  final ctrl = TextEditingController(text: '$current');
  final picked = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title, style: const TextStyle(fontSize: 16)),
      content: TextField(
        controller: ctrl,
        keyboardType: TextInputType.number,
        autofocus: true,
        decoration: InputDecoration(
          labelText: '$unit（$min–$max）',
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => Navigator.pop(
          ctx,
          (int.tryParse(ctrl.text.trim()) ?? current).clamp(min, max),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            ctx,
            (int.tryParse(ctrl.text.trim()) ?? current).clamp(min, max),
          ),
          child: const Text('确定'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  return picked;
}

/// 播放器节条目列表。[refresh] = 面板 StatefulBuilder 的 setState（条目
/// 变更后实时反映副标题/chips 选中态）。
List<Widget> buildPlayerSection(
  BuildContext context, {
  required PlayerKernel kernel,
  required VoidCallback refresh,
  required PlayRepeatMode repeatMode,
  required ValueChanged<PlayRepeatMode> onSelectRepeatMode,
  required VoidCallback? onEditSkip,
  required String skipLabel,
}) {
  Widget chipsRow(List<Widget> chips) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Row(spacing: 8, children: chips),
  );

  return [
    // 超分辨率（capabilities.superResolution，setShader 基类 no-op 缺省）
    if (kernel.capabilities.superResolution)
      ListTile(
        dense: true,
        leading: const Icon(Icons.stay_current_landscape_outlined, size: 20),
        title: const Text('超分辨率', style: TextStyle(fontSize: 14)),
        subtitle: Text(
          kernel.superResolutionSuppressed.value
              ? '已选：${kernel.superResolutionType.value.label} · 软件渲染下自动禁用（开硬件渲染生效）'
              : '当前：${kernel.effectiveSuperResolution.value.label}',
          style: TextStyle(
            fontSize: 12,
            color: kernel.superResolutionSuppressed.value
                ? Colors.orangeAccent
                : null,
          ),
        ),
        onTap: () async {
          final picked = await showEnumDialog<SuperResolutionType>(
            context,
            title: '超分辨率',
            values: SuperResolutionType.values,
            label: (v) => v.label,
            current: kernel.superResolutionType.value,
          );
          if (picked != null) {
            await kernel.setShader(picked);
            refresh();
          }
        },
      ),

    // 常驻屏显（2026-12-07）：紧随超分辨率之后。控制栏隐藏时仍在画面
    // 常驻片名/网速/时间/电量/进度/倍速，六项各自开关。
    ListTile(
      dense: true,
      leading: const Icon(Icons.dashboard_customize_outlined, size: 20),
      title: const Text('常驻屏显', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        '隐藏控制栏后仍常驻片名 / 网速 / 时间 / 电量 / 进度 / 倍速',
        style: TextStyle(fontSize: 12),
      ),
      onTap: () {
        // 先存 navigator 再用：pop 掉面板后旧 context 已失效，不能复用。
        // 右侧 1/3 面板 + 透明遮罩：调开关时能同时看到画面上的 OSD 效果；
        // 窄屏（手机）保底 360 逻辑像素，避免 1/3 太窄放不下开关文案。
        final navigator = Navigator.of(context);
        final screenWidth = MediaQuery.of(context).size.width;
        late final double factor;
        if (screenWidth >= 700) {
          factor = 1 / 3;
        } else if (screenWidth < 360) {
          factor = 1.0;
        } else {
          factor = 360 / screenWidth;
        }
        navigator.pop();
        showSidePanel(
          context,
          navigator: navigator,
          widthFactor: factor,
          barrierColor: Colors.transparent,
          builder: (_) => const PersistentOsdPage(),
        );
      },
    ),

    // 硬件直渲（Surface 直通，2026-12-09）：用户要求与「常驻屏显」同级，
    // 直接放面板里可切（上一版误加到画面常驻屏显上，已回退）。切换需重建
    // 渲染管线，与设置页同口径提示「重进播放页生效」。
    SwitchListTile(
      dense: true,
      secondary: const Icon(Icons.hd_outlined, size: 20),
      title: const Text('硬件直渲', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        'Surface 直通 · 切换后重新进入播放页生效',
        style: TextStyle(fontSize: 12),
      ),
      value: Pref.hwRender,
      onChanged: (_) {
        toggleHwRender();
        refresh();
      },
    ),

    // 双实例无缝换集（MPV 与 exo 通道全平台声明 seamless 能力：含 Windows
    // MDK 与 Android ExoPlayer）：预置第二播放器提前 open 下一集停在首帧，
    // 切集原子交接、无黑屏；依赖「预载」开关。IJK 不显示本开关。
    if (kernel.capabilities.seamless)
      SwitchListTile(
        dense: true,
        secondary: const Icon(Icons.call_split, size: 20),
        title: const Text('无缝换集', style: TextStyle(fontSize: 14)),
        subtitle: const Text(
          '预置播放器提前就绪，切集无黑屏（需开启预载）',
          style: TextStyle(fontSize: 12),
        ),
        value: Pref.seamlessPlayback,
        onChanged: (v) {
          GStorage.setting.put(SettingBoxKey.seamlessPlayback, v);
          if (!v) kernel.discardSeamlessNext();
          refresh();
        },
      ),

    // 短剧预载（2026-12-19）：设置页「播放器 → 短剧预载」整组搬到播放器
    // 三点面板，紧跟「无缝换集」下方（无缝换集依赖预载，两者相邻便于理解）。
    // 与设置页同口径读写 Pref.shortDramaPreload* / 同一缓存服务，零新增状态。
    SwitchListTile(
      dense: true,
      secondary: const Icon(Icons.download_for_offline_outlined, size: 20),
      title: const Text('短剧预载', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        '从当前集开始往后自动缓存视频，切集免缓冲',
        style: TextStyle(fontSize: 12),
      ),
      value: Pref.shortDramaPreload,
      onChanged: (v) {
        Pref.shortDramaPreload = v;
        SmartDialog.showToast(v ? '已开启：从当前集开始往后自动缓存' : '已关闭：不再后台缓存视频');
        refresh();
      },
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.schedule, size: 20),
      title: const Text('预载时长上限', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        '每集时长需短于这个时间才缓存（1–6000 分钟，可输入）',
        style: TextStyle(fontSize: 12),
      ),
      trailing: TextButton(
        onPressed: () async {
          final picked = await showPlayerNumberDialog(
            context,
            title: '预载时长上限',
            unit: '分钟',
            current: Pref.shortDramaPreloadMinutes,
            min: 1,
            max: 6000,
          );
          if (picked != null) {
            Pref.shortDramaPreloadMinutes = picked;
            refresh();
          }
        },
        child: Text('${Pref.shortDramaPreloadMinutes} 分钟'),
      ),
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.storage_outlined, size: 20),
      title: const Text('缓存大小上限', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        '缓存总量触及即淘汰最旧的集（100–20480 MB，可输入）',
        style: TextStyle(fontSize: 12),
      ),
      trailing: TextButton(
        onPressed: () async {
          final picked = await showPlayerNumberDialog(
            context,
            title: '缓存大小上限',
            unit: 'MB',
            current: Pref.shortDramaPreloadMaxMb,
            min: 100,
            max: 20480,
          );
          if (picked != null) {
            Pref.shortDramaPreloadMaxMb = picked;
            refresh();
          }
        },
        child: Text('${Pref.shortDramaPreloadMaxMb} MB'),
      ),
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.cleaning_services_outlined, size: 20),
      title: const Text('清理短剧预载缓存', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        '含源的视频临时文件；不含手动下载和内核缓存',
        style: TextStyle(fontSize: 12),
      ),
      trailing: TextButton(
        onPressed: () {
          final freed = VideoPreloadService.clearCache();
          refresh();
          SmartDialog.showToast(
            freed > 0 ? '已清理 ${formatPlayerPreloadSize(freed)}' : '暂无预载缓存',
          );
        },
        child: Text(
          formatPlayerPreloadSize(VideoPreloadService.cacheSizeBytes()),
        ),
      ),
    ),

    // 画面比例（capabilities.videoFit，三内核通用：VideoFitType 基类 Rx，
    // 全局记忆；与底栏 _fitMenu 同一 toggleVideoFit 收口）
    if (kernel.capabilities.videoFit)
      ListTile(
        dense: true,
        leading: const Icon(Icons.aspect_ratio, size: 20),
        title: const Text('画面比例', style: TextStyle(fontSize: 14)),
        subtitle: Text(
          '当前：${kernel.videoFit.value.desc}',
          style: const TextStyle(fontSize: 12),
        ),
        onTap: () async {
          final picked = await showEnumDialog<VideoFitType>(
            context,
            title: '画面比例',
            values: VideoFitType.values,
            label: (v) => v.desc,
            current: kernel.videoFit.value,
          );
          if (picked != null) {
            kernel.toggleVideoFit(picked);
            refresh();
          }
        },
      ),

    // 播放器音量（capabilities.playerVolume，0~maxVolume 滑条；
    // 桌面走系统音量条不提供）
    if (kernel.capabilities.playerVolume && PlatformUtils.isMobile)
      ListTile(
        dense: true,
        leading: const Icon(Icons.volume_up, size: 20),
        title: const Text('播放器音量', style: TextStyle(fontSize: 14)),
        subtitle: Text(
          '当前：${(kernel.volume.value * 100).toStringAsFixed(0)}%',
          style: const TextStyle(fontSize: 12),
        ),
        onTap: () async {
          final v = await _showVolumeSliderDialog(
            context,
            current: kernel.volume.value,
            max: kernel.maxVolume,
          );
          if (v != null) {
            await kernel.setVolume(v, showIndicator: false);
            refresh();
          }
        },
      ),

    // 播放顺序（宿主驱动：DetailController.selectRepeatMode，无随机态）
    ListTile(
      dense: true,
      leading: Icon(repeatMode.icon, size: 20),
      title: const Text('播放顺序', style: TextStyle(fontSize: 14)),
      subtitle: Text(
        '当前：${repeatMode.title}',
        style: const TextStyle(fontSize: 12),
      ),
      onTap: () async {
        final picked = await showEnumDialog<PlayRepeatMode>(
          context,
          title: '播放顺序',
          values: PlayRepeatMode.values,
          label: (v) => v.title,
          current: repeatMode,
        );
        if (picked != null) {
          onSelectRepeatMode(picked);
          refresh();
        }
      },
    ),

    // 跳过片头/片尾（宿主 onEditSkip = 既有 editSkipPrompt 对话框）
    if (onEditSkip != null)
      ListTile(
        dense: true,
        leading: const Icon(Icons.skip_next, size: 20),
        title: const Text('跳过片头/片尾', style: TextStyle(fontSize: 14)),
        subtitle: Text(skipLabel, style: const TextStyle(fontSize: 12)),
        onTap: () {
          Navigator.of(context).pop();
          onEditSkip();
        },
      ),

    // chips 行：画面翻转（capabilities.flip，基类占位字段）
    if (kernel.capabilities.flip)
      chipsRow([
        FilterChip(
          label: const Text('左右翻转', style: TextStyle(fontSize: 13)),
          selected: kernel.flipX.value,
          onSelected: (_) {
            kernel.flipX.toggle();
            refresh();
          },
        ),
        FilterChip(
          label: const Text('上下翻转', style: TextStyle(fontSize: 13)),
          selected: kernel.flipY.value,
          onSelected: (_) {
            kernel.flipY.toggle();
            refresh();
          },
        ),
      ]),

    // chips 行：听视频（capabilities.listenVideo；T4 单轨用 vid=no 方案，
    // 换集保持，电视隐藏）
    if (kernel.capabilities.listenVideo && !kernel.isLive)
      chipsRow([
        Obx(
          () => FilterChip(
            label: const Text('听视频', style: TextStyle(fontSize: 13)),
            selected: kernel.onlyPlayAudio.value,
            onSelected: (on) async {
              await kernel.setOnlyPlayAudio(on);
              SmartDialog.showToast(on ? '已关闭画面，仅播放声音' : '已恢复画面');
              refresh();
            },
          ),
        ),
      ]),

    // chips 行：后台播放 + 播放失败自动切换内核（通用，双向同步写 Pref，
    // 两入口同语义，§三-6）。切换内核闸门 = Pref.autoSwitchKernel，关后
    // Exo 失败直接落错误态不静默换 MPV（用户要求可关）
    chipsRow([
      FilterChip(
        label: const Text('后台播放', style: TextStyle(fontSize: 13)),
        selected: Pref.backgroundPlay,
        onSelected: (on) {
          GStorage.setting.put(SettingBoxKey.backgroundPlay, on);
          if (kernel.continuePlayInBackground.value != on) {
            kernel.setContinuePlayInBackground();
          }
          // FGS 跟随开关：播放页已打开时切开关，保活前台服务须即时
          // 启停（此前只在播放页打开时机启停，中途开开关 FGS 不会补启）
          on ? BackgroundPlay.startIfEnabled() : BackgroundPlay.stop();
          SmartDialog.showToast(on ? '后台播放已开启' : '后台播放已关闭');
          refresh();
        },
      ),
      FilterChip(
        label: const Text('自动切换内核', style: TextStyle(fontSize: 13)),
        selected: Pref.autoSwitchKernel,
        onSelected: (on) {
          Pref.autoSwitchKernel = on;
          SmartDialog.showToast(
            on ? '已开启：Exo 播不动时自动换 MPV' : '已关闭：播放失败直接报错',
          );
          refresh();
        },
      ),
    ]),
  ];
}

/// 通用枚举选择对话框（SimpleDialog，当前值高亮主题色）
Future<T?> showEnumDialog<T>(
  BuildContext context, {
  required String title,
  required List<T> values,
  required String Function(T) label,
  required T current,
}) {
  return showDialog<T>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title, style: const TextStyle(fontSize: 16)),
      children: [
        for (final v in values)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, v),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label(v),
                    style: TextStyle(
                      fontSize: 14,
                      color: v == current
                          ? Theme.of(context).colorScheme.primary
                          : null,
                      fontWeight: v == current
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
                if (v == current)
                  Icon(
                    Icons.check,
                    size: 18,
                    color: Theme.of(context).colorScheme.primary,
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// 音量滑条对话框（简化等价：100% 步进）
Future<double?> _showVolumeSliderDialog(
  BuildContext context, {
  required double current,
  required double max,
}) {
  var value = current;
  return showDialog<double>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('播放器音量', style: TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${(value * 100).toStringAsFixed(0)}%'),
            TvSlider(
              min: 0,
              max: max,
              // 移动端 max=1.0（0-1 制）：round() 后 divisions=1 会让显示值
              // 吸附到 0/100 两档（Material Slider 对传入 value 也走
              // _discretize）——系统音量 <50% 时 thumb 恒贴最左（真机实锤）。
              // 0-1 域取 100 档与副标题百分数对齐；桌面 130 制维持 1 档/单位。
              divisions: max <= 1.0 ? 100 : max.round(),
              value: value.clamp(0, max),
              onChanged: (v) => setState(() => value = v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, value),
            child: const Text('确认'),
          ),
        ],
      ),
    ),
  );
}
