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

  test('超时与保活常量合理', () {
    expect(kSeamlessPrimeTimeout.inSeconds, greaterThan(0));
    expect(kSeamlessPreparedTtl, greaterThan(kSeamlessPrimeTimeout));
  });
}
