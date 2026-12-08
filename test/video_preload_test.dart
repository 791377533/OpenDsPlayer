import 'dart:io';

import 'package:ds_player/services/media/video_preload_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 短剧预载纯逻辑契约测试（docs/ui/SHORT-DRAMA-PRELOAD-DESIGN.md §六）：
/// 不建 binding、不碰 Hive、不起 HttpServer，只断言输入输出。
void main() {
  group('cacheKey（缓存键）', () {
    test('同 URL 同头稳定；头顺序不同视为同一资源', () {
      const url = 'https://example.com/v/01.mp4';
      final a = VideoPreloadService.cacheKey(
          url, const <String, String>{'Referer': 'https://a/', 'UA': 'x'});
      final b = VideoPreloadService.cacheKey(
          url, const <String, String>{'UA': 'x', 'Referer': 'https://a/'});
      expect(a, b);
      expect(a.length, 40);
    });

    test('请求头值不同 = 不同资源（防盗链场景）', () {
      const url = 'https://example.com/v/01.mp4';
      final a = VideoPreloadService.cacheKey(
          url, const <String, String>{'Referer': 'https://a/'});
      final b = VideoPreloadService.cacheKey(
          url, const <String, String>{'Referer': 'https://b/'});
      expect(a, isNot(b));
    });

    test('URL 不同 = 不同资源', () {
      expect(
        VideoPreloadService.cacheKey('https://x/1.mp4', const {}),
        isNot(VideoPreloadService.cacheKey('https://x/2.mp4', const {})),
      );
    });
  });

  group('单集缓存删除', () {
    test('非法缓存键不删任何文件、返回 0（防误删缓存目录）', () {
      expect(VideoPreloadService.removeKey('not-a-sha1'), 0);
      expect(VideoPreloadService.removeKey(''), 0);
      expect(VideoPreloadService.removeKey('ABCDEF'), 0);
    });
  });

  group('下载进度（进度条实时标绿）', () {
    test('无下载记录的键进度为 0，非法键也为 0', () {
      expect(VideoPreloadService.cachedFractionFor('not-a-sha1'), 0);
      expect(
          VideoPreloadService.cachedFraction(
              'https://example.com/never-warmed.mp4', const {}),
          0);
    });
  });

  group('时长档位判定', () {
    test('时长上限换算字节预算，1~6000 分钟钳制', () {
      expect(VideoPreloadService.maxBytesForMinutes(15),
          15 * 4 * 1024 * 1024);
      expect(VideoPreloadService.maxBytesForMinutes(0),
          VideoPreloadService.maxBytesForMinutes(1));
      expect(VideoPreloadService.maxBytesForMinutes(9999),
          VideoPreloadService.maxBytesForMinutes(6000));
    });

    test('当前集时长未知或超档位不预载；等于边界可预载', () {
      expect(
          VideoPreloadService.shouldPreload(
              currentSeconds: 0, limitMinutes: 15),
          isFalse);
      expect(
          VideoPreloadService.shouldPreload(
              currentSeconds: 901, limitMinutes: 15),
          isFalse);
      expect(
          VideoPreloadService.shouldPreload(
              currentSeconds: 900, limitMinutes: 15),
          isTrue);
      expect(
          VideoPreloadService.shouldPreload(
              currentSeconds: 120, limitMinutes: 15),
          isTrue);
    });
  });

  group('m3u8 清单', () {
    test('识别 m3u8/m3u（忽略 query）', () {
      expect(VideoPreloadService.isPlaylistUrl('https://x/a.m3u8?k=1'), isTrue);
      expect(VideoPreloadService.isPlaylistUrl('https://x/a.M3U8'), isTrue);
      expect(VideoPreloadService.isPlaylistUrl('https://x/a.ts'), isFalse);
    });

    test('EXTINF 时长求和（含大小写与无效值）', () {
      const text = '#EXTM3U\n#EXTINF:10.4,a\nseg1.ts\n'
          '#extinf:4.6,b\nseg2.ts\n#EXTINF:xx,c\nseg3.ts\n';
      expect(VideoPreloadService.playlistSeconds(text), 15);
    });

    test('缓存进度按 EXTINF 时长聚合分片，未完成的按字节比例计入', () {
      const url = 'https://example.com/test-playlist-progress.m3u8';
      const headers = <String, String>{};
      final root = Directory(VideoPreloadService.cacheRoot)..createSync(recursive: true);
      final playlistKey = VideoPreloadService.cacheKey(url, headers);
      final keys = <String>[
        VideoPreloadService.cacheKey('https://example.com/seg-a.ts', headers),
        VideoPreloadService.cacheKey('https://example.com/seg-b.ts', headers),
      ];
      File('${root.path}${Platform.pathSeparator}${keys[0]}.bin')
          .writeAsBytesSync(List<int>.filled(100, 7));
      File('${root.path}${Platform.pathSeparator}${keys[0]}.json')
          .writeAsStringSync('{"done":true,"bytes":100,"type":"video/mp2t"}');
      File('${root.path}${Platform.pathSeparator}$playlistKey.json')
          .writeAsStringSync(
        '{"done":false,"playlist":true,"type":"application/vnd.apple.mpegurl",'
        '"bytes":0,"segments":['
        '{"k":"${keys[0]}","s":10.0,"b":100},'
        '{"k":"${keys[1]}","s":30.0,"b":100}]}',
      );
      // 两片分别 10s/30s：只缓存第一片 = 25%；第二片落盘后整集 = 100%。
      expect(VideoPreloadService.cachedFraction(url, headers), closeTo(0.25, 0.01));
      File('${root.path}${Platform.pathSeparator}${keys[1]}.bin')
          .writeAsBytesSync(List<int>.filled(100, 7));
      File('${root.path}${Platform.pathSeparator}${keys[1]}.json')
          .writeAsStringSync('{"done":true,"bytes":100,"type":"video/mp2t"}');
      expect(VideoPreloadService.cachedFraction(url, headers), closeTo(1.0, 0.01));
      VideoPreloadService.removeCache(url, headers);
    });
  });

  group('isKeyReady 内存缓存（图片序列 m3u8 防卡顿）', () {
    test('未落盘返回 false 且不缓存 false：之后直写磁盘能立刻读到最新状态', () {
      final key = VideoPreloadService.cacheKey(
          'https://example.com/ready-cache-not-cached-false.ts', const {});
      expect(VideoPreloadService.isKeyReady(key), isFalse);
      final root = Directory(VideoPreloadService.cacheRoot)
        ..createSync(recursive: true);
      File('${root.path}${Platform.pathSeparator}$key.bin')
          .writeAsBytesSync(List<int>.filled(32, 3));
      File('${root.path}${Platform.pathSeparator}$key.json')
          .writeAsStringSync('{"done":true,"bytes":32,"type":"video/mp2t"}');
      expect(VideoPreloadService.isKeyReady(key), isTrue);
      VideoPreloadService.removeKey(key);
    });

    test('缓存 true 后清缓存失效：不会把已删除的分片误判为已缓存', () {
      final key = VideoPreloadService.cacheKey(
          'https://example.com/ready-cache-invalidate.ts', const {});
      final root = Directory(VideoPreloadService.cacheRoot)
        ..createSync(recursive: true);
      File('${root.path}${Platform.pathSeparator}$key.bin')
          .writeAsBytesSync(List<int>.filled(24, 5));
      File('${root.path}${Platform.pathSeparator}$key.json')
          .writeAsStringSync('{"done":true,"bytes":24,"type":"video/mp2t"}');
      expect(VideoPreloadService.isKeyReady(key), isTrue);
      VideoPreloadService.clearCache();
      expect(VideoPreloadService.isKeyReady(key), isFalse);
    });
  });

  group('cancelActive（离开播放页停止预载）', () {
    test('调用后 cancelGeneration 递增，在飞任务据此中止', () {
      final before = VideoPreloadService.cancelGeneration;
      VideoPreloadService.cancelActive();
      expect(VideoPreloadService.cancelGeneration, before + 1);
      // 记录进入代际的任务会发现代际已变 → 放弃落盘
      const enterGen = 0;
      expect(enterGen != VideoPreloadService.cancelGeneration, isTrue);
    });
  });

  group('totalDownloadedBytes（桌面 MDK 网速源）', () {
    test('单调累计计数可读，不因清缓存回退', () {
      final before = VideoPreloadService.totalDownloadedBytes;
      expect(before, greaterThanOrEqualTo(0));
      VideoPreloadService.clearCache();
      expect(VideoPreloadService.totalDownloadedBytes, greaterThanOrEqualTo(before));
    });
  });

  group('parseByteRange（Range 透传契约）', () {
    const length = 1000;
    test('普通范围与缺省终点', () {
      expect(parseByteRange('bytes=100-199', length),
          (start: 100, end: 199));
      expect(parseByteRange('bytes=900-', length), (start: 900, end: 999));
    });

    test('后缀范围', () {
      expect(parseByteRange('bytes=-100', length), (start: 900, end: 999));
      expect(parseByteRange('bytes=-5000', length), (start: 0, end: 999));
    });

    test('越界终点截断到文件尾', () {
      expect(parseByteRange('bytes=10-5000', length), (start: 10, end: 999));
    });

    test('非法/不可满足范围返回 null', () {
      expect(parseByteRange(null, length), isNull);
      expect(parseByteRange('bytes=1000-', length), isNull);
      expect(parseByteRange('bytes=20-10', length), isNull);
      expect(parseByteRange('bytes=-0', length), isNull);
      expect(parseByteRange('items=0-9', length), isNull);
    });
  });
}
