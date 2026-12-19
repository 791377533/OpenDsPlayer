/// 历史/收藏页「页内搜索」纯函数（2026-12-18 用户诉求：历史、收藏各加一个
/// 搜索图标，能在本页列表里按片名搜索）。只做关键字匹配，不依赖 Flutter，
/// 便于单元测试。
library;

/// 从条目里取片名（历史/收藏条目均以 vodName 存片名）。
String vodNameOf(dynamic item) =>
    item is Map ? (item['vodName']?.toString() ?? '') : '';

/// 按片名关键字过滤条目（大小写不敏感、空白 trim）。query 为空返回全部。
/// 保留原始 MapEntry 的 key（siteKey:vodId），供上层维持卡片复用 key。
List<MapEntry<String, dynamic>> filterEntriesByQuery(
  List<MapEntry<String, dynamic>> entries,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return entries;
  return entries
      .where((e) => vodNameOf(e.value).toLowerCase().contains(q))
      .toList();
}
