import 'package:flutter/material.dart';

import '../data/backend_connection.dart';
import '../data/terminal_controller.dart';
import '../data/terminal_host.dart';
import 'motor_stall_dialog.dart';

class LocalTestHome extends StatefulWidget {
  const LocalTestHome({super.key, this.host});
  final TerminalHost? host;
  @override
  State<LocalTestHome> createState() => _LocalTestHomeState();
}

class _LocalTestHomeState extends State<LocalTestHome> {
  late final terminal = TerminalController(
    BackendConnection(),
    widget.host ?? createTerminalHost(),
  );
  bool showing = false;
  final hidden = <String>{};
  String noticeKey(Map n) =>
      "${n['motor']}/${n['id']}/${n['awaiting_sync'] == true}";
  bool get blocked =>
      terminal.active ||
      terminal.pending > 0 ||
      terminal.identifying ||
      terminal.view['update_lock'] != null;
  Iterable<Map> get notices => [
    ...?terminal.view['stall_notices'] as List?,
    ...?terminal.view['stall_reports'] as List?,
  ].whereType<Map>().where((item) => item['owner_id'] == null);

  @override
  void initState() {
    super.initState();
    terminal.addListener(checkAlarm);
    terminal.initializeLocalTest();
  }

  void checkAlarm() {
    if (!mounted ||
        showing ||
        blocked ||
        !notices.any((n) => n['seen'] != true)) {
      return;
    }
    showing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted || blocked) return;
        final notice = notices.where((n) => n['seen'] != true).firstOrNull;
        if (notice == null) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => MotorStallDialog(
            terminal: terminal,
            notice: Map<String, dynamic>.from(notice),
          ),
        );
      } finally {
        showing = false;
        if (mounted) checkAlarm();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    terminal.removeListener(checkAlarm);
    terminal.dispose();
    terminal.backend.dispose();
    super.dispose();
  }

  Future<void> search() => terminal.run(() async {
    final found = await terminal.host.command('discover_devices') as List;
    final paired = await terminal.host.command('ports') as List;
    terminal.nearbyDevices = <String, Map<String, dynamic>>{
      for (final d in [...found, ...paired].whereType<Map>())
        d['address'] as String: Map<String, dynamic>.from(d),
    }.values.toList();
  });

  Future<void> connect(String address) => terminal.run(() async {
    if (blocked || terminal.connected) return;
    await terminal.host.command('pair_device', {'address': address});
    if (!mounted || blocked || terminal.connected) return;
    if (terminal.connection['port'] != address ||
        terminal.connection['mode'] != 'hardware') {
      await terminal.host.command('configure', {
        'port': address,
        'mode': 'hardware',
        'device_id': 'local-$address',
      });
    }
    await terminal.host.command('connect');
  }, connectingTo: address);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: terminal,
    builder: (context, _) {
      final t = terminal;
      final ready = !blocked && !t.busy && !t.connected;
      final warnings = notices
          .where(
            (n) =>
                n['standalone'] != true &&
                (n['unverified'] == true || n['awaiting_sync'] == true) &&
                !hidden.contains(noticeKey(n)),
          )
          .toList();
      final pending = warnings.map((n) => n['motor']).toSet();
      final saved = t.connection['port'];
      final devices = <String, String>{
        if (saved is String && t.connection['mode'] == 'hardware')
          saved: '上次连接的摆药机',
        for (final d in t.nearbyDevices)
          if (RegExp(
            r'pill|hc[- ]?06',
            caseSensitive: false,
          ).hasMatch(d['name']?.toString() ?? ''))
            d['address'] as String: d['name'] as String,
      };
      return Scaffold(
        appBar: AppBar(title: const Text('Pillxa Test   /   本地蓝牙联调')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: const EdgeInsets.all(32),
              children: [
                Row(
                  children: [
                    Icon(
                      t.connected ? Icons.bluetooth_connected : Icons.bluetooth,
                      color: t.connected ? Colors.teal : Colors.blueGrey,
                      size: 32,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        t.connected ? '摆药机已连接' : '连接摆药机',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: ready
                          ? (t.initialized ? search : t.initializeLocalTest)
                          : null,
                      icon: const Icon(Icons.search),
                      label: Text(t.initialized ? '搜索设备' : '重试'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('仅用于蓝牙连接和堵转提示测试。处方、摆药任务和历史记录已暂停使用。'),
                const SizedBox(height: 24),
                if (t.busy) const LinearProgressIndicator(),
                if (blocked) const Text('当前有未完成的操作，请先在原任务环境中处理。'),
                if (t.error != null)
                  Text(t.error!, style: const TextStyle(color: Colors.red)),
                if (pending.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.only(left: 16),
                    color: const Color(0xfffff2d6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            "${pending.join('、')} 号电机状态待核对，堵转保护仍有效。请停止投料并核对设备。",
                            style: const TextStyle(color: Color(0xff794500)),
                          ),
                        ),
                        IconButton(
                          tooltip: '隐藏本次提示',
                          onPressed: () => setState(
                            () => hidden.addAll(warnings.map(noticeKey)),
                          ),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                if (devices.isEmpty && !t.busy)
                  const Text('未找到摆药机，请打开蓝牙并搜索设备。'),
                for (final entry in devices.entries)
                  Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(16),
                      leading: const Icon(Icons.developer_board),
                      title: Text(entry.value),
                      subtitle: Text(entry.key),
                      trailing: t.connected && saved == entry.key
                          ? OutlinedButton(
                              onPressed: t.busy || blocked
                                  ? null
                                  : () => t.action('disconnect'),
                              child: const Text('断开'),
                            )
                          : FilledButton(
                              onPressed: ready && t.initialized
                                  ? () => connect(entry.key)
                                  : null,
                              child: Text(
                                t.connectingIdentity == entry.key
                                    ? '连接中'
                                    : '连接',
                              ),
                            ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
