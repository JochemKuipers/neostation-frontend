import 'package:neostation/utils/game_mode.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() {
    GameMode.enabled = false;
  });

  test('disabled by default', () {
    GameMode.apply(const []);
    expect(GameMode.enabled, isFalse);
  });

  test('--game-mode enables', () {
    final rest = GameMode.apply(const ['--game-mode', 'extra']);
    expect(GameMode.enabled, isTrue);
    expect(rest, ['extra']);
  });

  test('env NEOOS_GAME_MODE enables', () {
    GameMode.apply(const [], envValue: '1');
    expect(GameMode.enabled, isTrue);
  });
}
