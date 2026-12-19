import '../widgets/dialog_confirmation.dart';

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/resident_labels.dart';
import '../data/label_printer.dart';
import 'terminal_device_dialog.dart';
import '../data/terminal_controller.dart';
import '../data/save_label_pdf.dart';
import '../models/prescription_store.dart';

class ResidentLabelDialog extends StatefulWidget {
  const ResidentLabelDialog({
    super.key,
    required this.residents,
    this.terminal,
  });
  final TerminalController? terminal;
  final List<Resident> residents;
  @override
  State<ResidentLabelDialog> createState() => _ResidentLabelDialogState();
}

class _ResidentLabelDialogState extends State<ResidentLabelDialog> {
  final copies = <String, String>{};
  int batchSelectionRevision = 0;
  String query = '';
  bool busy = false;
  String? notice;
  ResidentLabelDocument? document;
  int page = 0;
  int printed = 0;
  bool printing = false;
  bool stopRequested = false;
  bool uncertain = false;

  Future<void> printLabels() async {
    final labels = document?.labels;
    if (busy || labels == null || printed >= labels.length) return;
    final printer = LabelPrinter.instance;
    setState(() => busy = true);
    try {
      await printer.refresh();
      if (!mounted) return;
      if (!printer.connected) {
        final terminal = widget.terminal;
        if (terminal == null) {
          setState(() => notice = '请先在设备管理中连接标签打印机。');
          return;
        }
        await showDialog<void>(
          context: context,
          builder: (_) => TerminalDeviceDialog(terminal: terminal),
        );
        if (!mounted || !printer.connected) return;
      }
      if (uncertain) {
        final skip = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('请核对第 ${printed + 1} 张'),
            content: const Text('检查打印机出纸，再决定从哪一张继续。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('未出纸，重打这张'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('已出纸，跳过这张'),
              ),
            ],
          ),
        );
        if (!mounted || skip == null) return;
        if (skip) printed++;
        uncertain = false;
      }
      if (printed < labels.length) {
        final sample = await labels[printed].squarePng();
        if (!mounted) return;
        final accepted = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('打印标签'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.memory(sample, width: 144, height: 144),
                const SizedBox(height: 12),
                Text(printer.saved?.deviceName ?? '精臣打印机'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text('打印 ${labels.length - printed} 张'),
              ),
            ],
          ),
        );
        if (!mounted || accepted != true) return;
      }
      final start = printed;
      setState(() {
        printing = true;
        stopRequested = false;
        notice = '正在打印，第 ${printed + 1} 张，共 ${labels.length} 张。';
      });
      await printer.printBatch(
        labels.sublist(start),
        confirmed: (n) {
          if (mounted) {
            setState(() {
              printed = start + n;
              notice = '已确认 $printed / ${labels.length} 张。';
            });
          }
        },
        stopped: () => stopRequested || !mounted,
      );
      if (mounted) {
        setState(
          () => notice = printed == labels.length
              ? '已完成 $printed 张标签。'
              : '已停止，已确认 $printed 张。',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          uncertain = error is SubmittedLabelException;
          notice = '已停止，已确认 $printed 张。$error';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          printing = false;
        });
      }
    }
  }

  int count(String value) => int.tryParse(value) ?? 0;
  int get total => copies.values.fold(0, (n, value) => n + count(value));
  bool get valid =>
      copies.isNotEmpty &&
      copies.values.every((v) => count(v) > 0 && count(v) <= 999);

  Future<void> generate() async {
    if (busy || !valid) return;
    FocusScope.of(context).unfocus();
    final order = <LabelOrder>[
      for (final r in widget.residents)
        if (copies.containsKey(r.id))
          (
            name: r.name,
            bed: r.bed,
            barcode: r.barcode,
            copies: count(copies[r.id]!),
          ),
    ];
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      final result = await ResidentLabelDocument.generate(order);
      if (mounted) {
        setState(() {
          printed = 0;
          uncertain = false;
          document = result;
          page = 0;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => notice = e is FormatException ? e.message : '标签生成失败，请重试。',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (busy || document == null) return;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      final date = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await saveLabelPdf(document!.pdf, '长者标签-$date.pdf');
      if (mounted && saved) {
        setState(() => notice = kIsWeb ? '已开始下载 PDF。' : 'PDF 已导出。');
      }
    } catch (_) {
      if (mounted) setState(() => notice = 'PDF 保存失败，请重新选择保存位置。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = document;
    return PopScope(
      canPop: !busy,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740, maxHeight: 680),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (preview != null)
                      IconButton(
                        tooltip: '修改选择',
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                document = null;
                                notice = null;
                              }),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                    Expanded(
                      child: Text(
                        preview == null ? '打印标签' : '标签预览',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                if (preview == null)
                  Text(
                    '已选 ${copies.length} 位长者，共 $total 张标签，需 ${LabelLayout.pages(total)} 页标签纸',
                  ),
                const SizedBox(height: 10),
                Expanded(
                  child: preview == null
                      ? AbsorbPointer(absorbing: busy, child: _selection())
                      : _preview(preview),
                ),
                if (notice != null)
                  Text(notice!, style: Theme.of(context).textTheme.bodySmall),
                if (busy) const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    if (printing)
                      TextButton(
                        onPressed: stopRequested
                            ? null
                            : () => setState(() => stopRequested = true),
                        child: const Text('停止后续打印'),
                      ),
                    if (preview != null && LabelPrinter.supported)
                      OutlinedButton.icon(
                        onPressed: busy || printed >= preview.labels.length
                            ? null
                            : printLabels,
                        icon: const Icon(Icons.print_outlined),
                        label: const Text('打印标签'),
                      ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: busy || !valid
                          ? null
                          : preview == null
                          ? generate
                          : save,
                      child: Text(preview == null ? '生成预览' : '导出为PDF'),
                    ).asDialogConfirmation(),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _selection() {
    final rows = widget.residents
        .where(
          (r) => '${r.name} ${r.bed}'.toLowerCase().contains(
            query.trim().toLowerCase(),
          ),
        )
        .toList();
    final available = rows.where((r) => r.barcode.isNotEmpty);
    final all =
        available.isNotEmpty &&
        available.every((r) => copies.containsKey(r.id));
    final regularResidents = widget.residents.where((resident) {
      final name = resident.name.trim();
      return resident.barcode.isNotEmpty &&
          !name.startsWith('占位') &&
          !name.startsWith('测试患者') &&
          !name.startsWith('测试长者');
    });
    return Column(
      children: [
        TextFormField(
          initialValue: query,
          decoration: const InputDecoration(
            hintText: '搜索姓名或床位',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => setState(() => query = v),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: regularResidents.isEmpty
                    ? null
                    : () => setState(() {
                        copies
                          ..clear()
                          ..addEntries(
                            regularResidents.map((r) => MapEntry(r.id, '7')),
                          );
                        batchSelectionRevision++;
                        notice = null;
                      }),
                child: const Text('选全部正式长者（每人 7 份）'),
              ),
              TextButton(
                onPressed: available.isEmpty
                    ? null
                    : () => setState(() {
                        for (final r in available) {
                          if (all) {
                            copies.remove(r.id);
                          } else {
                            copies.putIfAbsent(r.id, () => '1');
                          }
                        }
                        notice = null;
                      }),
                child: Text(all ? '取消选中当前结果' : '全选当前结果'),
              ),
            ],
          ),
        ),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('没有匹配的长者'))
              : ListView.builder(
                  key: ValueKey(batchSelectionRevision),
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    final selected = copies.containsKey(r.id);
                    void toggle() => setState(() {
                      if (selected) {
                        copies.remove(r.id);
                      } else {
                        copies[r.id] = '1';
                      }
                      notice = null;
                    });
                    return Row(
                      key: ValueKey(r.id),
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(r.name),
                            subtitle: Text(
                              r.barcode.isEmpty ? '缺少身份条码' : r.bed,
                            ),
                            value: selected,
                            onChanged: r.barcode.isEmpty
                                ? null
                                : (_) => toggle(),
                          ),
                        ),
                        if (selected)
                          SizedBox(
                            width: 80,
                            child: TextFormField(
                              key: ValueKey('copies-${r.id}'),
                              initialValue: copies[r.id],
                              textAlign: TextAlign.center,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(3),
                              ],
                              decoration: InputDecoration(
                                labelText: '份数',
                                isDense: true,
                                errorText: count(copies[r.id]!) == 0
                                    ? '至少 1 份'
                                    : null,
                              ),
                              onChanged: (v) => setState(() {
                                copies[r.id] = v;
                                notice = null;
                              }),
                            ),
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _preview(ResidentLabelDocument preview) {
    final pages = LabelLayout.pages(preview.labels.length);
    return Column(
      children: [
        Expanded(
          child: ColoredBox(
            color: const Color(0xffefeff1),
            child: SizedBox.expand(
              child: InteractiveViewer(
                key: ValueKey(page),
                maxScale: 8,
                child: FittedBox(
                  child: SizedBox(
                    width: LabelLayout.width,
                    height: LabelLayout.height,
                    child: ColoredBox(
                      color: Colors.white,
                      child: Stack(
                        children: [
                          for (
                            var i = page * LabelLayout.perPage;
                            i <
                                math.min(
                                  (page + 1) * LabelLayout.perPage,
                                  preview.labels.length,
                                );
                            i++
                          )
                            Positioned(
                              left: LabelLayout.origin(i).dx,
                              top:
                                  LabelLayout.origin(i).dy +
                                  LabelLayout.artworkTop,
                              width: LabelLayout.labelWidth,
                              height: LabelLayout.labelWidth,
                              child: CustomPaint(
                                foregroundPainter: _Bars(preview.labels[i]),
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: Image.memory(
                                    preview.labels[i].header,
                                    fit: BoxFit.fill,
                                    width: LabelLayout.labelWidth,
                                    height: LabelLayout.headerHeight,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: '上一页',
              onPressed: page == 0 ? null : () => setState(() => page--),
              icon: const Icon(Icons.chevron_left),
            ),
            Text('第 ${page + 1} / $pages 页'),
            IconButton(
              tooltip: '下一页',
              onPressed: page + 1 == pages
                  ? null
                  : () => setState(() => page++),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }
}

class _Bars extends CustomPainter {
  const _Bars(this.face);
  final LabelArtwork face;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()..color = Colors.black;
    for (final bar in face.bars) {
      canvas.drawRect(
        Rect.fromLTWH(
          LabelLayout.barLeft + bar.left,
          LabelLayout.barTop + bar.top,
          bar.width,
          bar.height,
        ),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_Bars oldDelegate) => face != oldDelegate.face;
}
