import 'dart:io';

import 'package:pillxai_device_runtime/device_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('SQLite reopens an unfinished session without inventing an outcome', () {
    final directory = Directory.systemTemp.createTempSync('pillxa-journal-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/journal.sqlite';
    final original = DiagnosticJournal(path);
    final session = original.beginSession(mode: 'test', device: 'simulated');
    original.record(session, 'observation', {'count': 2});
    original.close();
    final reopened = DiagnosticJournal(path);
    addTearDown(reopened.close);
    expect(reopened.sessions().single['outcome'], 'open');
    expect(reopened.sessions().single['ended_at'], isNull);
    expect(reopened.readEvents(session).single['payload'], {'count': 2});
  });
}
