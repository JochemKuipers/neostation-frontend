import 'package:material_ui/material_ui.dart';
import 'package:neostation/widgets/osk/neo_osk_controller.dart';
import 'package:neostation/widgets/osk/neo_osk_host.dart';

/// Owns [NeoOskController] and mounts [NeoOskHost] around [child].
///
/// Place once in [MaterialApp.builder] so every route can open the OSK.
class NeoOskShell extends StatefulWidget {
  const NeoOskShell({super.key, required this.child});

  final Widget child;

  @override
  State<NeoOskShell> createState() => _NeoOskShellState();
}

class _NeoOskShellState extends State<NeoOskShell> {
  final NeoOskController _controller = NeoOskController();

  @override
  void initState() {
    super.initState();
    NeoOskController.instance = _controller;
  }

  @override
  void dispose() {
    if (identical(NeoOskController.instance, _controller)) {
      NeoOskController.instance = null;
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NeoOskScope(
      controller: _controller,
      child: NeoOskHost(child: widget.child),
    );
  }
}
