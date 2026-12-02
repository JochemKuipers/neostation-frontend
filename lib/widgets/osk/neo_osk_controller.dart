import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// App-wide OSK trigger for NeoStation Game Mode.
///
/// Opens the system [neoos-osk] Wayland overlay via unix-socket CLI. Text is
/// injected into the focused field by the daemon (gamescope IME / uinput) —
/// this controller no longer mutates [TextEditingController] itself.
class NeoOskController extends ChangeNotifier {
  TextEditingController? _target;
  VoidCallback? _onDone;
  var _open = false;

  /// Socket CLI binary (image path). Override with NEOOS_OSK_BIN for lab.
  static String get binary =>
      Platform.environment['NEOOS_OSK_BIN'] ?? '/usr/bin/neoos-osk';

  /// Shell-owned instance — set by [NeoOskShell] so gamepad layers can yield
  /// without a [BuildContext].
  static NeoOskController? instance;

  /// True while the system OSK is open; background navigators should ignore input.
  static bool get isCapturingInput => instance?.isOpen ?? false;

  bool get isOpen => _open;

  TextEditingController? get target => _target;

  /// Opens (or retargets) the system OSK for [controller].
  ///
  /// Pass [brightness] so the overlay matches NeoStation light/dark.
  void attach(
    TextEditingController controller, {
    VoidCallback? onDone,
    Brightness? brightness,
  }) {
    if (identical(_target, controller) && _onDone == onDone && _open) {
      _ipcShow(brightness);
      return;
    }
    _target = controller;
    _onDone = onDone;
    _open = true;
    notifyListeners();
    _ipcShow(brightness);
  }

  /// Opens the system OSK for whatever [EditableText] currently has focus.
  ///
  /// Used by the Game Mode global focus watcher — text is injected via
  /// gamescope IME / uinput into the focused field (no controller required).
  void showForFocus({Brightness? brightness}) {
    if (_open) {
      _ipcShow(brightness);
      return;
    }
    _open = true;
    notifyListeners();
    _ipcShow(brightness);
  }

  /// Hides the board without invoking [onDone].
  void dismiss() {
    if (!_open && _target == null) return;
    _clearOpen();
    _ipcRun(const ['hide']);
  }

  /// Daemon closed itself (pad B / hide) — drop local open state without IPC.
  ///
  /// When [submit] is true (Enter / Start), run the attach-time [onDone] so
  /// firstboot Wi‑Fi / password can advance without relying on KEY_ENTER.
  void syncClosedFromDaemon({bool submit = false}) {
    if (!_open && _target == null) return;
    final cb = submit ? _onDone : null;
    _clearOpen();
    cb?.call();
  }

  void _clearOpen() {
    _target = null;
    _onDone = null;
    _open = false;
    notifyListeners();
  }

  /// Hides the board and runs the attach-time [onDone] callback.
  void done() {
    final cb = _onDone;
    dismiss();
    cb?.call();
  }

  /// Kept for API compatibility; system OSK injects via IME/uinput.
  void insert(String text) {
    if (kDebugMode && text.isNotEmpty) {
      debugPrint('NeoOskController.insert ignored (system OSK): $text');
    }
  }

  /// Kept for API compatibility; system OSK handles backspace.
  void backspace() {}

  static List<String> _showArgs(Brightness? b) {
    if (b == null) return const ['show'];
    return b == Brightness.dark
        ? const ['show', 'dark']
        : const ['show', 'light'];
  }

  /// Daemon socket under $XDG_RUNTIME_DIR (session), not /run/neoos-osk.sock.
  static List<String> _sockArgs() {
    final runtime = Platform.environment['XDG_RUNTIME_DIR'];
    if (runtime == null || runtime.isEmpty) return const [];
    return ['--socket', '$runtime/neoos-osk.sock'];
  }

  /// Prefer `show [theme]`; fall back for older neoos-osk CLIs that reject theme.
  ///
  /// Uses [Process.run] (not detached) so we can read [ProcessResult.exitCode].
  /// Detached + `exitCode` throws and was crashing Game Mode.
  static void _ipcShow(Brightness? brightness) {
    () async {
      try {
        final sock = _sockArgs();
        final first = await Process.run(binary, [
          ...sock,
          ..._showArgs(brightness),
        ]);
        if (first.exitCode == 0) return;
        if (brightness != null) {
          await Process.run(binary, [
            ...sock,
            'set',
            'theme',
            brightness == Brightness.dark ? 'dark' : 'light',
          ]);
        }
        await Process.run(binary, [...sock, 'show']);
      } catch (e) {
        debugPrint('neoos-osk show failed: $e');
      }
    }();
  }

  static void _ipcRun(List<String> args) {
    () async {
      try {
        await Process.run(binary, [..._sockArgs(), ...args]);
      } catch (e) {
        debugPrint('neoos-osk ${args.join(' ')} failed: $e');
      }
    }();
  }

  static NeoOskController of(BuildContext context, {bool listen = true}) {
    final scope = listen
        ? context.dependOnInheritedWidgetOfExactType<NeoOskScope>()
        : context.getInheritedWidgetOfExactType<NeoOskScope>();
    assert(scope != null, 'NeoOskScope not found — mount it above this widget');
    return scope!.notifier!;
  }

  static NeoOskController? maybeOf(BuildContext context, {bool listen = true}) {
    final scope = listen
        ? context.dependOnInheritedWidgetOfExactType<NeoOskScope>()
        : context.getInheritedWidgetOfExactType<NeoOskScope>();
    return scope?.notifier;
  }
}

/// Provides [NeoOskController] to the subtree.
class NeoOskScope extends InheritedNotifier<NeoOskController> {
  const NeoOskScope({
    super.key,
    required NeoOskController controller,
    required super.child,
  }) : super(notifier: controller);
}
