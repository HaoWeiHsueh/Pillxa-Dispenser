import 'package:flutter/material.dart';

/// Presentation only. Dismissals live for this workspace, never in the journal.
class StallWarningBanner extends StatefulWidget {
  const StallWarningBanner({super.key, required this.notices});
  final List<dynamic> notices;

  @override
  State<StallWarningBanner> createState() => _StallWarningBannerState();
}

typedef _NoticeKey = (Object?, Object?, Object?, bool, bool);

class _StallWarningBannerState extends State<StallWarningBanner> {
  final _hidden = <_NoticeKey>{};

  _NoticeKey _key(Map n) => (
    n['source'],
    n['motor'],
    n['id'],
    n['awaiting_sync'] == true,
    n['unverified'] == true,
  );

  @override
  void didUpdateWidget(StallWarningBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    _hidden.retainAll(widget.notices.whereType<Map>().map(_key).toSet());
  }

  @override
  Widget build(BuildContext context) {
    final pending = [
      for (final n in widget.notices.whereType<Map>())
        if ((n['unverified'] == true || n['awaiting_sync'] == true) &&
            !_hidden.contains(_key(n)))
          _key(n),
    ];
    if (pending.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: const Color(0xfffff2d6),
      padding: const EdgeInsets.only(left: 24, right: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              "${pending.map((n) => n.$2).join('、')} 号电机状态待核对，堵转保护仍有效。请停止投料并核对设备。",
              style: const TextStyle(color: Color(0xff794500)),
            ),
          ),
          IconButton(
            tooltip: '隐藏本次提示',
            icon: const Icon(Icons.close, color: Color(0xff794500), size: 20),
            onPressed: () => setState(() => _hidden.addAll(pending)),
          ),
        ],
      ),
    );
  }
}
