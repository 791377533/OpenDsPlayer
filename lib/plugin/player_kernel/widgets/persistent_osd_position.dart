/// 常驻屏显四角位置（2026-12-07 用户诉求：设置页每行的位置红字可点击，
/// 按「左下 → 左上 → 右上 → 右下」循环切换，六项各自落在不同的角）。
///
/// 位置常量与循环逻辑为纯函数（便于单元测试）；落盘走 setting 盒的
/// `persistentOsdPositions` 键（JSON `Map<String, String>`，与其他 Pref 一样
/// 由 GStorage 统一托管）。
library;

import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:ds_player/utils/storage.dart' show GStorage;

abstract final class OsdPosition {
  static const _prefKey = 'persistentOsdPositions';

  /// 读取已落盘的六项位置；空/损坏返回空 Map，由 [resolve] 补默认四角。
  static Map<String, String> load() {
    final raw = GStorage.setting.get(_prefKey) as String?;
    if (raw == null || raw.isEmpty) return const <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const <String, String>{};
      return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return const <String, String>{};
    }
  }

  static void save(Map<String, String> positions) =>
      GStorage.setting.put(_prefKey, jsonEncode(positions));

  static const bottomLeft = 'bottomLeft';
  static const topLeft = 'topLeft';
  static const topRight = 'topRight';
  static const bottomRight = 'bottomRight';

  /// 顶部两角距顶内边距（贴边，保持原样）。
  static const double topInset = 4;

  /// 底部两角距底内边距：比顶部多让出「一行」，让左下进度/右下倍速
  /// 从紧贴底边上移一行，并避开屏底常驻进度条（高 14px）。
  /// 行数随字号自适应（字号越大让位越多，避免大字压进度条）。
  static double bottomInset(int fontSize) => (fontSize + 8).toDouble();

  /// 手机横屏时隐藏设置页顶部那段说明文字（2026-12-18 用户诉求：横屏时
  /// 说明占了一行，收起让位给选项）。纯函数便于测试：宽 > 高即横屏。
  static bool hideHintInLandscape(double width, double height) =>
      width > height;

  /// 点击红字的切换顺序（用户指定：左下 → 左上 → 右上 → 右下）
  static const List<String> cycle = [
    bottomLeft,
    topLeft,
    topRight,
    bottomRight,
  ];

  /// 六项默认落点（与 2026-12-07 用户截图上标注的初始位置一致）。
  /// key 与 `PersistentOsdKey` 的字符串一致；未写偏好/旧用户按此分配。
  static const Map<String, String> defaults = {
    'title': topLeft,
    'progress': bottomLeft,
    'clock': topRight,
    'netSpeed': topRight,
    'battery': topRight,
    'speed': bottomRight,
  };

  static String label(String position) {
    switch (position) {
      case bottomLeft:
        return '左下';
      case topRight:
        return '右上';
      case bottomRight:
        return '右下';
      case topLeft:
      default:
        return '左上';
    }
  }

  /// 非法/未知值回落右上（旧数据、外部改坏偏好都不崩）。
  static String normalize(String? position) =>
      cycle.contains(position) ? position! : topRight;

  /// 点击一次：按 [cycle] 前进一格。
  static String next(String position) {
    final index = cycle.indexOf(normalize(position));
    return cycle[(index + 1) % cycle.length];
  }

  /// 把已落盘的位置表补全为六项完整表；非法值回落到该项默认位置。
  static Map<String, String> resolve(Map<String, String> raw) => {
    for (final entry in defaults.entries)
      entry.key: cycle.contains(raw[entry.key]) ? raw[entry.key]! : entry.value,
  };
}
