import 'package:ds_player/plugin/player_kernel/kernel_capabilities.dart';
import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/services/player/seamless_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('canPrimeSeamless', () {
    test('三条件全真才预热', () {
      expect(
        canPrimeSeamless(
          seamlessEnabled: true,
          preloadEnabled: true,
          isDirectPlayable: true,
        ),
        isTrue,
      );
    });

    test('开关关闭不预热', () {
      expect(
        canPrimeSeamless(
          seamlessEnabled: false,
          preloadEnabled: true,
          isDirectPlayable: true,
        ),
        isFalse,
      );
    });

    test('预载关闭不预热（ds_player 同款约束）', () {
      expect(
        canPrimeSeamless(
          seamlessEnabled: true,
          preloadEnabled: false,
          isDirectPlayable: true,
        ),
        isFalse,
      );
    });

    test('非直链源不预热', () {
      expect(
        canPrimeSeamless(
          seamlessEnabled: true,
          preloadEnabled: true,
          isDirectPlayable: false,
        ),
        isFalse,
      );
    });
  });

  group('shouldCommitSeamless', () {
    test('内核支持 + 就绪 + key 精确相等才提交', () {
      expect(
        shouldCommitSeamless(
          seamlessSupported: true,
          preparedReady: true,
          preparedKey: '0:5',
          targetKey: '0:5',
        ),
        isTrue,
      );
    });

    test('key 不匹配回落单实例', () {
      expect(
        shouldCommitSeamless(
          seamlessSupported: true,
          preparedReady: true,
          preparedKey: '0:5',
          targetKey: '0:6',
        ),
        isFalse,
      );
    });

    test('未就绪回落单实例', () {
      expect(
        shouldCommitSeamless(
          seamlessSupported: true,
          preparedReady: false,
          preparedKey: '0:5',
          targetKey: '0:5',
        ),
        isFalse,
      );
    });

    test('内核不支持回落单实例', () {
      expect(
        shouldCommitSeamless(
          seamlessSupported: false,
          preparedReady: true,
          preparedKey: '0:5',
          targetKey: '0:5',
        ),
        isFalse,
      );
    });

    test('无 prepared key 回落单实例', () {
      expect(
        shouldCommitSeamless(
          seamlessSupported: true,
          preparedReady: true,
          preparedKey: null,
          targetKey: '0:5',
        ),
        isFalse,
      );
    });
  });

  group('canCommitWithSeek', () {
    test('从头起播可交接', () {
      expect(canCommitWithSeek(0), isTrue);
    });

    test('续播进度可交接（真机日志：续播此前永不命中）', () {
      expect(canCommitWithSeek(90), isTrue);
    });

    test('未知进度(null)不交接', () {
      expect(canCommitWithSeek(null), isFalse);
    });
  });

  group('isSafePrimeUrl', () {
    test('外部直链安全', () {
      expect(isSafePrimeUrl('https://cdn.example.com/a.mp4'), isTrue);
    });

    test('本机字节缓存代理安全', () {
      expect(isSafePrimeUrl('http://127.0.0.1:8080/vp/abc'), isTrue);
    });

    test('本地插件网关直链不安全（会与解析抢连接）', () {
      expect(
        isSafePrimeUrl('http://127.0.0.1:10010/hg.mp4?vid=1'),
        isFalse,
      );
      expect(isSafePrimeUrl('http://localhost:9999/hg.mp4'), isFalse);
    });
  });

  group('shouldPrimeCachedNext', () {
    test('下一集已缓存仍要预热（只命中一次的根修）', () {
      expect(
        shouldPrimeCachedNext(isNextEpisode: true, hasResult: true),
        isTrue,
      );
    });

    test('非下一集不预热', () {
      expect(
        shouldPrimeCachedNext(isNextEpisode: false, hasResult: true),
        isFalse,
      );
    });

    test('没有解析结果不预热', () {
      expect(
        shouldPrimeCachedNext(isNextEpisode: true, hasResult: false),
        isFalse,
      );
    });
  });

  group('canReuseStandby', () {
    const key = '0:20';
    const source = 'http://127.0.0.1:8080/vp/abc';

    test('同集同源就绪可复用（队列重复触发零开销）', () {
      expect(
        canReuseStandby(
          ready: true,
          standbyKey: key,
          standbySource: source,
          key: key,
          source: source,
        ),
        isTrue,
      );
    });

    test('未就绪不可复用', () {
      expect(
        canReuseStandby(
          ready: false,
          standbyKey: key,
          standbySource: source,
          key: key,
          source: source,
        ),
        isFalse,
      );
    });

    test('换集不可复用', () {
      expect(
        canReuseStandby(
          ready: true,
          standbyKey: key,
          standbySource: source,
          key: '0:21',
          source: source,
        ),
        isFalse,
      );
    });

    test('同集但缓存落地后 URL 变化必须重预热', () {
      expect(
        canReuseStandby(
          ready: true,
          standbyKey: key,
          standbySource: 'http://127.0.0.1:10010/hg.mp4?vid=1',
          key: key,
          source: source,
        ),
        isFalse,
      );
    });
  });

  group('shouldReprimeAfterSwitch', () {
    test('三条件全真才重建预热', () {
      expect(
        shouldReprimeAfterSwitch(
          seamlessSupported: true,
          seamlessEnabled: true,
          preloadEnabled: true,
        ),
        isTrue,
      );
    });

    test('内核不支持不重建', () {
      expect(
        shouldReprimeAfterSwitch(
          seamlessSupported: false,
          seamlessEnabled: true,
          preloadEnabled: true,
        ),
        isFalse,
      );
    });

    test('开关关闭不重建', () {
      expect(
        shouldReprimeAfterSwitch(
          seamlessSupported: true,
          seamlessEnabled: false,
          preloadEnabled: true,
        ),
        isFalse,
      );
    });
  });

  group('kernelSupportsSeamless（MDK 能力矩阵）', () {
    test('MPV 全平台支持双实例', () {
      expect(kernelSupportsSeamless(KernelId.mpv, isWindows: true), isTrue);
      expect(kernelSupportsSeamless(KernelId.mpv, isWindows: false), isTrue);
    });

    test('Windows 的 exo 通道即 MDK，支持第二播放器预热', () {
      expect(kernelSupportsSeamless(KernelId.exo, isWindows: true), isTrue);
    });

    test('Android 官方 Exo 与 IJK 不支持，回落单实例过桥帧', () {
      expect(kernelSupportsSeamless(KernelId.exo, isWindows: false), isFalse);
      expect(kernelSupportsSeamless(KernelId.ijk, isWindows: true), isFalse);
    });

    test('能力位默认关闭，显式声明才开启', () {
      expect(const KernelCapabilities().seamless, isFalse);
      expect(const KernelCapabilities(seamless: true).seamless, isTrue);
    });
  });

  test('超时与保活常量合理', () {
    expect(kSeamlessPrimeTimeout.inSeconds, greaterThan(0));
    expect(kSeamlessPreparedTtl, greaterThan(kSeamlessPrimeTimeout));
  });
}
