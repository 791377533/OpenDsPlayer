import 'dart:async';

import 'package:media_kit/media_kit.dart';

/// 播放器实例安全释放（双实例无缝换集引入的高频 dispose 竞态治理）。
///
/// 背景：media_kit 的 `Player.dispose()` 会把内部所有事件 StreamController
/// close 掉；但 native 事件循环在「网络错误风暴」（真机日志：ffmpeg -138、
/// Failed to open）中仍会往已 close 的 errorController.add() → 抛
/// `Bad state: Cannot add event after closing`，逃逸到 Zone 变成未捕获崩溃
///（2026-12-17 Windows 真机实证）。双实例方案让 dispose 频率大增
///（切集不匹配、TTL 到期、prepare 失败、切内核都释放），把该竞态放大到必现。
///
/// 收敛到一个守卫：
///  1. 幂等——同一 Player 只 dispose 一次（Set 记 identity），杜绝重复释放；
///  2. 延迟一个 event loop tick——让本帧仍在飞的错误回调先落地，再 close；
///  3. 吞掉已知的 close 竞态 StateError——这类错误是 media_kit 内部事件
///     循环的良性尾声，绝不能让它炸掉整个 App；其它异常原样抛出不掩盖。
abstract final class PlayerDisposeGuard {
  static final Set<Player> _disposing = Set<Player>.identity();

  /// 字符串判定：是否是可安全忽略的「向已关闭事件流写入」竞态。
  /// 单独成纯函数便于单测锁定口径，避免误吞真实错误。
  static bool isClosedStreamRace(Object e) {
    final s = e.toString();
    return s.contains('Cannot add event after closing') ||
        s.contains('Cannot add events after closing');
  }

  /// 安全释放：幂等 + 延迟一拍 + 吞掉 close 竞态。调用方不必 await。
  static void dispose(Player? player) {
    if (player == null) return;
    if (!_disposing.add(player)) return;
    // 延迟到下一个事件循环：让正在投递的 error/log 回调先完成，
    // 此时 close controller 就不会再撞上 in-flight 的 add()。
    unawaited(Future<void>.microtask(() async {
      try {
        await player.dispose();
      } catch (e) {
        if (!isClosedStreamRace(e)) rethrow;
      } finally {
        _disposing.remove(player);
      }
    }));
  }
}
