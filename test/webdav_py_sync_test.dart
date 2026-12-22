// WebDAV 云同步三项守卫（2026-12-22）：
// ① 手机长按收藏页云同步弹配置窗（IconButton 原生 onLongPress，不再用外层
//   GestureDetector 包 IconButton——手机手势竞技场会被内层 InkWell 抢走）；
// ② Python 爬虫源页顶栏 4 个按钮换 1.3.9 UiIcon + 前面加云同步；
// ③ py 源同步复用收藏页三路合并逻辑，但独立远端文件与水位、不动收藏/历史。
// 纯逻辑 + 源码断言，不依赖渲染 / 网络。
import 'dart:io';

import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:ds_player/services/webdav_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late String favSrc;
  late String pySrc;
  late String svcSrc;
  late String dialogSrc;

  setUpAll(() {
    String read(String path) =>
        File(path).readAsStringSync().replaceAll('\r\n', '\n');
    favSrc = read('lib/pages/favorite/favorite_page.dart');
    pySrc = read('lib/pages/plugins/py_sources_page.dart');
    svcSrc = read('lib/services/webdav_sync_service.dart');
    dialogSrc = read('lib/pages/common/webdav_config_dialog.dart');
  });

  group('① 收藏页云同步长按修复', () {
    test('长按走 IconButton 原生 onLongPress，无外层 GestureDetector', () {
      expect(
        favSrc,
        contains('onLongPress: () => unawaited(_showWebDavConfig())'),
      );
      // 长按按钮区域不得再出现 GestureDetector(onLongPress
      final codeLines = favSrc
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(
        codeLines,
        isNot(contains('GestureDetector(')),
        reason: '外层 GestureDetector 在手机触控下会被 IconButton 的 InkWell 抢走手势',
      );
    });

    test('云同步图标换 1.3.9 UiIcon(cloud)', () {
      expect(favSrc, contains(RegExp(r"UiIcon\(\s*'cloud'")));
      expect(isUiIconName('cloud'), isTrue);
    });

    test('收藏页与 py 源页共用同一 WebDAV 配置弹窗', () {
      expect(favSrc, contains('showWebDavConfigDialog('));
      expect(pySrc, contains('showWebDavConfigDialog('));
      expect(
        dialogSrc,
        contains('Future<WebDavConfigResult?> showWebDavConfigDialog'),
      );
    });
  });

  group('② Python 爬虫源页顶栏 1.3.9 图标', () {
    test('五个图标名全部在 1.3.9 白名单内（资源存在）', () {
      for (final name in kPySourcesHeaderUiIcons) {
        expect(isUiIconName(name), isTrue, reason: '$name 应有对应的图标资源');
        expect(
          File('assets/images/ui_icons/$name.png').existsSync(),
          isTrue,
          reason: '$name.png 应存在',
        );
      }
      expect(
        kPySourcesHeaderUiIcons,
        orderedEquals(['cloud', 'tune', 'refresh', 'import', 'checklist']),
      );
    });

    test('顶栏 5 个入口按「云同步在前、四按钮在后」排列且均有 UiIcon', () {
      final build = pySrc.substring(pySrc.indexOf('@override\n  Widget build'));
      final actions = build.substring(
        build.indexOf('actions: ['),
        build.indexOf('bottom: TabBar('),
      );
      final positions = <String, int>{};
      for (final name in kPySourcesHeaderUiIcons) {
        final p = actions.indexOf("'$name'");
        expect(p, greaterThan(-1), reason: '顶栏应包含 UiIcon $name');
        positions[name] = p;
      }
      expect(
        positions['cloud'],
        lessThan(positions['tune']!),
        reason: '云同步应插在原四个按钮前面',
      );
      expect(positions['tune'], lessThan(positions['refresh']!));
      expect(positions['refresh'], lessThan(positions['import']!));
      expect(positions['import'], lessThan(positions['checklist']!));
      expect(
        RegExp(r"UiIcon\(", multiLine: true).allMatches(actions).length,
        kPySourcesHeaderUiIcons.length,
      );
    });

    test('py 源页云同步同样用 IconButton 原生 onLongPress', () {
      expect(
        pySrc,
        contains('onLongPress: () => unawaited(_showPyWebDavConfig())'),
      );
      expect(pySrc, contains('() => unawaited(_doPySync())'));
    });

    test('1.3.9 白名单与磁盘 130 个图标一一对应', () {
      final onDisk = Directory('assets/images/ui_icons')
          .listSync()
          .whereType<File>()
          .map(
            (f) => f.uri.pathSegments.last.replaceFirst(RegExp(r'\.png$'), ''),
          )
          .toSet();
      expect(onDisk.length, 130);
      final known = <String>{};
      // 通过 isUiIconName 反向校验：清单里的名字 + 1.3.9 新增 7 个
      for (final name in [
        ...kPySourcesHeaderUiIcons,
        ...kVodHeaderUiIcons,
        'animation',
        'collection',
        'game',
        'headphones',
        'js',
        'php',
        'python',
        'favorite',
        'history',
        'language',
      ]) {
        expect(onDisk.contains(name), isTrue, reason: '磁盘缺 $name.png');
        expect(isUiIconName(name), isTrue, reason: '白名单缺 $name');
        known.add(name);
      }
      expect(known.length, 19);
    });
  });

  group('③ py 源 WebDAV 独立同步', () {
    test('独立远端路径与水位，与收藏快照分开', () {
      expect(PyWebDavSyncService.defaultPath, 'dsplayer/py_sources.json');
      expect(WebDavSyncService.defaultPath, 'dsplayer/favorites.json');
      for (final key in [
        'webdavPyPath',
        'webdavPyAutoSync',
        'webdavPyBaseSnapshot',
        'webdavPyLastSyncAt',
      ]) {
        expect(svcSrc, contains('Pref.$key'), reason: '服务应读写独立 Pref $key');
      }
      expect(svcSrc, contains('Pref.webdavPyBaseSnapshot = '));
      expect(svcSrc, contains('Pref.webdavLastSyncAt = '), reason: '收藏水位仍独立维护');
    });

    test('只同步本地 py 源，不触碰收藏/历史服务', () {
      expect(svcSrc, contains('PySourceStore.localDirPath'));
      expect(
        svcSrc,
        contains('SiteController.to.syncPyLocalSources(force: true)'),
      );
      final pyClass = svcSrc.substring(
        svcSrc.indexOf('class PyWebDavSyncService'),
      );
      expect(pyClass, isNot(contains('FavoriteService.to.replaceAll')));
      expect(pyClass, isNot(contains('HistoryService.to.replaceAll')));
    });

    test('三路合并复用同一套纯函数', () {
      expect(svcSrc, contains('_merge(base, local, remote)'));
      expect(svcSrc, contains('_normalize(decoded[\'sources\'])'));
      // 公共弹窗 + 公共 clearConfig 一并清理两端水位
      expect(svcSrc, contains('Pref.webdavPyBaseSnapshot = \'\''));
      expect(svcSrc, contains('Pref.webdavLastSyncAt = 0'));
    });

    test('同步结果文案明确指向 py 源', () {
      const r = PyWebDavSyncResult(
        pulled: 2,
        dropped: 1,
        pushed: 3,
        total: 5,
        remoteCreated: false,
      );
      expect(r.summary, contains('拉取 py 源 2 个'));
      expect(r.summary, contains('移除 py 源 1 个'));
      expect(r.summary, contains('上传 py 源 3 个'));
    });
  });
}

Matcher hasNoMatch(String src) => _NoMatch(src);

class _NoMatch extends Matcher {
  const _NoMatch(this.pattern);
  final Pattern pattern;
  @override
  bool matches(Object? item, Map matchState) =>
      pattern.allMatches(item as String).isEmpty;
  @override
  Description describe(Description description) =>
      description.add('不匹配 $pattern');
}
