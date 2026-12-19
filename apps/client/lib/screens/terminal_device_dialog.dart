import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pillxai_api_client/api.dart' as api;

import '../data/terminal_controller.dart';
import '../data/label_printer.dart';
import '../widgets/device_panel.dart';
import '../widgets/device_connection_button.dart';

part 'label_printer_section.dart';

class TerminalDeviceDialog extends StatefulWidget {
  const TerminalDeviceDialog({super.key, required this.terminal});
  final TerminalController terminal;
  @override
  State<TerminalDeviceDialog> createState() => _TerminalDeviceDialogState();
}

class _TerminalDeviceDialogState extends State<TerminalDeviceDialog> {
  late final terminal = widget.terminal;
  bool _searching = false;

  Future<void> _search() async {
    setState(() => _searching = true);
    await terminal.discoverDevices();
  }

  Future<void> _add(String port, String name) async {
    api.DeviceView? selected;
    final identity = terminal.candidateIdentity(port);
    final ambiguousPort = identity?.startsWith('win:') == true;
    // A USB adapter's local instance cannot identify a physical machine on another PC.
    final choices = terminal.devices
        .where(
          (d) =>
              d.configuration.mode == api.DeviceMode.hardware &&
              (ambiguousPort || d.configuration.identity.startsWith('win:')),
        )
        .toList();
    if (terminal.deviceForPort(port) == null && choices.isNotEmpty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('连接的是哪台摆药机？'),
          children: [
            for (final device in choices)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, device.id),
                child: Text(device.configuration.name),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('这是一台新设备'),
            ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      selected = choices.where((d) => d.id == choice).firstOrNull;
    }
    await terminal.connectCandidate(port, name, selected: selected);
    if (mounted &&
        terminal.localDevices.any(
          (d) => d.id == terminal.deviceForPort(port)?.id,
        )) {
      setState(() => _searching = false);
    }
  }

  String? _transportLabel(String? type) => switch (type) {
    'usb' => 'USB连接',
    'bluetooth' => '蓝牙',
    _ => null,
  };

  String _deviceStatus(api.DeviceView device) {
    final current = terminal.device?.id == device.id;
    final status =
        terminal.connectingIdentity ==
            device.configuration.identity.toUpperCase()
        ? '连接中'
        : current && terminal.connected
        ? '已连接'
        : '未连接';
    if (device.configuration.mode == api.DeviceMode.simulator) return status;
    final connection = terminal.connection;
    final type = current ? terminal.portTransports[connection['port']] : null;
    final saved = connection['device_transports'] as Map?;
    final label = terminal.isAndroid
        ? '蓝牙'
        : _transportLabel(type ?? saved?[device.id]);
    return label == null ? status : '$label（$status）';
  }

  Widget _list() {
    final devices = terminal.localDevices;
    if (terminal.device != null &&
        !devices.any((d) => d.id == terminal.device!.id)) {
      devices.add(terminal.device!);
    }
    return ListView(
      children: [
        if (terminal.isAndroid)
          Row(
            children: [
              Expanded(
                child: Text(
                  '摆药机',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              _addButton('添加摆药机'),
            ],
          ),
        if (!terminal.supported) const Text('请使用 Android 或 Windows 客户端连接摆药机。'),
        if (devices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: DeviceEmptyState('还没有添加设备'),
          ),
        for (final device in devices)
          DevicePanelRow(
            name: device.configuration.name,
            status: _deviceStatus(device),
            actions: [
              TextButton(
                key: ValueKey('device-connect-${device.id}'),
                onPressed:
                    terminal.busy ||
                        terminal.identifying ||
                        (terminal.active &&
                            (terminal.device?.id != device.id ||
                                terminal.connected))
                    ? null
                    : () =>
                          terminal.device?.id == device.id && terminal.connected
                          ? terminal.action('disconnect')
                          : terminal.connectSaved(device),
                child: ConnectionActionLabel(
                  terminal.device?.id == device.id
                      ? (terminal.connected
                            ? '断开'
                            : terminal.active
                            ? '尝试重连'
                            : '连接')
                      : '连接',
                  connecting:
                      terminal.connectingIdentity ==
                      device.configuration.identity.toUpperCase(),
                ),
              ),
            ],
          ),
        if (terminal.active)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text('请先结束当前任务，再切换摆药机。'),
          ),
        if (terminal.isAndroid) ...[
          const Divider(),
          const LabelPrinterSection(),
        ],
      ],
    );
  }

  Widget _searchBody() => ListView(
    children: [
      if (terminal.isAndroid
          ? terminal.nearbyDevices.isEmpty
          : terminal.ports.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 80),
          child: DeviceEmptyState(
            terminal.busy ? terminal.deviceSetupStatus ?? '正在搜索摆药机…' : '未发现摆药机',
          ),
        )
      else if (terminal.busy && terminal.deviceSetupStatus != null)
        Text(terminal.deviceSetupStatus!, textAlign: TextAlign.center),
      if (terminal.busy) const LinearProgressIndicator(minHeight: 2),
      if (terminal.isAndroid)
        for (final candidate in terminal.nearbyDevices)
          _candidateRow(
            candidate['address'] as String,
            candidate['name'] as String,
            candidate['paired'] == true ? '蓝牙' : '蓝牙（未配对）',
          ),
      if (!terminal.isAndroid)
        for (final (index, address) in terminal.ports.indexed)
          _candidateRow(
            address,
            terminal.portNames[address] ?? '未命名设备 ${index + 1}',
            _transportLabel(terminal.portTransports[address]) ?? '待确认',
          ),
    ],
  );

  Widget _candidateRow(String address, String name, String status) {
    final identity = terminal.candidateIdentity(address);
    final known = terminal.deviceForPort(address);
    final savedPort = known?.id == terminal.device?.id
        ? terminal.connection['port']
        : (terminal.connection['device_ports'] as Map?)?[known?.id];
    final added = known != null && savedPort == address;
    return DevicePanelRow(
      name: known?.configuration.name ?? name,
      status: status,
      actions: [
        TextButton(
          onPressed:
              added ||
                  terminal.busy ||
                  terminal.active ||
                  terminal.identifying ||
                  identity == null
              ? null
              : () => _add(address, name),
          child: ConnectionActionLabel(
            added
                ? '已添加'
                : known == null
                ? '添加'
                : '连接',
            connecting:
                identity != null &&
                terminal.connectingIdentity == identity.toUpperCase(),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: terminal,
    builder: (context, _) => DevicePanel(
      title: _searching ? null : '我的设备',
      onBack: _searching && !terminal.busy
          ? () => setState(() => _searching = false)
          : null,
      body: _searching ? _searchBody() : _list(),
      notice: terminal.error == null
          ? null
          : Text(
              terminal.error!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
      footer: _searching
          ? TextButton.icon(
              onPressed: terminal.busy ? null : _search,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重新搜索'),
            )
          : terminal.isAndroid
          ? null
          : _addButton('添加新设备'),
    ),
  );

  Widget _addButton(String label) => TextButton.icon(
    key: const ValueKey('add-device'),
    onPressed:
        terminal.active ||
            terminal.busy ||
            terminal.identifying ||
            !terminal.supported
        ? null
        : _search,
    icon: const Icon(Icons.add_rounded, size: 18),
    label: Text(label),
  );
}
