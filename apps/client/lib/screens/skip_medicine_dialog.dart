import '../widgets/dialog_confirmation.dart';

import 'package:flutter/material.dart';

import '../data/terminal_controller.dart';

/// The executor owns the pause and verifies task/batch identity for every action.
class SkipMedicineDialog extends StatefulWidget {
  const SkipMedicineDialog({
    super.key,
    required this.terminal,
    required this.taskId,
    required this.batch,
    required this.name,
  });
  final TerminalController terminal;
  final String taskId;
  final int batch;
  final String name;

  @override
  State<SkipMedicineDialog> createState() => _SkipMedicineDialogState();
}

class _SkipMedicineDialogState extends State<SkipMedicineDialog> {
  bool manual = true;
  Map<String, dynamic> get identity => {
    'task_id': widget.taskId,
    'batch': widget.batch,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ['running', 'paused'].contains(widget.terminal.phase)) {
        widget.terminal.action('review_skip', identity);
      }
    });
  }

  Future<void> submit() async {
    await widget.terminal.action('skip', {...identity, 'manual': manual});
    if (mounted && widget.terminal.phase != 'reviewingSkip') {
      final route = ModalRoute.of(context);
      if (route != null) {
        // A global disconnect notice may have opened while the command waited.
        // Remove only this dialog, never pop that unacknowledged notice.
        Navigator.of(context).removeRoute(route);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.terminal,
    builder: (context, _) {
      final terminal = widget.terminal;
      final next = terminal.task?.batches.elementAtOrNull(widget.batch + 1);
      final sameBatch =
          terminal.task?.id == widget.taskId &&
          terminal.batch?.index == widget.batch;
      final ready =
          sameBatch &&
          terminal.view['can_confirm_skip'] == true &&
          terminal.state['pending'] == null &&
          terminal.connected &&
          !terminal.busy;
      final failed =
          !sameBatch ||
          [
            'recovery',
            'deleting',
            'openingForReview',
            'reviewingCount',
          ].contains(terminal.phase) ||
          (terminal.error != null && terminal.phase != 'reviewingSkip');
      return PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text('跳过${widget.name}'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    failed
                        ? '设备状态已变化，请返回执行页核对。'
                        : terminal.phase != 'reviewingSkip'
                        ? '正在停转、退出当前药物并开仓，请勿投料。'
                        : next == null
                        ? '已开仓。核对当前药后点确定，结束本次摆药。'
                        : next.tray != terminal.batch?.tray
                        ? '请换好下一盘药盒。识别通过后点确定，开始摆${next.name}。'
                        : '请核对当前药并放好药盒。点确定后开始摆${next.name}。',
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: manual,
                    onChanged: ready
                        ? (value) => setState(() => manual = value!)
                        : null,
                    title: const Text('将此药标记为已摆好'),
                    subtitle: const Text('勾选表示已人工核对本盘该药全部按计划摆齐。'),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                  if (terminal.error != null) Text(terminal.error!),
                ],
              ),
            ),
          ),
          actions: [
            if (failed)
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('返回核对'),
              ).asDialogConfirmation()
            else
              FilledButton(
                onPressed: ready ? submit : null,
                child: const Text('确定'),
              ).asDialogConfirmation(),
          ],
        ),
      );
    },
  );
}
