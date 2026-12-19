/// 常驻屏显设置页（三点面板「播放器」节 → 超分辨率 下一条入口）：
/// 勾选后控制栏自动隐藏时，画面顶部/左右仍常驻显示对应信息。
/// UI 与 [PersistentOsd] 共用 [PersistentOsdKey]，勾选即时落 Pref。
/// 六项可长按拖动排序（同 py 源管理），顺序决定同一角落内的排列次序；
/// TV 无拖拽概念，降级为每行的「上移 / 下移」按钮。
/// 每项副标题右侧的红色位置文字可点击，按「左下→左上→右上→右下」循环，
/// 决定该项贴在画面哪个角（[OsdPosition]，落 setting 盒
/// `persistentOsdPositions`）。
library;

import 'package:ds_player/plugin/player_kernel/widgets/persistent_osd.dart';
import 'package:ds_player/plugin/player_kernel/widgets/persistent_osd_position.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

class PersistentOsdPage extends StatefulWidget {
  const PersistentOsdPage({super.key});

  @override
  State<PersistentOsdPage> createState() => _PersistentOsdPageState();
}

class _PersistentOsdPageState extends State<PersistentOsdPage> {
  late Map<String, bool> _flags;
  late List<String> _order;
  late Map<String, String> _positions;
  late final TextEditingController _fontSizeController;

  static const _items = <(String, String, String)>[
    (PersistentOsdKey.title, '影片名称', '显示片名与集数'),
    (PersistentOsdKey.netSpeed, '实时网速', '显示当前下载速率（有网速时绿色）'),
    (PersistentOsdKey.clock, '系统时间', '显示当前时间'),
    (PersistentOsdKey.battery, '电池电量', '显示当前电量'),
    (PersistentOsdKey.progress, '播放进度', '显示当前与总时长'),
    (PersistentOsdKey.speed, '播放倍速', '显示当前倍速'),
  ];

  static (String, String, String) _meta(String key) =>
      _items.firstWhere((item) => item.$1 == key, orElse: () => (key, key, ''));

  @override
  void initState() {
    super.initState();
    _flags = Map<String, bool>.from(Pref.persistentOsdFlags);
    _order = PersistentOsdKey.orderedKeys();
    _positions = OsdPosition.resolve(OsdPosition.load());
    _fontSizeController = TextEditingController(
      text: Pref.persistentOsdFontSize.toString(),
    );
  }

  @override
  void dispose() {
    _fontSizeController.dispose();
    super.dispose();
  }

  void _commit() {
    Pref.persistentOsdFlags = _flags;
    Pref.persistentOsdOrder = _order;
    OsdPosition.save(_positions);
    PersistentOsdKey.revision.value++;
  }

  /// 点击位置红字：左下 → 左上 → 右上 → 右下，写入偏好并立即生效。
  void _cyclePosition(int index) {
    if (index < 0 || index >= _order.length) return;
    final key = _order[index];
    setState(() {
      _positions[key] = OsdPosition.next(_positions[key] ?? '');
    });
    _commit();
  }

  void _setAll(bool on) {
    setState(() {
      _flags = {for (final key in PersistentOsdKey.all) key: on};
    });
    _commit();
  }

  /// onReorderItem 的 newIndex 已扣除被拖项，直接按「移除后」位置插入。
  void _reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _order.length) return;
    setState(() {
      final key = _order.removeAt(oldIndex);
      _order.insert(newIndex.clamp(0, _order.length).toInt(), key);
    });
    _commit();
  }

  /// TV 遥控：独立 Scrollable 的 ReorderableListView 会被方向遍历过滤，
  /// 排序改走「上移 / 下移」按钮。
  void _move(int index, bool up) {
    final target = up ? index - 1 : index + 1;
    if (target < 0 || target >= _order.length) return;
    setState(() {
      final key = _order.removeAt(index);
      _order.insert(target, key);
    });
    _commit();
  }

  @override
  Widget build(BuildContext context) {
    final allOn = PersistentOsdKey.all.every((k) => _flags[k] == true);
    final isTv = PlatformUtils.isTv;
    final size = MediaQuery.sizeOf(context);
    // 手机横屏时收起说明文字（占一行），竖屏保留首次引导。
    final hideHint = OsdPosition.hideHintInLandscape(size.width, size.height);
    return Scaffold(
      appBar: AppBar(title: const Text('常驻屏显')),
      body: Column(
        children: [
          if (!hideHint)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                '勾选后，控制栏自动隐藏时仍常驻显示对应信息。点击每项的位置文字'
                '可在 左下/左上/右上/右下 间切换；按住把手拖动调整顺序。',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          Expanded(
            child: isTv
                ? ListView.builder(
                    itemCount: _order.length,
                    itemBuilder: (context, i) => _tile(i, isTv: true),
                  )
                : ReorderableListView(
                    buildDefaultDragHandles: false,
                    onReorderItem: _reorder,
                    children: [
                      for (var i = 0; i < _order.length; i++) _tile(i),
                    ],
                  ),
          ),
          SwitchListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            title: const Text('屏底进度条', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '控制栏隐藏时，画面最底部仍常驻一条进度条（可拖动）',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
            value: Pref.persistentBottomBar,
            onChanged: (v) {
              setState(() => Pref.persistentBottomBar = v);
            },
          ),
          ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            title: const Text('文字大小', style: TextStyle(fontSize: 13)),
            subtitle: const Text(
              '直接输入字号（8~36），即刻生效',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
            trailing: SizedBox(
              width: 76,
              child: TextField(
                controller: _fontSizeController,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 6,
                  ),
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) {
                  final n = int.tryParse(v.trim());
                  if (n == null || n < 8 || n > 36) return;
                  Pref.persistentOsdFontSize = n;
                  PersistentOsdKey.revision.value++;
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(36),
              ),
              onPressed: () => _setAll(!allOn),
              child: Text(allOn ? '全部关闭' : '全部开启'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(int index, {bool isTv = false}) {
    final key = _order[index];
    final (_, label, desc) = _meta(key);
    final tile = SwitchListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      title: Text(label, style: const TextStyle(fontSize: 13)),
      subtitle: Row(
        children: [
          Expanded(
            child: Text(
              desc,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ),
          TextButton(
            onPressed: () => _cyclePosition(index),
            style: TextButton.styleFrom(
              foregroundColor: Colors.red,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            ),
            child: Text(
              OsdPosition.label(
                _positions[key] ??
                    OsdPosition.defaults[key] ??
                    OsdPosition.topRight,
              ),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      value: _flags[key] ?? false,
      onChanged: (v) {
        setState(() => _flags[key] = v);
        _commit();
      },
      secondary: isTv
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '上移',
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  onPressed: index > 0 ? () => _move(index, true) : null,
                ),
                IconButton(
                  tooltip: '下移',
                  icon: const Icon(Icons.arrow_downward, size: 18),
                  onPressed: index < _order.length - 1
                      ? () => _move(index, false)
                      : null,
                ),
              ],
            )
          : ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.drag_handle, size: 20),
              ),
            ),
    );
    if (isTv) return tile;
    return ReorderableDelayedDragStartListener(
      key: ValueKey(key),
      index: index,
      child: tile,
    );
  }
}
