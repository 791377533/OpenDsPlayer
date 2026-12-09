/// 常驻屏显（2026-12-07 用户诉求）：控制栏自动隐藏后仍在画面上常驻的
/// 轻提示——片名/集数、网速、系统时间、电量、进度、倍速六项，每项可独立
/// 指定落在左上/左下/右上/右下（偏好存 setting 盒
/// `persistentOsdPositions`）。
/// 6 项各自可开关（偏好存 Pref.persistentOsdFlags），跟随控制层显隐之外
/// 独立挂载（kernel_control_layer 的 Stack 主体之外），故隐藏时仍在。
library;

import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/plugin/player_kernel/widgets/persistent_osd_position.dart';
import 'package:ds_player/services/media/net_speed.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart' show Obx, RxInt, RxString, Worker, ever;
import 'package:material_ui/material_ui.dart';

/// 硬件直渲 OSD 开关的跨实例通知（内嵌/全屏共用一份）：点击后 bump，
/// 两个 PersistentOsd 实例的 Obx 都即时刷新按钮颜色，不依赖页面 setState。
final RxInt hwRenderOsdRevision = RxInt(0);

/// 六项开关的稳定键（与设置页共享，勿随意改——改键会丢用户勾选）。
abstract final class PersistentOsdKey {
  static const title = 'title';
  static const netSpeed = 'netSpeed';
  static const clock = 'clock';
  static const battery = 'battery';
  static const progress = 'progress';
  static const speed = 'speed';

  static const List<String> all = [
    title,
    netSpeed,
    clock,
    battery,
    progress,
    speed,
  ];

  /// 勾选变更版本号：设置页每次落盘 bump，常驻 OSD 的 Obx 监听它即时刷新，
  /// 不必退出播放页（跨页面静态 notifier，两个实例共用一份）。
  static final RxInt revision = RxInt(0);

  /// 生效顺序：过滤未知键/去重，未出现在偏好里的键按默认序补在末尾
  /// （旧用户首次升级、或偏好被外部改坏时不会丢项）。同角的项按此顺序
  /// 自上而下排列；落在哪个角由 OsdPosition.resolve() 决定。
  static List<String> orderedKeys() {
    final saved = Pref.persistentOsdOrder;
    final out = <String>[];
    for (final k in saved) {
      if (all.contains(k) && !out.contains(k)) out.add(k);
    }
    for (final k in all) {
      if (!out.contains(k)) out.add(k);
    }
    return out;
  }
}

/// 系统时钟：1s 自走，只有开启对应项时才起 Timer（关闭零开销）。
final class _Clock {
  static Timer? _timer;
  static final RxString text = RxString('');
  static int _refs = 0;

  static void acquire() {
    _refs++;
    if (_timer != null) return;
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  static void release() {
    if (_refs > 0) _refs--;
    if (_refs == 0) {
      _timer?.cancel();
      _timer = null;
    }
  }

  static void _tick() {
    final now = DateTime.now();
    text.value =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }
}

/// 电量：30s 轮询（与阅读器页脚同款）；无电量硬件的桌面读取失败静默留空。
final class _Battery {
  static final Battery _battery = Battery();
  static Timer? _timer;
  static final RxString text = RxString('');
  static int _refs = 0;

  static void acquire() {
    _refs++;
    if (_timer != null) return;
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _poll());
  }

  static void _poll() => _read();

  static Future<void> _read() async {
    try {
      final level = await _battery.batteryLevel;
      if (_refs > 0) text.value = '$level%';
    } catch (_) {
      // 桌面无电池：留空，不显示
    }
  }

  static void release() {
    if (_refs > 0) _refs--;
    if (_refs == 0) {
      _timer?.cancel();
      _timer = null;
      text.value = '';
    }
  }
}

