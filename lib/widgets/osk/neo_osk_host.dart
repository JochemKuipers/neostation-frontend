import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:neostation/services/game_service.dart'
    show GamepadNavigationManager;
import 'package:neostation/widgets/osk/neo_osk_controller.dart';

/// Shell chrome: yields gamepad to system [neoos-osk] while it is open.
///
/// The Flutter in-process board is retired — pods live in the Wayland overlay.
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
    _stopDaemonPoll();
    _controller?.removeListener(_onController);
    _tearDownLayer();
    super.dispose();
  }

  void _onController() {
    if (!mounted) return;
    _syncLayer();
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
      _startDaemonPoll();
    } else if (!open && _layerPushed) {
      _stopDaemonPoll();
      GamepadNavigationManager.popLayer(_layerId);
      _layerPushed = false;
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
    try {
      final result = await Process.run(NeoOskController.binary, const [
        'status',
      ]);
      if (result.exitCode != 0) return;
      final out = '${result.stdout}';
      if (out.contains('visible=false')) {
        _controller?.syncClosedFromDaemon();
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
