import 'package:flutter/material.dart';

import '../data/backend_connection.dart';
import '../models/prescription_store.dart';

class ServerAddressDialog extends StatefulWidget {
  const ServerAddressDialog({
    super.key,
    required this.current,
    required this.signedIn,
    required this.apply,
  });
  final String current;
  final bool signedIn;
  final Future<void> Function(String) apply;
  @override
  State<ServerAddressDialog> createState() => _ServerAddressDialogState();
}

class _ServerAddressDialogState extends State<ServerAddressDialog> {
  late final field = TextEditingController(text: widget.current);
  bool busy = false;
  String? error;

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final address = field.text.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(address);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        address.contains(RegExp(r'\s'))) {
      setState(() => error = '请输入包含 http:// 或 https:// 的完整服务地址。');
      return;
    }
    if (address == widget.current) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.apply(address);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted)
        setState(() {
          busy = false;
          error = e is SaveFailure ? e.message : '未能完成切换，请检查本机状态后重试。';
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('服务器地址'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: field,
              enabled: !busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: '服务地址',
                errorText: error,
                errorMaxLines: 3,
              ),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      field.text = defaultServerAddress;
                      error = null;
                    }),
              child: const Text('使用默认地址'),
            ),
            if (widget.signedIn) const Text('切换后，请使用目标服务器的账号重新登录。'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(busy ? '正在切换…' : '应用'),
        ),
      ],
    ),
  );
}
