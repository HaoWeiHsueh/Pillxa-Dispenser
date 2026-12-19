import 'package:flutter/material.dart';

import '../theme/app_page.dart';

import 'workspace_sidebar.dart';

/// Navigation layout owns only its presentation; page and task state stay in the workspace.
class WorkspaceLayout extends StatefulWidget {
  const WorkspaceLayout({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onSignOut,
    this.onExit,
    required this.child,
    this.displayName = '管理员',
    this.roleLabel = '管理员',
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback? onSignOut;
  final VoidCallback? onExit;
  final Widget child;
  final String displayName;
  final String roleLabel;

  @override
  State<WorkspaceLayout> createState() => _WorkspaceLayoutState();
}

class _WorkspaceLayoutState extends State<WorkspaceLayout> {
  final _scaffold = GlobalKey<ScaffoldState>();
  bool _collapsed = false;

  @override
  Widget build(BuildContext context) {
    final phone = AppPage.isPhoneWidth(context);
    void closeDrawer() => _scaffold.currentState?.closeDrawer();

    WorkspaceSidebar sidebar(double expansion) => WorkspaceSidebar(
      expansion: expansion,
      selected: widget.selected,
      compact: !phone && _collapsed,
      onToggle: phone
          ? closeDrawer
          : () => setState(() => _collapsed = !_collapsed),
      displayName: widget.displayName,
      roleLabel: widget.roleLabel,
      onSelect: (page) {
        if (phone) closeDrawer();
        widget.onSelect(page);
      },
      onSignOut: widget.onSignOut == null ? null : () {
        if (phone) closeDrawer();
        widget.onSignOut!();
      },
      onExit: widget.onExit == null
          ? null
          : () {
              if (phone) closeDrawer();
              widget.onExit!();
            },
    );
    return Scaffold(
      key: _scaffold,
      drawer: phone
          ? Drawer(
              width: WorkspaceSidebar.fullWidth,
              shape: const RoundedRectangleBorder(),
              child: SafeArea(child: sidebar(1)),
            )
          : null,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) => TweenAnimationBuilder<double>(
            tween: Tween(end: !phone && _collapsed ? 0 : 1),
            duration: phone || MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: RepaintBoundary(child: widget.child),
            builder: (context, expansion, page) {
              // Slide a full-size page behind a clip. Responsive lists and
              // medicine cards only reflow when the sidebar reaches an endpoint.
              final inset = phone
                  ? 0.0
                  : expansion == 1
                  ? WorkspaceSidebar.fullWidth
                  : WorkspaceSidebar.railWidth;
              final pageWidth = bounds.maxWidth - inset;
              return Row(
                children: [
                  if (!phone) sidebar(expansion),
                  Expanded(
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        minWidth: pageWidth,
                        maxWidth: pageWidth,
                        child: page,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
