import 'package:flutter/material.dart';

/// The approved workspace geometry is shared by live and fixture data.
class WorkspaceHeader extends StatelessWidget {
  const WorkspaceHeader({
    super.key,
    required this.title,
    this.actions = const [],
    this.backgroundColor,
  });
  final Widget title;
  final List<Widget> actions;
  final Color? backgroundColor;

  Widget _slot(Widget child) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 56),
    child: Align(
      alignment: Alignment.centerLeft,
      heightFactor: 1,
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scaffold = Scaffold.maybeOf(context);
    final phone = scaffold?.hasDrawer ?? false;
    return Container(
      key: const ValueKey('workspace-header'),
      color: backgroundColor ?? Theme.of(context).scaffoldBackgroundColor,
      constraints: BoxConstraints(minHeight: phone ? 64 : 88),
      padding: EdgeInsets.symmetric(
        horizontal: phone
            ? 16
            : MediaQuery.sizeOf(context).width < 900
            ? 20
            : 32,
        vertical: phone ? 4 : 16,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _slot(title)),
          for (final action in actions) _slot(action),
          if (phone)
            _slot(
              IconButton(
                key: const ValueKey('open-workspace-menu'),
                tooltip: '展开侧栏',
                onPressed: scaffold!.openDrawer,
                icon: const Icon(Icons.menu_rounded),
              ),
            ),
        ],
      ),
    );
  }
}
