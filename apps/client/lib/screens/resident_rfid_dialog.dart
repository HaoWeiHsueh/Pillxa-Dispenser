import 'package:flutter/material.dart';
import 'package:pillxai_api_client/api.dart' as api;

import '../data/terminal_controller.dart';
import '../models/prescription_store.dart';

class ResidentRfidDialog extends StatefulWidget {
  const ResidentRfidDialog({
    super.key,
    required this.terminal,
    required this.resident,
  });
  final TerminalController terminal;
  final Resident resident;
  @override
  State<ResidentRfidDialog> createState() => _ResidentRfidDialogState();
}

class _ResidentRfidDialogState extends State<ResidentRfidDialog> {
  TerminalController get terminal => widget.terminal;
  Set<String> existing = {};
  bool opening = true;
  bool attempted = false;
  bool saving = false;
  bool closing = false;
  String? result;

  @override
  void initState() {
    super.initState();
    terminal.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    try {
      final labels = await terminal.backend.request(
        terminal.execution.listLabels(widget.resident.id),
      );
      if (!mounted) return;
      existing = labels!.map((label) => label.uid).toSet();
      if (terminal.active ||
          terminal.identifying ||
          terminal.busy ||
          terminal.phase != 'idle') {
        throw StateError('摆药机正在使用，请稍后重试。');
      }
      await terminal.action('open_identification');
      if (terminal.error != null) result = terminal.error;
    } catch (error) {
      result = error.toString();
    } finally {
      opening = false;
      if (mounted) _changed();
    }
  }

  @override
  void dispose() {
    terminal.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final state = terminal.state;
    final uid = state['uid'] as String?;
    if (result == null &&
        !opening &&
        !closing &&
        !attempted &&
        terminal.connected &&
        terminal.identifying &&
        terminal.phase == 'recognizing' &&
        uid != null) {
      attempted = true;
      if (state['barcode'] != null &&
          state['barcode'] != widget.resident.barcode) {
        result = '药盒条码与当前长者不符，请取出并核对药盒。';
      } else {
        _save(uid);
      }
    }
    setState(() {});
  }

  Future<void> _save(String uid) async {
    saving = true;
    try {
      await terminal.backend.request(
        terminal.execution.bindLabel(
          widget.resident.id,
          api.BindLabel(uid: uid),
        ),
      );
      result = existing.contains(uid) ? '此药盒已属于当前长者，请取出药盒。' : '绑定成功，请取出药盒。';
    } catch (error) {
      result = error.toString();
    } finally {
      saving = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _close() async {
    if (terminal.identifying && terminal.connected) {
      setState(() => closing = true);
      await terminal.action('close_identification');
      if (!mounted) return;
      if (terminal.identifying) {
        setState(() => closing = terminal.phase == 'closingPreparation');
        return;
      }
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final state = terminal.state;
    final present =
        state['uid'] != null ||
        state['barcode'] != null ||
        state['tray_present'] == true;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text('为${widget.resident.name}绑定药盒'),
        content: Text(
          [
            if (widget.resident.bed.isNotEmpty) '床位 ${widget.resident.bed}',
            result ??
                (saving
                    ? '正在保存绑定…'
                    : opening || terminal.phase == 'opening'
                    ? '正在开仓…'
                    : terminal.identifying
                    ? '请放入这位长者的药盒，识别 RFID 后自动绑定。'
                    : '本次识别已结束。'),
            if (!terminal.connected) '设备未连接，请核对现场后重新连接。',
            if (terminal.error != null) terminal.error!,
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed:
                opening ||
                    saving ||
                    terminal.busy ||
                    (terminal.connected &&
                        terminal.identifying &&
                        (present || terminal.phase != 'recognizing' || closing))
                ? null
                : _close,
            child: Text(
              terminal.identifying && terminal.connected ? '取盒后收仓' : '关闭',
            ),
          ),
        ],
      ),
    );
  }
}
