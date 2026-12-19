// 历史/收藏页「页内搜索」纯函数：按片名关键字过滤。
import 'package:ds_player/pages/common/list_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const entries = <MapEntry<String, dynamic>>[
    MapEntry('a:1', {'vodName': '凡人修仙传'}),
    MapEntry('b:2', {'vodName': '完美的世界 Season 2'}),
    MapEntry('c:3', {'vodName': '仙逆'}),
    MapEntry('d:4', {'vodName': "Xi'an 传奇"}),
  ];

  group('filterEntriesByQuery', () {
    test('空关键字返回全部（保持顺序）', () {
      expect(filterEntriesByQuery(entries, ''), entries);
      expect(filterEntriesByQuery(entries, '   '), entries);
    });

    test('按片名子串匹配，大小写不敏感', () {
      final r = filterEntriesByQuery(entries, '仙');
      expect(r.map((e) => e.key), ['a:1', 'c:3']);
      final r2 = filterEntriesByQuery(entries, 'SEASON');
      expect(r2.map((e) => e.key), ['b:2']);
      final r3 = filterEntriesByQuery(entries, '传奇');
      expect(r3.map((e) => e.key), ['d:4']);
    });

    test('无匹配返回空，保留 MapEntry key', () {
      expect(filterEntriesByQuery(entries, '不存在的剧'), isEmpty);
      final r = filterEntriesByQuery(entries, '仙逆');
      expect(r.single.key, 'c:3');
      expect(r.single.value['vodName'], '仙逆');
    });

    test('坏值不崩：非 Map 条目按空片名处理', () {
      const mixed = <MapEntry<String, dynamic>>[
        MapEntry('x', 'not a map'),
        MapEntry('y', {'vodName': '仙逆'}),
      ];
      expect(filterEntriesByQuery(mixed, '仙').map((e) => e.key), ['y']);
    });

    test('vodNameOf 容错', () {
      expect(vodNameOf({'vodName': 'abc'}), 'abc');
      expect(vodNameOf({'vodName': null}), '');
      expect(vodNameOf('x'), '');
    });
  });
}
