/// 常驻屏显设置页（三点面板「播放器」节 → 超分辨率 下一条入口）：
/// 勾选后控制栏自动隐藏时，画面顶部/左右仍常驻显示对应信息。
/// UI 与 [PersistentOsd] 共用 [PersistentOsdKey]，勾选即时落 Pref。
library;

import 'package:ds_player/plugin/player_kernel/widgets/persistent_osd.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

class PersistentOsdPage extends StatefulWidget {
  const PersistentOsdPage({super.key});

  @override
  State<PersistentOsdPage> createState() => _PersistentOsdPageState();
}

class _PersistentOsdPageState extends State<PersistentOsdPage> {
  late Map<String, bool> _flags;
  late final TextEditingController _fontSizeController;

  static const _items = <(String, String, String)>[
    (PersistentOsdKey.title, '影片名称', '左上角显示片名与集数'),
    (PersistentOsdKey.netSpeed, '实时网速', '右上角显示当前下载速率（有网速时绿色）'),
    (PersistentOsdKey.clock, '系统时间', '右上角显示当前时间'),
    (PersistentOsdKey.battery, '电池电量', '右上角显示当前电量'),
    (PersistentOsdKey.progress, '播放进度', '右上角显示当前与总时长'),
    (PersistentOsdKey.speed, '播放倍速', '右上角显示当前倍速'),
  ];

  @override
  void initState() {
    super.initState();
    _flags = Map<String, bool>.from(Pref.persistentOsdFlags);
    _fontSizeController =
        TextEditingController(text: Pref.persistentOsdFontSize.toString());
  }

  @override
  void dispose() {
    _fontSizeController.dispose();
    super.dispose();
  }

  void _commit() {
    Pref.persistentOsdFlags = _flags;
    PersistentOsdKey.revision.value++;
  }

  void _setAll(bool on) {
    setState(() {
      _flags = {
        for (final key in PersistentOsdKey.all) key: on,
      };
    });
    _commit();
  }

  @override
  Widget build(BuildContext context) {
    final allOn = PersistentOsdKey.all.every((k) => _flags[k] == true);
    return Scaffold(
      appBar: AppBar(title: const Text('常驻屏显')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              '勾选后，控制栏自动隐藏时仍会在画面顶部常驻显示对应信息。',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          for (final (key, label, desc) in _items)
            SwitchListTile(
              dense: true,
              title: Text(label, style: const TextStyle(fontSize: 14)),
              subtitle: Text(desc,
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
              value: _flags[key] ?? false,
              onChanged: (v) {
                setState(() => _flags[key] = v);
                _commit();
              },
            ),
          ListTile(
            dense: true,
            title: const Text('文字大小', style: TextStyle(fontSize: 14)),
            subtitle: const Text('直接输入字号（8~36），即刻生效',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
            trailing: SizedBox(
              width: 76,
              child: TextField(
                controller: _fontSizeController,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding:
                      EdgeInsets.symmetric(vertical: 6, horizontal: 6),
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
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: () => _setAll(!allOn),
              child: Text(allOn ? '全部关闭' : '全部开启'),
            ),
          ),
        ],
      ),
    );
  }
}
