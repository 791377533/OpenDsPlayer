// UiIcon 资源可用性：三个核心彩色图标必须能被 Flutter asset bundle 加载，
// 防止 pubspec 漏声明导致真机白图（单测环境用 DefaultAssetBundle 解析）。
import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('收藏/历史/源 三个 1.3.4 彩色图标资源存在于 asset bundle', (tester) async {
    for (final name in ['favorite', 'history', 'language']) {
      final data = await rootBundle.load('$kUiIconAssetPrefix$name.png');
      expect(data.lengthInBytes, greaterThan(0), reason: '$name 图标为空');
    }
  });
}