/// 常驻屏显层。IgnorePointer 保证不挡手势；仅在控制层隐藏时显示
/// （由 [KernelControlLayer] 传入 controlsVisible 判定——控制栏可见时
/// 顶/底栏已表达同样信息，避免叠字）。[active] = 本实例是否为当前
/// 该显示的那一层（内嵌 vs 全屏页共用 kernel，必须二选一）。
class PersistentOsd extends StatefulWidget {
  const PersistentOsd({
    super.key,
    required this.kernel,
    required this.title,
    required this.active,
    required this.controlsVisible,
  });

  final PlayerKernel kernel;
  final String Function() title;

  /// 本实例是否为当前生效层（内嵌/全屏页二选一）
  final bool active;

  /// 控制栏是否可见（可见时本层让位，避免与顶栏/信息浮层重复）
  final bool controlsVisible;

  @override
  State<PersistentOsd> createState() => _PersistentOsdState();
}

class _PersistentOsdState extends State<PersistentOsd> {
  bool _clockHeld = false;
  bool _batteryHeld = false;
  Worker? _revWorker;

  @override
  void initState() {
    super.initState();
    _syncResources(Pref.persistentOsdFlags);
    // 设置页勾选变更走 worker 同步定时器（不在 build 内改 Rx，防重建循环）
    _revWorker = ever(PersistentOsdKey.revision, (_) {
      _syncResources(Pref.persistentOsdFlags);
    });
  }

  /// 时钟/电量定时器按当前勾选获取/释放，仅持有者计数归零才真正停表。
  void _syncResources(Map<String, bool> flags) {
    final clockOn = flags[PersistentOsdKey.clock] ?? false;
    final batteryOn = flags[PersistentOsdKey.battery] ?? false;
    if (clockOn != _clockHeld) {
      clockOn ? _Clock.acquire() : _Clock.release();
      _clockHeld = clockOn;
    }
    if (batteryOn != _batteryHeld) {
      batteryOn ? _Battery.acquire() : _Battery.release();
      _batteryHeld = batteryOn;
    }
  }

