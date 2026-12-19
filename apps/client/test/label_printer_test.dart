import 'package:flutter_test/flutter_test.dart';
import 'package:niimbot_print/niimbot_print.dart';
import 'package:pillxai_client/data/label_printer.dart';
import 'package:pillxai_client/data/resident_labels.dart';

class TestPrinterSdk extends Fake implements NiimbotPrint {
  int submitted = 0;
  int? failAt;
  @override
  Future<bool> isConnected() async => true;

  @override
  Future<void> onStartPrint({
    required List<NiimbotPrintElement> elements,
    NiimbotLabelLayout layout = const NiimbotLabelLayout(),
    NiimbotPrintErrorCallback? onError,
    required NiimbotResultCallback onResult,
  }) async {
    expect(layout.size.width, 22);
    expect(layout.size.height, 22);
    expect(elements.single, isA<NiimbotImageElement>());
    submitted++;
    onResult(submitted != failAt, 'test receipt');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('prints each copy serially; stops on an uncertain receipt and supports stopping between labels', () async {
    final document = await ResidentLabelDocument.generate([
      (name: '陈明华', bed: '2101', barcode: '008101', copies: 2),
      (name: '林秀英', bed: '', barcode: '008102', copies: 3),
    ]);
    final sdk = TestPrinterSdk();
    final printer = LabelPrinter(sdk);
    final counts = <int>[];
    await printer.printBatch(
      document.labels,
      confirmed: counts.add,
      stopped: () => false,
    );
    expect(counts, [1, 2, 3, 4, 5]);
    counts.clear();
    sdk.submitted = 0;
    sdk.failAt = 3;
    await expectLater(
      printer.printBatch(
        document.labels,
        confirmed: counts.add,
        stopped: () => false,
      ),
      throwsA(isA<SubmittedLabelException>()),
    );
    expect(counts, [1, 2]);
    expect(sdk.submitted, 3);
    expect(printer.busy, isFalse);
    counts.clear();
    await printer.printBatch(
      document.labels,
      confirmed: counts.add,
      stopped: () => counts.isNotEmpty,
    );
    expect(counts, [1]);
    expect(sdk.submitted, 4);
  });
}
