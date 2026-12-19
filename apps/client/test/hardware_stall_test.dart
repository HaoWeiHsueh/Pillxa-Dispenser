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
  bool lost = false;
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
    if (lost) throw const DeviceDisconnected();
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

class _PanelController extends TerminalController {
  _PanelController(TerminalSession session)
    : super(BackendConnection(), _Host(session));
  void refresh(ExecutionEngine engine) {
    view = engine.view();
    notifyListeners();
  }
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

  test('07 button bursts are per motor, not permission to resume', () async {
    await prepare();
    await rx('stalled:2\r\nstalled:3\r\nunsta');
    await rx('lled:2\r\n');
    final first = engine.stallNotices.first;
    expect(first['unverified'], true);
    await engine.confirmStallNotice(first['id'], release: false);
    await rx('unstalled:3\r\n' + 'unstalled:2\r\n' * 5);
    expect(engine.stallNotices.first['seen'], true);
    expect(engine.stallNotices.last['unverified'], true);
    await rx('unstalled:2\r\n');
    expect(engine.stallNotices.first['seen'], false);
    expect(engine.stallNotices.first['id'], isNot(first['id']));
    await rx('stalled:2\r\nunstalled:2\r\n');
    expect(engine.stallNotices.last['motor'], 2);
    expect(engine.stallNotices.last['unverified'], true);
    expect(engine.state.stalledMotors, containsAll([2, 3]));
    expect(reports(), isEmpty);
  });

  test(
    'standalone button report is visible but never releases anything',
    () async {
      await prepare();
      await rx('unstalled:1\nunstalled:2:9\nunstall\nunstalled:3x\n');
      expect(reports(), isEmpty);
      await rx('unstalled:3\r\n' * 6);
      expect(reports().single['standalone'], true);
      expect(reports().single['cleared'], isNot(true));
      expect(engine.state.stalledMotors, isEmpty);
      await engine.confirmStallNotice(reports().single['id'], release: false);
      expect(reports(), isEmpty);
    },
  );

  test(
    'a later button press after a partial burst reopens the notice',
    () async {
      final db = ExecutionJournal(':memory:');
      addTearDown(db.close);
      var time = DateTime.utc(2026);
      engine = ExecutionEngine(db, now: () => time);
      wire = _Wire();
      await engine.connect(wire);
      await rx('stalled:2\nunstalled:2\n');
      final id = engine.stallNotices.single['id'];
      await engine.confirmStallNotice(id, release: false);
      time = time.add(const Duration(milliseconds: 200));
      await rx('unstalled:2\n');
      expect(engine.stallNotices.single['seen'], true);
      time = time.add(const Duration(milliseconds: 700));
      await rx('unstalled:2\n');
      expect(engine.stallNotices.single['seen'], false);
      expect(wire.writes, 0);
    },
  );

  test('repeat alarms reopen, legacy clear remains advisory', () async {
    await prepare();
    await rx('stall2\n');
    final alarm = engine.stallNotices.single['id'];
    await engine.confirmStallNotice(alarm, release: false);
    await rx('stalled:2\nstall_cleared:3\n');
    final repeated = engine.stallNotices.single;
    expect(repeated['seen'], false);
    expect(repeated['id'], isNot(alarm));
    expect(repeated['repeat'], 2);
    await rx('stall_cleared:2\r\n');
    final advisory = engine.stallNotices.single;
    expect(advisory['unverified'], true);
    expect(advisory['seen'], false);
    expect(advisory['alarm_id'], repeated['id']);
    expect(engine.state.stalledMotors, [2]);
    await engine.confirmStallNotice(advisory['id'], release: false);
    await rx('stall_cleared:2\n');
    expect(engine.stallNotices.single['seen'], true);
    await rx('stalled:2\n');
    expect(engine.stallNotices.single['seen'], false);
    expect(engine.stallNotices.single['unverified'], isNot(true));
    expect(reports(), isEmpty);
  });

  test(
    'lost Bluetooth preserves the alarm only for the affected dispenser',
    () async {
      await prepare();
      await rx('stalled:3:45\n');
      wire.lost = true;
      await engine.tick();
      expect(engine.state.connected, isFalse);
      expect(engine.state.stalledMotors, [3]);
      expect(
        (engine.view()['stall_notices'] as List).single['awaiting_sync'],
        true,
      );
      wire.lost = false;
      engine.journal.setSetting('connection', {'device_id': 'other'});
      await engine.connect(wire);
      expect(engine.stallNotices, isEmpty);
      expect(engine.state.stalledMotors, isEmpty);
      await rx('stall_cleared:3:45\n');
      expect(reports(), isEmpty);
      await engine.disconnect();
      engine.journal.setSetting('connection', null);
      await engine.connect(wire);
      expect(engine.state.stalledMotors, [3]);
      await rx('stall_cleared:3:45\n');
      expect(reports(), isEmpty);
      await rx('stalled:3:45\nstall_cleared:3:45\n');
      expect(reports().single['motor'], 3);
    },
  );

