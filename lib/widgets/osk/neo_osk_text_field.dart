import 'package:material_ui/material_ui.dart';
import 'package:neostation/widgets/osk/neo_osk_controller.dart';

/// [TextField] that opens the shell [NeoOsk] on focus / tap.
class NeoOskTextField extends StatefulWidget {
  const NeoOskTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.decoration,
    this.obscureText = false,
    this.style,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
    this.enabled = true,
    this.autofocus = false,
    this.autocorrect = false,
    this.enableSuggestions = false,
    this.textCapitalization = TextCapitalization.none,
    this.keyboardType,
    this.readOnly,
    this.onTap,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final InputDecoration? decoration;
  final bool obscureText;
  final TextStyle? style;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onEditingComplete;
  final VoidCallback? onTap;
  final bool enabled;
  final bool autofocus;
  final bool autocorrect;
  final bool enableSuggestions;
  final TextCapitalization textCapitalization;
  final TextInputType? keyboardType;

  /// When null, field stays editable so a hardware keyboard still works.
  final bool? readOnly;

  @override
  State<NeoOskTextField> createState() => _NeoOskTextFieldState();
}

class _NeoOskTextFieldState extends State<NeoOskTextField> {
  late TextEditingController _controller;
  late FocusNode _focusNode;
  var _ownsController = false;
  var _ownsFocus = false;
  NeoOskController? _osk;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? TextEditingController();
    _ownsFocus = widget.focusNode == null;
    _focusNode = widget.focusNode ?? FocusNode();
    _focusNode.addListener(_onFocus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _osk = NeoOskController.maybeOf(context);
  }

  @override
  void didUpdateWidget(NeoOskTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      if (_ownsController) _controller.dispose();
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? TextEditingController();
    }
    if (widget.focusNode != oldWidget.focusNode) {
      _focusNode.removeListener(_onFocus);
      if (_ownsFocus) _focusNode.dispose();
      _ownsFocus = widget.focusNode == null;
      _focusNode = widget.focusNode ?? FocusNode();
      _focusNode.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocus);
    if (_osk != null && identical(_osk!.target, _controller)) {
      _osk!.dismiss();
    }
    if (_ownsFocus) _focusNode.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!_focusNode.hasFocus) return;
    _openOsk();
  }

  void _openOsk() {
    final osk = _osk ?? NeoOskController.maybeOf(context, listen: false);
    if (osk == null) return;
    osk.attach(
      _controller,
      brightness: Theme.of(context).brightness,
      onDone: () {
        _focusNode.unfocus();
        widget.onEditingComplete?.call();
        if (widget.onSubmitted != null) {
          widget.onSubmitted!(_controller.text);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focusNode,
      decoration: widget.decoration,
      obscureText: widget.obscureText,
      style: widget.style,
      textInputAction: widget.textInputAction,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      onEditingComplete: widget.onEditingComplete,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      autocorrect: widget.autocorrect,
      enableSuggestions: widget.enableSuggestions,
      textCapitalization: widget.textCapitalization,
      keyboardType: widget.keyboardType,
      readOnly: widget.readOnly ?? false,
      showCursor: true,
      onTap: () {
        widget.onTap?.call();
        _openOsk();
      },
    );
  }
}
