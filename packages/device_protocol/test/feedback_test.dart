import 'dart:convert';

import 'package:pillxai_device_protocol/device_protocol.dart';
import 'package:pillxai_execution_core/execution_core.dart';
import 'package:test/test.dart';

void main() {
  test('a fragmented cumulative count stays distinct from FINISH', () {
    final decoder = FeedbackDecoder();
    expect(decoder.add(utf8.encode('number:28, wid')), isEmpty);
    final events = decoder.add(utf8.encode('th:1.5\r\nmachine_state:FINISH\n'));
    expect(events.map((event) => event.kind), [
      DeviceEventKind.count,
      DeviceEventKind.batchFinished,
    ]);
    expect(events.first.count, 28);
    expect(decoder.finish(), isNull);
  });
}
