import 'dart:io' show Platform;

/// NeoOS / gamescope Game Mode flag parsed from CLI.
///
/// When enabled, NeoStation runs as the embedded gamescope client
/// (`neostation --game-mode`) rather than a normal desktop window.
class GameMode {
  GameMode._();

  static bool enabled = false;

  /// ADR 0011 W0 lab path: GTK Wayland on `gamescope-0` (see `/usr/bin/neostation`).
  static bool get shellWayland {
    final v = Platform.environment['NEOOS_SHELL_WAYLAND'];
    if (v == '1' || v == 'true') return true;
    return Platform.environment['GDK_BACKEND'] == 'wayland';
  }

  /// Parse argv and optional env. Returns remaining args (unused today).
  static List<String> apply(List<String> args, {String? envValue}) {
    final rest = <String>[];
    var on = envValue == '1' || envValue == 'true';
    for (final a in args) {
      if (a == '--game-mode') {
        on = true;
      } else {
        rest.add(a);
      }
    }
    enabled = on;
    return rest;
  }
}
