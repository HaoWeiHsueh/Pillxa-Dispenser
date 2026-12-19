import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

extension DialogConfirmation on ButtonStyleButton {
  Widget asDialogConfirmation() => withWindowsShortcut({
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  });

  Widget withWindowsShortcut(Set<LogicalKeyboardKey> keys) => WindowsKeys(
    keys: keys,
    onKey: (event) {
      if (event is KeyDownEvent) onPressed?.call();
    },
    child: this,
  );
}

class WindowsKeys extends StatefulWidget {
  const WindowsKeys({
    super.key,
    required this.keys,
    required this.onKey,
    required this.child,
  });

  final Set<LogicalKeyboardKey> keys;
  final ValueChanged<KeyEvent> onKey;
  final Widget child;

  @override
  State<WindowsKeys> createState() => _WindowsKeysState();
}

class _WindowsKeysState extends State<WindowsKeys> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    super.dispose();
  }

  KeyEventResult _handleKey(KeyEvent event) {
    if (defaultTargetPlatform != TargetPlatform.windows ||
        !widget.keys.contains(event.logicalKey) ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    widget.onKey(event);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
