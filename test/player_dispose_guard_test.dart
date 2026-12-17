import 'package:ds_player/services/player/player_dispose_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isClosedStreamRace', () {
    test('识别 media_kit close 竞态的 StateError', () {
      expect(
        PlayerDisposeGuard.isClosedStreamRace(
          StateError('Bad state: Cannot add event after closing'),
        ),
        isTrue,
      );
    });

    test('识别复数写法', () {
      expect(
        PlayerDisposeGuard.isClosedStreamRace(
          StateError('Bad state: Cannot add events after closing'),
        ),
        isTrue,
      );
    });

    test('普通异常不误吞', () {
      expect(PlayerDisposeGuard.isClosedStreamRace(Exception('boom')), isFalse);
      expect(
        PlayerDisposeGuard.isClosedStreamRace(StateError('some other bad state')),
        isFalse,
      );
    });
  });
}
