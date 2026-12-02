import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:neostation/services/game_service.dart'
    show GamepadNavigationManager;
import 'package:neostation/utils/game_mode.dart';
import 'package:neostation/widgets/osk/neo_osk_controller.dart';

/// Shell chrome: yields gamepad to system [neoos-osk] while it is open.
///
/// In Game Mode, also watches [FocusManager] so **any** focused [EditableText]
/// (plain [TextField] / [TextFormField]) opens the system OSK.
class NeoOskHost extends StatefulWidget {
  const NeoOskHost({super.key, required this.child});

  final Widget child;

  @override
  State<NeoOskHost> createState() => _NeoOskHostState();
}

class _NeoOskHostState extends State<NeoOskHost> {
  static const _layerId = 'neo_osk';

  bool _layerPushed = false;
  NeoOskController? _controller;
  Timer? _daemonPoll;
  var _listeningFocus = false;
  DateTime? _openedAt;
  var _falseVisibleStreak = 0;
  FocusNode? _heldEditableFocus;
  var _restoringFocus = false;

  @override
  void initState() {
    super.initState();
    if (GameMode.enabled) {
      FocusManager.instance.addListener(_onFocusChange);
      _listeningFocus = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _onFocusChange());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = NeoOskController.of(context);
    if (!identical(ctrl, _controller)) {
      _controller?.removeListener(_onController);
      _controller = ctrl;
      _controller!.addListener(_onController);
      _syncLayer();
    }
  }

  @override
  void dispose() {
    if (_listeningFocus) {
      FocusManager.instance.removeListener(_onFocusChange);
      _listeningFocus = false;
    }
    _stopDaemonPoll();
    _controller?.removeListener(_onController);
    _tearDownLayer();
    super.dispose();
  }

  void _onController() {
    if (!mounted) return;
    _syncLayer();
  }

  /// Any editable focus in Game Mode → show system OSK.
  ///
  /// Do **not** dismiss on focus loss: when neoos-osk maps, Flutter often
  /// unfocuses the field. Auto-dismiss flashed the board; instead we hold the
  /// [FocusNode] so uinput keystrokes still reach [EditableText]. Hide is pad B
  /// / daemon [syncClosedFromDaemon] only.
  void _onFocusChange() {
    if (!mounted || !GameMode.enabled || _restoringFocus) return;
    final ctrl = _controller ?? NeoOskController.instance;
    if (ctrl == null) return;

    if (_isEditableFocused()) {
      _heldEditableFocus = FocusManager.instance.primaryFocus;
      ctrl.showForFocus(brightness: Theme.of(context).brightness);
      return;
    }

    // Keep the field focused while the board is up (uinput → EditableText).
    final held = _heldEditableFocus;
    if (ctrl.isOpen && held != null && held.canRequestFocus && !held.hasFocus) {
      _restoringFocus = true;
      held.requestFocus();
      _restoringFocus = false;
    }
  }

  static bool _isEditableFocused() {
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _syncLayer() {
    final open = _controller?.isOpen ?? false;
    if (open && !_layerPushed) {
      // Modal empty layer so underlying navigators stop consuming pad while
      // neoos-osk holds the evdev grab. Pad events themselves go to the daemon.
      GamepadNavigationManager.pushLayer(
        _layerId,
        modal: true,
        onActivate: () {},
        onDeactivate: () {},
      );
      _layerPushed = true;
      _openedAt = DateTime.now();
      _falseVisibleStreak = 0;
      _startDaemonPoll();
    } else if (!open && _layerPushed) {
      _stopDaemonPoll();
      GamepadNavigationManager.popLayer(_layerId);
      _layerPushed = false;
      _openedAt = null;
      _falseVisibleStreak = 0;
      _heldEditableFocus = null;
    }
  }

  /// Pad B (and other daemon-side hides) never call Flutter dismiss — poll
  /// status so we drop the modal layer and restore firstboot/gamepad nav.
  void _startDaemonPoll() {
    _daemonPoll?.cancel();
    _daemonPoll = Timer.periodic(const Duration(milliseconds: 250), (_) {
      unawaited(_pollDaemonVisible());
    });
  }

  void _stopDaemonPoll() {
    _daemonPoll?.cancel();
    _daemonPoll = null;
  }

  Future<void> _pollDaemonVisible() async {
    if (!(_controller?.isOpen ?? false)) return;
    // show IPC + layer-shell map can lag; don't treat early visible=false as hide.
    final openedAt = _openedAt;
    if (openedAt != null &&
        DateTime.now().difference(openedAt) <
            const Duration(milliseconds: 800)) {
      return;
    }
    try {
      final result = await Process.run(NeoOskController.binary, const [
        'status',
      ]);
      if (result.exitCode != 0) return;
      final out = '${result.stdout}';
      if (out.contains('visible=false')) {
        _falseVisibleStreak++;
        // Require two consecutive polls so a transient status can't tear down.
        if (_falseVisibleStreak >= 2) {
          _falseVisibleStreak = 0;
          // Enter/Start sets close=enter so firstboot onDone can submit.
          final submit = out.contains('close=enter');
          _controller?.syncClosedFromDaemon(submit: submit);
        }
      } else {
        _falseVisibleStreak = 0;
      }
    } catch (_) {
      // Daemon down / sock missing — leave local state; next show will refresh.
    }
  }

  void _tearDownLayer() {
    _stopDaemonPoll();
    if (_layerPushed) {
      GamepadNavigationManager.popLayer(_layerId);
      _layerPushed = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
