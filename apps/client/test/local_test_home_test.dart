import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pillxai_client/data/terminal_host.dart';
import 'package:pillxai_client/main.dart';
import 'package:pillxai_client/screens/login_page.dart';

class _LocalHost extends Fake implements TerminalHost {
  final events = StreamController<Map<String, dynamic>>.broadcast();
  final calls = <String>[];
  @override
  Stream<Map<String, dynamic>> get updates => events.stream;
  @override
  Future<void> initialize() async {}
  Map<String, dynamic> view(String id) => {
    'platform': 'android',
    'stall_notices': [
      {'id': id, 'motor': 3, 'unverified': true, 'seen': true},
    ],
  };
  @override
  Future<dynamic> command(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    calls.add(command);
    if (command == 'view') return view('A');
    if (command == 'ports')
      return [
        {'name': 'Pillxa Dispenser 07', 'address': 'AA:BB:CC:DD:EE:FF'},
      ];
    throw StateError(command);
  }
}

void main() {
  testWidgets(
    'Local Test starts without credentials and dismisses only the current banner',
    (tester) async {
      final host = _LocalHost();
      addTearDown(host.events.close);
      await tester.pumpWidget(PillxaiApp(terminalHost: host));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsNothing);
      expect(find.text('Pillxa Dispenser 07'), findsOneWidget);
      await tester.tap(find.byTooltip('隐藏本次提示'));
      await tester.pumpAndSettle();
      host.events.add(host.view('A'));
      await tester.pumpAndSettle();
      expect(find.textContaining('堵转保护'), findsNothing);
      host.events.add(host.view('B'));
      await tester.pumpAndSettle();
      expect(find.textContaining('堵转保护'), findsOneWidget);
      expect(host.calls, ['view', 'ports']);
    },
    skip: !const bool.fromEnvironment('PILLXA_LOCAL_TEST'),
  );
}
