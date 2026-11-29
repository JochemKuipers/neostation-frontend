import 'package:material_ui/material_ui.dart';
import 'package:neostation/services/game_service.dart' show GamepadNavigationManager;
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
    } else if (!open && _layerPushed) {
      GamepadNavigationManager.popLayer(_layerId);
      _layerPushed = false;
    }
  }

  void _tearDownLayer() {
    if (_layerPushed) {
      GamepadNavigationManager.popLayer(_layerId);
      _layerPushed = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
