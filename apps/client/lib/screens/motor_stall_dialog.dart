import '../widgets/dialog_confirmation.dart';

import 'package:flutter/material.dart';

import '../data/terminal_controller.dart';

class MotorStallDialog extends StatefulWidget {
  const MotorStallDialog({
    super.key,
    required this.terminal,
    required this.notice,
  });
  final TerminalController terminal;
  final Map<String, dynamic> notice;
  @override
  State<MotorStallDialog> createState() => _MotorStallDialogState();
}

class _MotorStallDialogState extends State<MotorStallDialog> {
  bool dismissing = false;
  String? error;
  bool closing = false;

  void _closeOnce() {
    if (closing || !mounted) return;
    closing = true;
    final route = ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.terminal,
    builder: (context, _) {
      final terminal = widget.terminal;
      final motor = widget.notice['motor'];
      final cleared = widget.notice['cleared'] == true;
      final source = cleared ? 'stall_reports' : 'stall_notices';
      if (!(terminal.view[source] as List? ?? []).any(
        (n) => n['id'] == widget.notice['id'],
      )) {
        _closeOnce();
        return const SizedBox.shrink();
      }
      return PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(cleared ? '$motor 号电机堵转已解除' : '$motor 号电机堵转'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cleared) ...[
                const Text('已收到设备的解除报告。请核对现场，平板不会自动继续摆药。'),
                for (final other
                    in terminal.view['stall_notices'] as List? ?? [])
                  Text("${other['motor']} 号电机仍有堵转，请继续处理。"),
              ] else ...[
                const Text('请停止投料。请使用设备上的实体按钮解除堵转。'),
                const SizedBox(height: 16),
                Image.asset(
                  'assets/icons/stall_button.jpg',
                  width: 400,
                  height: 200,
                  fit: BoxFit.contain,
                  semanticLabel: '设备上的堵转解除按钮位置',
                  errorBuilder: (_, error, stack) =>
                      const Text('暂无按钮位置照片，请联系现场负责人确认按钮位置。'),
                ),
                const SizedBox(height: 16),
                const Text('收起提示不会解除堵转。'),
              ],
              if (error != null) Text(error!),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: terminal.busy || dismissing
                  ? null
                  : () async {
                      setState(() => dismissing = true);
                      await terminal.action('confirm_stall_notice', {
                        'id': widget.notice['id'],
                        'release': false,
                      });
                      if (!context.mounted || closing) return;
                      if (terminal.error != null) {
                        setState(() {
                          dismissing = false;
                          error = terminal.error;
                        });
                        return;
                      }
                      _closeOnce();
                    },
              child: Text(cleared ? '知道了' : '收起提示'),
            ).asDialogConfirmation(),
          ],
        ),
      );
    },
  );
}
