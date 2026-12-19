import 'package:flutter/material.dart';

import '../data/prescription_repository.dart';
import '../data/settings_controller.dart';
import '../data/terminal_controller.dart';
import '../models/prescription_controller.dart';
import '../models/prescription_store.dart';
import 'plan_preview_page.dart';

/// Opens once, then resolves the identifiers currently observed by the host.
class ScanResidentDialog extends StatefulWidget {
  const ScanResidentDialog({
    super.key,
    required this.terminal,
    required this.residents,
    required this.settings,
  });
  final TerminalController terminal;
  final PrescriptionController residents;
  final SettingsController settings;
  @override
  State<ScanResidentDialog> createState() => _ScanResidentDialogState();
}

class _ScanResidentDialogState extends State<ScanResidentDialog> {
  Resident? resident;
  BoxScan? scan;
  String? error;
  bool loading = false;
  bool closing = false;
  bool removing = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    widget.terminal.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (!widget.terminal.identifying) {
        await widget.terminal.action('open_identification');
      }
      _changed();
    });
  }

  @override
  void dispose() {
    widget.terminal.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final terminal = widget.terminal;
    if (closing && !terminal.identifying && !removing) {
      removing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null) Navigator.of(context).removeRoute(route);
      });
    }
    // Keep the confirmed plan mounted while its claim/start request is in flight.
    if (!terminal.active) {
      final state = terminal.state;
      final uid = state['uid'] as String?;
      final barcode = state['barcode'] as String?;
      final current =
          terminal.connected &&
              terminal.phase == 'recognizing' &&
              (uid != null || barcode != null)
          ? (barcode: barcode, uid: uid)
          : null;
      if (current != scan) {
        generation++;
        scan = current;
        resident = null;
        error = null;
        loading = false;
        if (current != null) _resolve(current);
      }
    }
    setState(() {});
  }

  Future<void> _resolve(BoxScan observed) async {
    final request = ++generation;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final terminal = widget.terminal;
      final backend = terminal.backend;
      final barcode = observed.barcode;
      final uid = observed.uid;
      final page = barcode == null
          ? null
          : await backend.request(
              backend.residents.listResidents(barcode: barcode),
            );
      if (!mounted || generation != request) return;
      final byBarcode = page?.items.singleOrNull;
      final labels = uid == null
          ? null
          : await backend.request(terminal.execution.resolveLabel(uid));
      if (!mounted || generation != request) return;
      final owner = labels?.singleOrNull?.residentId;
      if (owner != null && byBarcode != null && byBarcode.id != owner) {
        throw const SaveFailure('RFID 与条码属于不同长者，请核对药盒。');
      }
      final matched =
          byBarcode ??
          (owner == null
              ? null
              : await backend.request(backend.residents.getResident(owner)));
      if (!mounted || generation != request) return;
      if (matched == null) {
        throw SaveFailure(
          uid == null
              ? '未找到该药盒对应的长者，请核对标签或更换药盒。'
              : '药盒 RFID 尚未绑定，请在处方管理的长者资料中绑定药盒。',
        );
      }
      setState(() => resident = residentFromApi(matched));
    } catch (failure) {
      if (mounted && request == generation) {
        setState(() => error = failure.toString());
      }
    } finally {
      if (mounted && request == generation) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final terminal = widget.terminal;
    if (resident != null) {
      return ServerPlanDialog(
        key: ValueKey('${resident!.id}-$scan'),
        backend: terminal.backend,
        resident: resident!,
        residents: widget.residents,
        settings: widget.settings,
        terminal: terminal,
        scan: scan,
      );
    }
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('为任意长者摆药'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              error ??
                  terminal.error?.replaceFirst(
                    RegExp(r'^(Bad state: )+'),
                    '',
                  ) ??
                  (loading
                      ? '正在读取长者资料…'
                      : terminal.state['message'] as String? ??
                            '请放入药盒，读取 RFID 或条码识别长者。'),
            ),
            if (scan?.uid != null) Text('已读取 RFID：${scan!.uid}'),
            if (loading) const LinearProgressIndicator(),
          ],
        ),
        actions: [
          if (terminal.onRequestClose != null)
            TextButton(
              onPressed: terminal.onRequestClose,
              child: const Text('关闭软件'),
            ),
          if (error != null && scan != null)
            TextButton(
              onPressed: loading ? null : () => _resolve(scan!),
              child: const Text('重新读取'),
            ),
          TextButton(
            onPressed: terminal.busy || terminal.state['pending'] != null
                ? null
                : () async {
                    if (!terminal.identifying || terminal.phase == 'recovery') {
                      Navigator.pop(context);
                      return;
                    }
                    closing = true;
                    await terminal.action('close_identification');
                    if (!mounted) return;
                    if (terminal.error != null) closing = false;
                    _changed();
                  },
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}
