import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:barcode/barcode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';

// Millimetres from the top left, calibrated to the measured label stock.
class LabelLayout {
  static const width = 210.0, height = 296.0;
  static const columns = 9, rows = 12;
  static const left = 7.0, top = 11.0, bottom = 12.0;
  static const columnSpan = 175.5;
  static const labelWidth = 20.0, labelHeight = 20.0;
  static const rowSpan = height - top - bottom - labelHeight;
  static const columnPitch = columnSpan / (columns - 1);
  static const rowPitch = rowSpan / (rows - 1);
  static const bottomRightPrintOffset = Offset(-1.8, 2.0);
  static const perPage = columns * rows;
  static const artworkTop = (labelHeight - labelWidth) / 2;
  static const artworkScale = labelWidth / 22;
  static const headerHeight = 12 * artworkScale;
  static const fontPoints = 9.5;
  static const barWidth = 15.0, barHeight = 7.8;
  static const barLeft = (labelWidth - barWidth) / 2, barTop = 11.2;
  static int pages(int count) => (count + perPage - 1) ~/ perPage;
  static Offset origin(int index) {
    final indexOnPage = index % perPage;
    final row = indexOnPage ~/ columns;
    final column = indexOnPage % columns;
    final weight = (row / (rows - 1)) * (column / (columns - 1));
    return Offset(left + column * columnPitch, top + row * rowPitch) +
        bottomRightPrintOffset * weight;
  }
}

typedef LabelOrder = ({String name, String bed, String barcode, int copies});

class LabelArtwork {
  const LabelArtwork(this.header, this.bars);
  final Uint8List header;
  final List<BarcodeBar> bars;

  // Same artwork coordinates as the PDF. The printer places this square at 22 mm.
  Future<Uint8List> squarePng() async {
    final codec = await ui.instantiateImageCodec(header);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final pixels = image.width;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixels / LabelLayout.labelWidth);
    canvas.drawColor(Colors.white, BlendMode.src);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      const Rect.fromLTWH(
        0,
        0,
        LabelLayout.labelWidth,
        LabelLayout.headerHeight,
      ),
      Paint(),
    );
    final ink = Paint()..color = Colors.black;
    for (final bar in bars) {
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
    final picture = recorder.endRecording();
    final square = await picture.toImage(pixels, pixels);
    picture.dispose();
    image.dispose();
    try {
      final bytes = await square.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('无法绘制标签');
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    } finally {
      square.dispose();
    }
  }
}

class ResidentLabelDocument {
  ResidentLabelDocument._(this.labels, this.pdf);
  final List<LabelArtwork> labels;
  final Uint8List pdf;

  static Future<ResidentLabelDocument> generate(List<LabelOrder> order) async {
    if (order.isEmpty) throw const FormatException('请至少选择一位长者。');
    final encoder = Barcode.code128();
    final labels = <LabelArtwork>[];
    for (final item in order) {
      if (item.copies < 1 || item.copies > 999) {
        throw const FormatException('每位长者的份数须为 1 至 999。');
      }
      if (item.barcode.isEmpty || !encoder.isValid(item.barcode)) {
        throw FormatException('${item.name}的条码无法用于标签。');
      }
      final bars = encoder
          .make(
            item.barcode,
            width: LabelLayout.barWidth,
            height: LabelLayout.barHeight,
            drawText: false,
          )
          .whereType<BarcodeBar>()
          .where((bar) => bar.black)
          .toList();
      final face = LabelArtwork(await _header(item.name, item.bed), bars);
      labels.addAll(List.filled(item.copies, face));
    }
    return ResidentLabelDocument._(labels, await compute(_writePdf, labels));
  }
}

// Embed the same CJK lettering in preview and PDF, even on a computer without CJK fonts.
// Only the two text lines are rasterized (508 dpi); all printed barcode bars remain vector.
Future<Uint8List> _header(String name, String bed) async {
  const scale = 20.0;
  const width = LabelLayout.labelWidth * scale;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(Colors.white, BlendMode.src);
  void line(String text, double baseline) {
    if (text.isEmpty) return;
    final painter = TextPainter(
      text: TextSpan(
        text: text.replaceAll(RegExp(r'[\r\n]+'), ' '),
        style: const TextStyle(
          fontFamily: 'NotoSansSC',
          fontWeight: FontWeight.w600,
          fontSize: LabelLayout.fontPoints / PdfPageFormat.mm * scale,
          color: Colors.black,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final fit = math.min(1.0, (width - scale) / painter.width);
    canvas.save();
    canvas.translate((width - painter.width * fit) / 2, baseline * scale);
    canvas.scale(fit);
    painter.paint(
      canvas,
      Offset(
        0,
        -painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
      ),
    );
    canvas.restore();
    painter.dispose();
  }

  line(name, 4.7 * LabelLayout.artworkScale);
  line(bed, 10.3 * LabelLayout.artworkScale);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    width.toInt(),
    (LabelLayout.headerHeight * scale).toInt(),
  );
  picture.dispose();
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('无法绘制标签文字');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<Uint8List> _writePdf(List<LabelArtwork> labels) async {
  const mm = PdfPageFormat.mm;
  const pageFormat = PdfPageFormat(
    LabelLayout.width * mm,
    LabelLayout.height * mm,
  );
  final doc = PdfDocument();
  final headers = <LabelArtwork, PdfImage>{};
  for (var start = 0; start < labels.length; start += LabelLayout.perPage) {
    final canvas = PdfPage(doc, pageFormat: pageFormat).getGraphics();
    for (
      var i = start;
      i < math.min(start + LabelLayout.perPage, labels.length);
      i++
    ) {
      final face = labels[i];
      final at = LabelLayout.origin(i);
      final x = at.dx * mm;
      final top = (LabelLayout.height - at.dy - LabelLayout.artworkTop) * mm;
      final header = headers.putIfAbsent(
        face,
        () => PdfImage.file(doc, bytes: face.header),
      );
      canvas.drawImage(
        header,
        x,
        top - LabelLayout.headerHeight * mm,
        LabelLayout.labelWidth * mm,
        LabelLayout.headerHeight * mm,
      );
      canvas.setFillColor(PdfColors.black);
      for (final bar in face.bars) {
        canvas.drawRect(
          x + (LabelLayout.barLeft + bar.left) * mm,
          top - (LabelLayout.barTop + bar.bottom) * mm,
          bar.width * mm,
          bar.height * mm,
        );
      }
      canvas.fillPath();
    }
  }
  return doc.save();
}