  @override
  void dispose() {
    _revWorker?.dispose();
    if (_clockHeld) _Clock.release();
    if (_batteryHeld) _Battery.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // revision 变更触发重建；flags 本身只读不写。
      PersistentOsdKey.revision.value;
      final flags = Pref.persistentOsdFlags;
      // 2026-12-09：硬件直渲按钮恒常驻，故不再因「所有信息项关闭」而整层
      // 早退——只要本层 active 且控制栏隐藏就显示（按钮总在，信息 chips 可选）。
      if (!widget.active || widget.controlsVisible) {
        return const SizedBox.shrink();
      }
      // 四项各自成组：同一角落内的项按用户排序自上而下排列。
      final positions = OsdPosition.resolve(OsdPosition.load());
      final groups = <String, List<Widget>>{
        for (final p in OsdPosition.cycle) p: <Widget>[],
      };
      for (final key in PersistentOsdKey.orderedKeys()) {
        final chip = _chipFor(key, flags);
        if (chip == null) continue;
        groups[positions[key] ?? OsdPosition.topRight]!.add(chip);
      }
      return Stack(
        children: [
          // 信息 chips 整组 IgnorePointer：文字不挡播放器手势。
          IgnorePointer(
            child: Stack(
              children: [
                for (final entry in groups.entries)
                  if (entry.value.isNotEmpty)
                    Positioned(
                      left:
                          entry.key == OsdPosition.topLeft ||
                                  entry.key == OsdPosition.bottomLeft
                              ? 10
                              : null,
                      right:
                          entry.key == OsdPosition.topRight ||
                                  entry.key == OsdPosition.bottomRight
                              ? 10
                              : null,
                      top:
                          entry.key == OsdPosition.topLeft ||
                                  entry.key == OsdPosition.topRight
                              ? 4
                              : null,
                      bottom:
                          entry.key == OsdPosition.bottomLeft ||
                                  entry.key == OsdPosition.bottomRight
                              ? 4
                              : null,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment:
                            entry.key == OsdPosition.topLeft ||
                                    entry.key == OsdPosition.bottomLeft
                                ? CrossAxisAlignment.start
                                : CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < entry.value.length; i++) ...[
                            if (i > 0) const SizedBox(height: 4),
                            entry.value[i],
                          ],
                        ],
                      ),
                    ),
              ],
            ),
          ),
          // 硬件直渲按钮独立于 IgnorePointer：唯独这一小块可点。
          _hwRenderToggle(),
        ],
      );
    });
  }

  /// 硬件直渲快捷开关（2026-12-09 用户诉求：把这个设置项也加到播放器
  /// 常驻屏显上，随时可切）。独立于信息 chips 的 IgnorePointer——信息文字
  /// 不挡手势，唯独这一小块可点。位置固定在右上角顶部（略下移避开片名）。
  /// 语义与设置页完全同款：写 hwRender + renderDirty + toast「重进播放页生效」。
  Widget _hwRenderToggle() {
    return Obx(() {
      hwRenderOsdRevision.value; // 订阅跨实例刷新
      final on = Pref.hwRender;
      return Positioned(
        top: 4,
        right: 10,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            final next = !Pref.hwRender;
            GStorage.setting.put('hwRender', next);
            KernelPluginManager.renderDirty = true;
            hwRenderOsdRevision.value++;
            SmartDialog.showToast(
                '已${next ? '开启' : '关闭'}硬件直渲，重新进入播放页生效');
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: on ? const Color(0x66000000) : const Color(0x33000000),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: on ? const Color(0xFF4CAF50) : const Color(0x88FFFFFF),
                width: 1,
              ),
            ),
            child: Text(
              on ? '直渲·开' : '直渲·关',
              style: TextStyle(
                color: on ? const Color(0xFF4CAF50) : const Color(0xF0FFFFFF),
                fontSize: Pref.persistentOsdFontSize.toDouble(),
                shadows: const [
                  Shadow(
                      offset: Offset(0, 1),
                      blurRadius: 3,
                      color: Color(0xA6000000)),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget? _chipFor(String key, Map<String, bool> flags) {
    if (flags[key] != true) return null;
    switch (key) {
      case PersistentOsdKey.title:
        final text = widget.title();
        return text.isEmpty ? null : _chip(text);
      case PersistentOsdKey.netSpeed:
        final speed = NetSpeedMonitor.speed.value;
        if (speed.isEmpty) return null;
        // 有实时速率才染绿；「0 KB/s」仍按普通白字，避免误报
        return _chip(
          speed,
          color: speed.startsWith('0 ') ? null : const Color(0xFF4CAF50),
        );
      case PersistentOsdKey.clock:
        if (_Clock.text.value.isEmpty) return null;
        return _chip(_Clock.text.value);
      case PersistentOsdKey.battery:
        if (_Battery.text.value.isEmpty) return null;
        return _chip(_Battery.text.value);
      case PersistentOsdKey.progress:
        final text = _progressText();
        return text.isEmpty ? null : _chip(text);
      case PersistentOsdKey.speed:
        return _chip('${widget.kernel.basePlaybackSpeed}x');
      default:
        return null;
    }
  }

  String _progressText() {
    final pos = widget.kernel.position.value;
    final dur = widget.kernel.duration.value;
    if (dur <= 0) return '';
    return '${_fmt(pos)} / ${_fmt(dur)}';
  }

  String _fmt(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Widget _chip(String text, {Color? color}) {
    if (text.isEmpty) return const SizedBox.shrink();
    // 字号来自设置页直接输入；revision 变更已让本 Obx 重建，即改即生效。
    return Text(
      text,
      style: TextStyle(
        color: color ?? const Color(0xF0FFFFFF),
        fontSize: Pref.persistentOsdFontSize.toDouble(),
        letterSpacing: 0.2,
        shadows: const [
          Shadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0xA6000000)),
        ],
      ),
    );
  }
}
