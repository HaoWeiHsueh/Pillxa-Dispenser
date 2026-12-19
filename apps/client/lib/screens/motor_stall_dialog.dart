import 'package:flutter/foundation.dart';

import '../widgets/dialog_confirmation.dart';
import 'stall_status_panel.dart';

import 'package:flutter/material.dart';

import '../data/terminal_controller.dart';

// Only Android Test builds use the physical-button-only flow.
bool get testStallUi =>
    !kReleaseMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class MotorStallDialog extends StatefulWidget {
  const MotorStallDialog({
    super.key,
    required this.terminal,
    required this.notice,
    this.handsFree,
  });
  final bool? handsFree;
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

  // Follow only this alarm. A newer fault on the same motor gets its own dialog.
  Map? _current() {
    final view = widget.terminal.view;
    final id = widget.notice['id'];
    return [
          ...?view['stall_notices'] as List?,
          ...?view['stall_reports'] as List?,
        ]
        .cast<Map>()
        .where(
          (item) =>
              item['id'] == id ||
              ((item['alarm_id'] == id || item['prior_id'] == id) &&
                  item['motor'] == widget.notice['motor']),
        )
        .firstOrNull;
  }

  Future<void> _finishFeedback(String id) async {
    final terminal = widget.terminal;
    while (mounted && !closing && terminal.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!mounted || closing) return;
    final visible = _current();
    if (visible == null ||
        visible['id'] != id ||
        visible['awaiting_sync'] == true ||
        (visible['cleared'] != true && visible['unverified'] != true)) {
      return;
    }
    await terminal.action('confirm_stall_notice', {'id': id, 'release': false});
    if (!mounted || closing) return;
    final current = _current();
    if (current != null && current['id'] != id) return;
    if (terminal.error != null && current != null) {
      setState(() => error = terminal.error);
      return;
    }
    _closeOnce();
  }

  Widget _photo(Object? motor) {
    Widget image(String path, Widget fallback) => Image.asset(
      path,
      width: 400,
      height: 200,
      fit: BoxFit.contain,
      semanticLabel: '$motor 号电机的实体解除按钮位置',
      errorBuilder: (_, error, stack) => fallback,
    );
    const missing = Text('暂无按钮位置照片，请联系现场负责人确认按钮位置。');
    if (motor != 2 && motor != 3) return missing;
    return image(
      'assets/icons/stall_button_$motor.jpg',
      image('assets/icons/stall_button.jpg', missing),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.terminal,
    builder: (context, _) {
      final terminal = widget.terminal;
      final notice = _current();
      if (notice == null) {
        _closeOnce();
        return const SizedBox.shrink();
      }
      final motor = notice['motor'];
      final cleared = notice['cleared'] == true;
      final waiting = notice['awaiting_sync'] == true;
      final unverified = !waiting && notice['unverified'] == true;
      if ((widget.handsFree ?? testStallUi) && !waiting && error == null) {
        return StallStatusPanel(
          notice: notice,
          others: [
            for (final other in terminal.view['stall_notices'] as List? ?? [])
              if (other['motor'] != motor) other as Map,
          ],
          onRead: _finishFeedback,
        );
      }
      final title = cleared
          ? '$motor 号电机堵转已解除'
          : waiting || unverified
          ? '$motor 号电机状态待核对'
          : '$motor 号电机堵转';
      return PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if ((notice['repeat'] as int? ?? 1) > 1)
                Text("再次收到设备反馈（第 ${notice['repeat']} 次）"),
              if (cleared) ...[
                const Text('已收到设备的解除报告。请核对现场，平板不会自动继续摆药。'),
              ] else if (waiting) ...[
                Text(
                  terminal.connected ? '等待设备重新上报堵转状态。' : '设备连接已断开，无法确认堵转是否解除。',
                ),
                const Text('请停止投料，核对现场后再操作。'),
              ] else if (notice['standalone'] == true) ...[
                Text('收到 $motor 号电机解除反馈，当前连接没有对应的堵转记录。'),
                const Text('请现场核对，平板不会自动继续摆药。'),
              ] else if (unverified) ...[
                const Text('已收到解除报告，但没有故障编号，无法确认是否对应本次堵转。'),
                const Text('请停止投料并核对设备。平板仍保留堵转保护。'),
              ] else ...[
                const Text('请停止投料。请使用设备上的实体按钮解除堵转。'),
                const SizedBox(height: 16),
                _photo(motor),
                const SizedBox(height: 16),
                const Text('等待设备上报解除状态…'),
                const Text('收起提示不会解除堵转。'),
              ],
              for (final other in terminal.view['stall_notices'] as List? ?? [])
                if (other['motor'] != motor)
                  Text("${other['motor']} 号电机也有未核对的堵转提示。"),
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
                        'id': notice['id'],
                        'release': false,
                      });
                      if (!context.mounted || closing) return;
                      if (_current()?['id'] != notice['id']) {
                        setState(() {
                          dismissing = false;
                          error = null;
                        });
                        return;
                      }
                      if (terminal.error != null) {
                        setState(() {
                          dismissing = false;
                          error = terminal.error;
                        });
                        return;
                      }
                      _closeOnce();
                    },
              child: Text(cleared || unverified ? '知道了' : '收起提示'),
            ).asDialogConfirmation(),
          ],
        ),
      );
    },
  );
}
