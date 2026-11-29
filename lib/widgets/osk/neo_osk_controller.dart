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
      _ipc(_showCmd(brightness));
      return;
    }
    _target = controller;
    _onDone = onDone;
    _open = true;
    notifyListeners();
    _ipc(_showCmd(brightness));
  }

  /// Hides the board without invoking [onDone].
  void dismiss() {
    if (!_open && _target == null) return;
    _target = null;
    _onDone = null;
    _open = false;
    notifyListeners();
    _ipc('hide');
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

  static String _showCmd(Brightness? b) {
    if (b == null) return 'show';
    return b == Brightness.dark ? 'show dark' : 'show light';
  }

  static void _ipc(String cmd) {
    try {
      Process.start(binary, cmd.split(' '), mode: ProcessStartMode.detached);
    } catch (e) {
      debugPrint('neoos-osk $cmd failed: $e');
    }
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
