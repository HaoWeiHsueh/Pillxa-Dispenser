import 'package:flutter/material.dart';

import '../data/terminal_controller.dart';

class TurntableCleaningButton extends StatelessWidget {
  const TurntableCleaningButton({super.key, required this.terminal});
  final TerminalController terminal;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: terminal,
    builder: (context, _) {
      final cleaning = terminal.view['cleaning'] == true;
      final available =
          terminal.connected &&
          terminal.ownTask &&
          !terminal.busy &&
          terminal.state['pending'] == null &&
          (cleaning || terminal.view['can_start_cleaning'] == true);
      return OutlinedButton.icon(
        onPressed: available
            ? () => terminal.action('set_cleaning', {'enabled': !cleaning})
            : null,
        icon: Icon(
          cleaning
              ? Icons.stop_circle_outlined
              : Icons.cleaning_services_outlined,
          size: 18,
        ),
        label: Text(cleaning ? '停止清理' : '清理转盘'),
      );
    },
  );
}
