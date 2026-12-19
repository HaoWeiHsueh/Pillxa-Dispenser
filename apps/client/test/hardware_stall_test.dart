import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillxai_client/data/backend_connection.dart';
import 'package:pillxai_client/data/terminal_controller.dart';
import 'package:pillxai_client/data/terminal_host.dart';
import 'package:pillxai_client/screens/motor_stall_dialog.dart';
import 'package:pillxai_device_runtime/device_runtime.dart';
import 'package:pillxai_execution_core/execution_core.dart';

class _Wire implements DeviceTransport {
  String input = '';
  int writes = 0;
  @override
  Future<void> open() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> write(Uint8List bytes) async {
    writes++;
  }

  @override
  Future<Uint8List> read() async {
    final b = Uint8List.fromList(input.codeUnits);
    input = '';
    return b;
  }
}

class _Host extends Fake implements TerminalHost {
  _Host(this.session);
  final TerminalSession session;
  @override
  bool get supported => false;
  @override
  Future<dynamic> command(
    String command, [
    Map<String, dynamic> data = const {},
  ]) => session.command(command, data);
}

void main() {
  late _Wire wire;
  late ExecutionEngine engine;
  late TerminalSession session;
  List reports() => engine.view()['stall_reports'] as List;
  Future<void> rx(String input) async {
    wire.input = input;
    await engine.tick();
  }

  Future<void> prepare() async {
    wire = _Wire();
    final journal = ExecutionJournal(':memory:');
    addTearDown(journal.close);
    session = TerminalSession(
      journal: journal,
      hardwareTransport: (_) => wire,
      ports: () => [],
      publish: (_) {},
      platform: 'android',
    );
    engine = session.engine;
    await engine.connect(wire);
    addTearDown(() => expect(wire.writes, 0));
  }

  test('legacy alarms are visible but never released by software or generic responses', () async {
    await prepare();
    await rx('stalled:2\nstall3\n');
    final id = engine.stallNotices.first['id'];
    await expectLater(
      session.command('release_stall', {'motor': 2}),
      throwsStateError,
    );
    await expectLater(
      session.command('confirm_stall_notice', {'id': id, 'release': true}),
      throwsStateError,
    );
    await engine.confirmStallNotice(id, release: false);
    await rx('ACK\nDONE\nstall_cleared:2\nstall_cleared:2:1\n');
    expect(engine.state.stalledMotors, containsAll([2, 3]));
    expect(reports(), isEmpty);
  });

  test('two motors, fragments, delayed and duplicate messages', () async {
    await prepare();
    await rx('stalled:2:1\r\nstalled:3:2\nstalled:2:1\n');
    expect(engine.stallNotices.length, 2);
    await rx(
      'stall_cleared:3:1\nstall_cleared:2:2\nstall_cleared:2:01\nstall_cleared:2:1',
    );
    expect(reports(), isEmpty);
    await rx('\r\n');
    expect(engine.state.stalledMotors, [3]);
    expect(reports().single['motor'], 2);
    await rx('stall_cleared:2:1\nstalled:2:1\n');
    expect(engine.state.stalledMotors, [3]);
    await rx('stalled:2:3\nstalled:2:1\nstall_cleared:2:1\n');
    expect(reports(), isEmpty);
    expect(engine.state.stalledMotors, containsAll([2, 3]));
    engine.state.phase = ExecutionPhase.handlingStall;
    await rx('stall_cleared:3:2\n');
    expect(engine.state.phase, ExecutionPhase.handlingStall);
    await rx('stall_cleared:2:3\n');
    expect(engine.state.phase, ExecutionPhase.recovery);
    expect(engine.state.stalledMotors, isEmpty);
    expect(reports(), hasLength(2));
  });

  test(
    'reconnect requires fresh confirmation of outstanding incident',
    () async {
      await prepare();
      await rx('stalled:3:42\n');
      await engine.disconnect();
      wire.input = 'stall_cleared:3:42\n';
      await engine.connect(wire);
      await rx('stall_cleared:3:42\n');
      expect(engine.state.stalledMotors, [3]);
      await rx('stalled:3:42\nstall_cleared:3:42\n');
      expect(engine.state.stalledMotors, isEmpty);
      expect(reports().single['motor'], 3);
    },
  );

  test(
    'truncated, malformed and reset-era releases cannot dismiss the alarm',
    () async {
      await prepare();
      await rx('stalled:2:7\n');
      await rx(
        'stall_cleared:2:7x\nstall_cleared:2:4294967296\nstall_cleared:2:7 \n',
      );
      expect(engine.state.stalledMotors, [2]);
      await rx('machine init\nstall_cleared:2:7\n');
      expect(engine.state.stalledMotors, [2]);
      await rx('stalled:2:7\nstall_cleared:2:7\n');
      expect(engine.state.stalledMotors, isEmpty);
      await engine.disconnect();
      await engine.connect(wire);
      await rx('stalled:2:7\nstall_cleared:2:7\n');
      expect(reports(), isEmpty);
      expect(engine.stallNotices, isEmpty);
    },
  );

  test(
    'a second incident stays blocked after dismissing the first result',
    () async {
      await prepare();
      await rx('stalled:2:9\nstalled:3:9\nstall_cleared:2:9\n');
      await session.command('confirm_stall_notice', {
        'id': reports().single['id'],
      });
      expect(engine.state.stalledMotors, [3]);
      expect(engine.stallNotices.single['motor'], 3);
      expect(reports(), isEmpty);
      await rx('stall_cleared:3:9\n');
      expect(reports().single['motor'], 3);
    },
  );

  testWidgets(
    'tablet shows hardware guidance, then an independent cleared notice',
    (t) async {
      await prepare();
      t.view.physicalSize = const Size(2200, 1440);
      t.view.devicePixelRatio = 1.875;
      addTearDown(t.view.reset);
      final controller = TerminalController(
        BackendConnection(),
        _Host(session),
      );
      addTearDown(controller.backend.dispose);
      addTearDown(controller.dispose);
      await rx('stalled:3:9\n');
      controller.view = engine.view();
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  barrierDismissible: false,
                  builder: (_) => MotorStallDialog(
                    terminal: controller,
                    notice: engine.stallNotices.isNotEmpty
                        ? engine.stallNotices.single
                        : reports().single,
                  ),
                ),
                child: const Text('show'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('show'));
      await t.pumpAndSettle();
      expect(find.text('3 号电机堵转'), findsOneWidget);
      expect(find.textContaining('实体按钮'), findsOneWidget);
      expect(find.textContaining('暂无按钮位置照片'), findsOneWidget);
      await t.tap(find.text('收起提示'));
      await t.pumpAndSettle();
      expect(controller.error, isNull);
      expect(controller.busy, isFalse);
      expect(engine.stallNotices.single['seen'], isTrue);
      await rx('stall_cleared:3:9\n');
      controller.view = engine.view();
      await t.tap(find.text('show'));
      await t.pumpAndSettle();
      expect(find.text('3 号电机堵转已解除'), findsOneWidget);
      await t.tap(find.text('知道了'));
      await t.pumpAndSettle();
      expect(reports(), isEmpty);
    },
  );
}