  test('buffered alarms require live replay before a release', () async {
    await prepare();
    await engine.disconnect();
    wire.input = 'stalled:2:19\n';
    await engine.connect(wire);
    await rx('stall_cleared:2:19\n');
    expect(engine.state.stalledMotors, [2]);
    await rx('stalled:2:19\nstall_cleared:2:19\n');
    expect(engine.state.stalledMotors, isEmpty);
  });

  test('a short message cannot downgrade a numbered incident', () async {
    await prepare();
    await rx('stalled:2:16\nstalled:2\nstall_cleared:2\n');
    expect(engine.stallNotices.single['incident'], 16);
    expect(engine.stallNotices.single['unverified'], true);
    expect(engine.state.stalledMotors, [2]);
    await rx('stall_cleared:2:15\n');
    expect(reports(), isEmpty);
    await rx('stall_cleared:2:16\n');
    expect(reports().single['cleared'], true);
    expect(reports().single['unverified'], false);
    expect(engine.state.stalledMotors, isEmpty);
  });

  test('a new engine restores pending faults but not a stale clear', () async {
    await prepare();
    await rx('stalled:2:73\n');
    await engine.disconnect();
    engine = ExecutionEngine(engine.journal);
    expect(engine.state.stalledMotors, [2]);
    await engine.connect(wire);
    await rx('stall_cleared:2:73\n');
    expect(engine.stallNotices.single['incident'], 73);
    await rx('stalled:2:73\nstall_cleared:2:73\n');
    expect(reports().single['motor'], 2);
  });

  for (final numbered in [true, false]) {
    testWidgets('dialog updates in place for numbered=$numbered', (t) async {
      await prepare();
      t.view.physicalSize = const Size(2200, 1440);
      t.view.devicePixelRatio = 1.875;
      addTearDown(t.view.reset);
      final controller = _PanelController(session);
      addTearDown(controller.backend.dispose);
      addTearDown(controller.dispose);
      final suffix = numbered ? ':14' : '';
      await rx('stalled:2$suffix\nstalled:3:25\n');
      controller.refresh(engine);
      final original = engine.stallNotices.first;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => MotorStallDialog(
                    terminal: controller,
                    notice: original,
                    handsFree: false,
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
      final dialog = t.state(find.byType(MotorStallDialog));
      expect(find.text('2 号电机堵转'), findsOneWidget);
      expect(find.textContaining('等待设备上报'), findsOneWidget);
      expect(find.textContaining('3 号电机也有'), findsOneWidget);
      await rx(numbered ? 'stall_cleared:2$suffix\n' : 'unstalled:2\r\n');
      controller.refresh(engine);
      await t.pumpAndSettle();
      expect(t.state(find.byType(MotorStallDialog)), same(dialog));
      expect(find.text(numbered ? '2 号电机堵转已解除' : '2 号电机状态待核对'), findsOneWidget);
      await t.tap(find.text('知道了'));
      await t.pumpAndSettle();
      expect(find.byType(MotorStallDialog), findsNothing);
      expect(reports(), isEmpty);
      expect(engine.state.stalledMotors, numbered ? [3] : [2, 3]);
    });
  }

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
                    handsFree: false,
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
  for (final numbered in [false, true]) {
    testWidgets(
      'Test waits for hardware, then auto-hides the report (numbered=$numbered)',
      (t) async {
        await prepare();
        final controller = _PanelController(session);
        addTearDown(controller.backend.dispose);
        addTearDown(controller.dispose);
        await rx(numbered ? 'stalled:3:18\n' : 'stalled:3\r\n');
        controller.refresh(engine);
        final original = engine.stallNotices.single;
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => MotorStallDialog(
                      terminal: controller,
                      notice: original,
                      handsFree: true,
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
        await t.pump(const Duration(seconds: 6));
        expect(find.text('3 号电机堵转'), findsOneWidget);
        expect(find.textContaining('按下设备上的实体解除按钮'), findsOneWidget);
        expect(find.byType(FilledButton), findsNothing);
        await t.tapAt(const Offset(4, 4));
        await t.pump();
        expect(find.byType(AlertDialog), findsOneWidget);
        await rx(numbered ? 'stall_cleared:3:18\n' : 'unstalled:3\r\n' * 6);
        controller.refresh(engine);
        await t.pump();
        expect(
          find.text(numbered ? '3 号电机堵转已解除' : '3 号电机状态核对'),
          findsOneWidget,
        );
        expect(find.byType(FilledButton), findsNothing);
        await t.pump(const Duration(milliseconds: 2900));
        expect(find.byType(AlertDialog), findsOneWidget);
        await t.pump(const Duration(milliseconds: 200));
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(engine.state.stalledMotors, numbered ? isEmpty : equals([3]));
        if (!numbered) {
          expect(engine.stallNotices.single['seen'], true);
          await rx('stalled:3\n');
          expect(engine.stallNotices.single['seen'], false);
        }
      },
    );
  }
}
