// 详情页 EpisodeBoard「123 跳集」回归锁（2026-12-08 手机实锤）：
// 输入 9 点定位必须翻到 1-50 分组；随后连播/缓存 ticker 改变 currentIndex
// 时，手动跳集目标仍要钉住，不能被拉回播放集所在分组。
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/detail/episode_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);
  setUp(() => resetBoxes(['setting']));

  testWidgets('详情页 123 跳集：第 4199 集输入 9 后应显示 1-50 分组', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final eps = List<T4Episode>.generate(
      4199,
      (i) => T4Episode(name: '${i + 1}', url: 'u$i'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: EpisodeBoard(
              episodes: eps,
              currentIndex: 4198,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('4151'), findsOneWidget, reason: '初始应在末组');

    await tester.tap(find.text('123'));
    await tester.pumpAndSettle();
    expect(find.text('跳转到集数'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '9');
    await tester.tap(find.widgetWithText(FilledButton, '定位'));
    await tester.pumpAndSettle();

    expect(find.text('跳转到集数'), findsNothing, reason: '弹窗应关闭');
    expect(find.text('9'), findsOneWidget, reason: '应翻到第 1-50 分组');
    expect(find.text('4151'), findsNothing, reason: '不应还停在末组');
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页 123 跳集后播放集变化，不应把目标分组冲掉', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final eps = List<T4Episode>.generate(
      4199,
      (i) => T4Episode(name: '${i + 1}', url: 'u$i'),
    );
    late StateSetter hostSetState;
    var hostIndex = 4198;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return SizedBox(
                height: 600,
                child: EpisodeBoard(
                  episodes: eps,
                  currentIndex: hostIndex,
                  onSelected: (_) {},
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('123'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '9');
    await tester.tap(find.widgetWithText(FilledButton, '定位'));
    await tester.pumpAndSettle();
    expect(find.text('9'), findsOneWidget, reason: '跳转先生效应');

    // 模拟连播/缓存 ticker 引起的播放集变化：手动跳集目标必须保持。
    hostSetState(() => hostIndex = 100);
    await tester.pumpAndSettle();
    expect(find.text('9'), findsOneWidget, reason: '播放集变化不应冲掉手动跳集');
    expect(find.text('101'), findsNothing, reason: '不应跳回播放集所在组');
  });

  testWidgets('详情页列表对象刷新但内容不变，不应解除跳集钉住', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final eps = List<T4Episode>.generate(
      4199,
      (i) => T4Episode(name: '${i + 1}', url: 'u$i'),
    );
    late StateSetter hostSetState;
    var hostEps = eps;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return SizedBox(
                height: 600,
                child: EpisodeBoard(
                  episodes: hostEps,
                  currentIndex: 4198,
                  onSelected: (_) {},
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('123'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '9');
    await tester.tap(find.widgetWithText(FilledButton, '定位'));
    await tester.pumpAndSettle();
    expect(find.text('9'), findsOneWidget, reason: '跳转先生效应');

    // 详情页 Rx 刷新常会生成等量同内容的新列表对象，不应视为换线路。
    hostSetState(() => hostEps = List<T4Episode>.of(eps));
    await tester.pumpAndSettle();
    expect(find.text('9'), findsOneWidget, reason: '列表对象刷新不应解钉');
    expect(find.text('4151'), findsNothing, reason: '不应跳回播放集所在组');
  });

  testWidgets('123 弹窗期间详情页被销毁重建，跳集仍应生效', (tester) async {
    // 手机输入集数时键盘弹起 → 竖屏 LayoutBuilder 高度跌破 320 → 布局分支
    // 切换 → EpisodeBoard dispose 重建。弹窗 await 回来时旧 State 已失效，
    // 必须靠跨 State 信号让新 State 完成跳集（2026-12-08 真机根因）。
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final eps = List<T4Episode>.generate(
      4199,
      (i) => T4Episode(name: '${i + 1}', url: 'u$i'),
    );
    late StateSetter hostSetState;
    var showBoard = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return showBoard
                  ? SizedBox(
                      height: 600,
                      child: EpisodeBoard(
                        episodes: eps,
                        currentIndex: 4198,
                        onSelected: (_) {},
                      ),
                    )
                  : const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('4151'), findsOneWidget, reason: '初始应在末组');

    await tester.tap(find.text('123'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '9');

    // 模拟键盘弹起导致的布局分支切换：EpisodeBoard 被 dispose 再重建
    hostSetState(() => showBoard = false);
    await tester.pumpAndSettle();
    hostSetState(() => showBoard = true);
    await tester.pumpAndSettle();
    expect(find.text('4151'), findsOneWidget, reason: '新 State 应重建在末组');

    await tester.tap(find.widgetWithText(FilledButton, '定位'));
    await tester.pumpAndSettle();

    expect(find.text('跳转到集数'), findsNothing, reason: '弹窗应关闭');
    expect(find.text('9'), findsOneWidget, reason: '重建后的新 State 应完成跳集');
    expect(find.text('4151'), findsNothing, reason: '不应还停在末组');
    expect(tester.takeException(), isNull);
  });
}
