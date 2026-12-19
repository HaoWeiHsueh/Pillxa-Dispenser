part of 'terminal_device_dialog.dart';

class LabelPrinterSection extends StatefulWidget {
  const LabelPrinterSection({super.key});
  @override
  State<LabelPrinterSection> createState() => _LabelPrinterSectionState();
}

class _LabelPrinterSectionState extends State<LabelPrinterSection> {
  final printer = LabelPrinter.instance;
  Timer? connectionTimer;
  @override
  void initState() {
    super.initState();
    printer.refresh();
    connectionTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => printer.checkConnection(),
    );
  }

  @override
  void dispose() {
    connectionTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: printer,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '标签打印机',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            TextButton.icon(
              onPressed: printer.busy ? null : printer.search,
              icon: const Icon(Icons.search, size: 18),
              label: const Text('搜索打印机'),
            ),
          ],
        ),
        if (printer.saved case final saved?)
          DevicePanelRow(
            name: saved.deviceName ?? '精臣打印机',
            status: printer.connected ? '已连接' : '已保存',
            actions: [
              TextButton(
                onPressed: printer.busy
                    ? null
                    : printer.connected
                    ? printer.disconnect
                    : () => printer.connect(saved),
                child: Text(printer.connected ? '断开' : '连接'),
              ),
            ],
          ),
        for (final device in printer.nearby)
          if (device.deviceHardwareAddress != null &&
              device.deviceHardwareAddress !=
                  printer.saved?.deviceHardwareAddress)
            DevicePanelRow(
              name: device.deviceName ?? '未命名设备',
              status: device.deviceHardwareAddress!,
              actions: [
                TextButton(
                  onPressed: printer.busy
                      ? null
                      : () => printer.connect(device),
                  child: const Text('连接'),
                ),
              ],
            ),
        if (printer.busy) const Text('正在获取打印机状态…'),
        if (printer.notice case final message?) Text(message),
      ],
    ),
  );
}
