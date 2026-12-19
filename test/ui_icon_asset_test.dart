// UiIcon 资源可用性：三个核心彩色图标必须能被 Flutter asset bundle 加载，
// 防止 pubspec 漏声明导致真机白图（单测环境用 DefaultAssetBundle 解析）。
import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('核心 1.3.4 彩色图标资源存在于 asset bundle', (tester) async {
    for (final name in ['favorite', 'history', 'language']) {
      final data = await rootBundle.load('$kUiIconAssetPrefix$name.png');
      expect(data.lengthInBytes, greaterThan(0), reason: '$name 图标为空');
    }
  });

  testWidgets('1.36 新增图标（本版用到）资源存在于 asset bundle', (tester) async {
    // 搜索/历史/收藏/点播页本版实际引用的新图标，防止 pubspec 漏打包白图。
    for (final name in [
      'filter', 'sort', 'view_list', 'search', 'delete', 'close',
      'grid_view', 'push', 'bolt',
    ]) {
      final data = await rootBundle.load('$kUiIconAssetPrefix$name.png');
      expect(data.lengthInBytes, greaterThan(0), reason: '$name 图标为空');
    }
  });
}
