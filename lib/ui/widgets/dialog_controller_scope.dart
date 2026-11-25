import 'package:material_ui/material_ui.dart';

/// Builder callback for [DialogControllerScope], supplying the owned
/// [TextEditingController] instances and a mounted-safe [StateSetter] for local
/// dialog state updates.
typedef DialogControllerScopeBuilder = Widget Function(
  BuildContext context,
  List<TextEditingController> controllers,
  StateSetter setDialogState,
);

/// Owns a list of [TextEditingController] instances for the full lifetime of a
/// dialog or modal route, disposing them safely in [State.dispose] **after**
/// route exit animations complete.
///
/// Use this widget inside `showDialog` / `showModalBottomSheet` instead of
/// creating controllers outside `showDialog` and calling `controller.dispose()`
/// immediately after `await showDialog(...)`, which crashes when a focused
/// [TextField] is still mounted during the pop transition.
class DialogControllerScope extends StatefulWidget {
  const DialogControllerScope({
    super.key,
    this.initialTexts = const <String>[],
    this.createControllers,
    required this.builder,
  });

  /// Initial text values used to construct default [TextEditingController]s.
  /// Ignored when [createControllers] is provided.
  final List<String> initialTexts;

  /// Optional custom factory for specialized controllers (such as
  /// `TagColoredTextController`). All returned controllers are disposed in
  /// [State.dispose].
  final List<TextEditingController> Function()? createControllers;

  /// Builds the dialog or sheet subtree using the owned controllers and a
  /// mounted-safe [StateSetter].
  final DialogControllerScopeBuilder builder;

  @override
  State<DialogControllerScope> createState() => _DialogControllerScopeState();
}

class _DialogControllerScopeState extends State<DialogControllerScope> {
  late final List<TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = widget.createControllers != null
        ? widget.createControllers!()
        : [
            for (final text in widget.initialTexts)
              TextEditingController(text: text),
          ];
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _safeSetDialogState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _controllers, _safeSetDialogState);
  }
}
