import 'dart:async';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/presentation/input_scope.dart';
import '../../core/presentation/television_grid_focus.dart';
import '../../core/presentation/workspace_activity.dart';

/// A remote OK press is owned by this card until release or cancellation.
class TelevisionCardFocus extends StatefulWidget {
  const TelevisionCardFocus({
    super.key,
    required this.identity,
    required this.label,
    required this.onFocusChange,
    required this.onOpen,
    required this.onMenu,
    required this.child,
  });

  final Object identity;
  final String label;
  final ValueChanged<bool> onFocusChange;
  final VoidCallback? onOpen;
  final VoidCallback? onMenu;
  final Widget child;

  @override
  State<TelevisionCardFocus> createState() => _TelevisionCardFocusState();
}

class _TelevisionCardFocusState extends State<TelevisionCardFocus>
    with WidgetsBindingObserver {
  final _node = FocusNode(debugLabel: 'Television card');
  Timer? _timer;
  VoidCallback? _stopWatching;
  PhysicalKeyboardKey? _key;
  bool _active = false;
  bool _menuOpened = false;
  bool _chooseMenu = false;
  TelevisionGridController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = TelevisionGridScope.maybeOf(context)?.controller;
    _active =
        WorkspaceActivity.isActive(context) &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (!_active || controller != _controller) _cancel();
    _controller = controller;
  }

  @override
  void didUpdateWidget(TelevisionCardFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.identity != oldWidget.identity || widget.onOpen == null) {
      _cancel();
    }
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.viewId == View.of(context).viewId &&
        event.state != ViewFocusState.focused) {
      _cancel();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _cancel();
  }

  void _cancel() {
    if (_key != null) WidgetsBinding.instance.removeObserver(this);
    _stopWatching?.call();
    _stopWatching = null;
    _timer?.cancel();
    _timer = null;
    _key = null;
    _menuOpened = false;
    _chooseMenu = false;
  }

  @override
  void dispose() {
    _cancel();
    _node.dispose();
    super.dispose();
  }

  bool get _current =>
      mounted &&
      _active &&
      _node.hasPrimaryFocus &&
      ModalRoute.isCurrentOf(context) != false &&
      WorkspaceActivity.isActive(context);

  void _longPress() {
    if (!_current || _key == null || widget.onMenu == null) return;
    _menuOpened = true;
    _controller?.cancelCardActions();
    widget.onMenu!();
  }

  KeyEventResult _handle(FocusNode node, KeyEvent event) {
    if (!_current) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter &&
        key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.gameButtonA) {
      if (_key != null &&
          (key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event.synthesized) {
      _cancel();
    } else if (event is KeyDownEvent && _key == null) {
      final hardware = HardwareKeyboard.instance;
      if (hardware.isAltPressed ||
          hardware.isMetaPressed ||
          hardware.isControlPressed ||
          hardware.isShiftPressed) {
        return KeyEventResult.ignored;
      }
      _key = event.physicalKey;
      _chooseMenu = _controller?.choosingCard.value ?? false;
      _stopWatching = InputScope.of<Object>(context)?.dispatcher
          .watchTelevisionActivation(_cancel);
      WidgetsBinding.instance.addObserver(this);
      if (widget.onMenu != null) {
        _timer = Timer(const Duration(milliseconds: 500), _longPress);
      }
    } else if (event is KeyUpEvent && _key == event.physicalKey) {
      final open = !_menuOpened;
      final menu = _chooseMenu;
      _cancel();
      if (open && menu) {
        if (_controller?.cancelCardActions() == true) widget.onMenu?.call();
      } else if (open) {
        widget.onOpen?.call();
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final position = TelevisionGridCell.describe(context, widget.identity);
    return Focus(
      focusNode: _node,
      canRequestFocus:
          widget.onOpen != null && WorkspaceActivity.isActive(context),
      descendantsAreFocusable: false,
      onKeyEvent: _handle,
      onFocusChange: (focused) {
        if (!focused) _cancel();
        widget.onFocusChange(focused);
      },
      child: Semantics(
        button: true,
        label: [widget.label, ?position].join('，'),
        hint: widget.onMenu == null ? null : '长按查看更多操作',
        onTap: widget.onOpen,
        onLongPress: widget.onMenu,
        excludeSemantics: true,
        child: widget.child,
      ),
    );
  }
}
