import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pillxai_client/data/terminal_host_native.dart';

void main() {
  test(
    'Windows execution isolate reopens the same terminal identity',
    () async {
      final dir = await Directory.systemTemp.createTemp('pillxa-terminal-ci-');
      addTearDown(() => dir.delete(recursive: true));
      Future<String> startAndClose() async {
        final host = NativeTerminalHost(dataDirectory: dir.path);
        try {
          await host.initialize();
          final view = await host.command('view') as Map;
          expect(view['platform'], 'windows');
          expect(view['state']['phase'], 'idle');
          expect(view['state']['connected'], false);
          return view['terminal_id'] as String;
        } finally {
          await host.close();
        }
      }

      final identity = await startAndClose();
      expect(identity, isNotEmpty);
      expect(await startAndClose(), identity);
    },
    skip: !Platform.isWindows,
  );
}
