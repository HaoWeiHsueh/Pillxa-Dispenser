import 'dart:async';

import 'package:flutter/material.dart';

/// Acknowledges only the displayed message. Never grants motor permission.
class StallStatusPanel extends StatefulWidget {
  const StallStatusPanel({
    super.key,
    required this.notice,
    required this.others,
    required this.onRead,
  });
  final Map notice;
  final List<Map> others;
  final Future<void> Function(String id) onRead;

  @override
  State<StallStatusPanel> createState() => _StallStatusPanelState();
}

class _StallStatusPanelState extends State<StallStatusPanel> {
  Timer? timer;
  bool get feedback =>
      widget.notice['cleared'] == true || widget.notice['unverified'] == true;

  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(StallStatusPanel old) {
    super.didUpdateWidget(old);
    if (old.notice['id'] != widget.notice['id']) schedule();
  }

  void schedule() {
    timer?.cancel();
    if (!feedback) return;
    final id = widget.notice['id'] as String;
    timer = Timer(const Duration(seconds: 3), () {
      if (mounted && widget.notice['id'] == id) widget.onRead(id);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motor = widget.notice['motor'];
    final confirmed = widget.notice['cleared'] == true;
    final color = confirmed
        ? const Color(0xff00725f)
        : feedback
        ? const Color(0xff8c5800)
        : const Color(0xffb32d20);
    final title = confirmed
        ? '$motor 号电机堵转已解除'
        : feedback
        ? '$motor 号电机状态核对'
        : '$motor 号电机堵转';
    return PopScope(
      canPop: false,
      child: AlertDialog(
        key: ValueKey(widget.notice['id']),
        scrollable: true,
        icon: Icon(
          confirmed
              ? Icons.check_circle_outline
              : feedback
              ? Icons.fact_check_outlined
              : Icons.warning_amber_rounded,
          color: color,
          size: 46,
        ),
        title: Text(
          title,
          style: TextStyle(fontWeight: FontWeight.w600, color: color),
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!feedback) ...[
                const Text(
                  '请停止投料，按下设备上的实体解除按钮。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 18),
                Image.asset(
                  'assets/icons/stall_button_$motor.jpg',
                  height: 160,
                  fit: BoxFit.contain,
                  errorBuilder: (_, error, stack) => Image.asset(
                    'assets/icons/stall_button.jpg',
                    height: 160,
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stack) =>
                        const Text('如不确定按钮位置，请联系现场负责人。'),
                  ),
                ),
                const SizedBox(height: 18),
                const Text('正在等待设备回报解除状态…'),
                if ((widget.notice['repeat'] as int? ?? 1) > 1)
                  Text("第 ${widget.notice['repeat']} 次收到堵转报警"),
              ] else ...[
                Text(
                  confirmed ? '设备已确认本次堵转解除。' : '已收到 $motor 号电机的解除反馈，请核对现场。',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 19),
                ),
                const SizedBox(height: 12),
                Text(
                  confirmed
                      ? '平板不会自动恢复摆药。'
                      : widget.notice['standalone'] == true
                      ? '本次连接未收到对应报警，无法确认解除状态。'
                      : '报文没有故障编号，堵转保护仍然有效。',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 1, end: 0),
                  duration: const Duration(seconds: 3),
                  builder: (_, v, child) =>
                      LinearProgressIndicator(value: v, color: color),
                ),
              ],
              for (final other in widget.others)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    other['unverified'] == true
                        ? "${other['motor']} 号电机也已回报解除，请核对现场。"
                        : "${other['motor']} 号电机也有堵转报警，请分别处理。",
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
