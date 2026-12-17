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

  test('超时与保活常量合理', () {
    expect(kSeamlessPrimeTimeout.inSeconds, greaterThan(0));
    expect(kSeamlessPreparedTtl, greaterThan(kSeamlessPrimeTimeout));
  });
}