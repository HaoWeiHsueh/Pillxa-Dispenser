import 'dart:async';
import 'dart:convert';

import 'package:pillxai_api_client/api.dart' as api;
import 'package:pillxai_execution_core/execution_core.dart';

import 'execution_engine.dart';
import 'execution_journal.dart';
import 'machine_simulator.dart';

/// Serialized commands and ticks shared by Windows and Android hosts.
/// Platforms supply transport only; they never advance the task themselves.
class TerminalSession {
  TerminalSession({
    required this.journal,
    required this.hardwareTransport,
    required this.ports,
    required this.publish,
    required this.platform,
  }) : engine = ExecutionEngine(journal);

  final ExecutionJournal journal;
  final ExecutionEngine engine;
  final DeviceTransport Function(Map<String, dynamic>) hardwareTransport;
  final FutureOr<List<Object?>> Function() ports;
  final void Function(Map<String, dynamic>) publish;
  final String platform;
  Future<void> _queue = Future.value();
  Timer? _timer;
  bool _polling = false;
  bool _closed = false;
  bool _appClosing = false;

  bool get _waitingForEmptyTray =>
      engine.identifying || (engine.active && !engine.state.permitted);

  Future<void> _closeEmptyTray() async {
    final state = engine.state;
    if (_appClosing &&
        engine.active &&
        state.openPurpose == 'change' &&
        state.connected &&
        state.pending == null &&
        [
          ExecutionPhase.ready,
          ExecutionPhase.recognizing,
        ].contains(state.phase)) {
      await engine.exitDuringBatch(engine.task!.id, state.batch, false);
      return;
    }
    if (!_appClosing ||
        !_waitingForEmptyTray ||
        !state.connected ||
        state.pending != null ||
        state.trayPresent ||
        state.uid != null ||
        state.barcode != null ||
        state.stalledMotors.isNotEmpty ||
        ![
          ExecutionPhase.recognizing,
          ExecutionPhase.ready,
        ].contains(state.phase)) {
      return;
    }
    if (engine.identifying) {
      await engine.closeIdentification();
    } else {
      await engine.cancelPreparation();
    }
  }

  String _previous = '';
  api.TaskView? _publishedTask;

  Map<String, dynamic> view({bool includeTask = true}) => {
    ...engine.view(includeTask: includeTask),
    'platform': platform,
    'last_connected_device': journal.setting('last_connected_device'),
    'update_lock': journal.setting('update_lock'),
  };

  void _publish() {
    final encoded = jsonEncode(view(includeTask: false));
    if (encoded == _previous && identical(_publishedTask, engine.task)) return;
    _previous = encoded;
    _publishedTask = engine.task;
    publish({
      ...jsonDecode(encoded) as Map<String, dynamic>,
      'task': engine.task == null ? null : jsonDecode(jsonEncode(engine.task)),
    });
  }

  void start() {
    if (_closed) throw StateError('执行宿主已关闭。');
    _timer ??= Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (_polling || _closed) return;
      _polling = true;
      _enqueue(() async {
        try {
          await engine.tick();
          await _closeEmptyTray();
        } finally {
          _polling = false;
        }
      }).catchError((Object error) {
        publish({'worker_error': error.toString()});
      });
    });
    _publish();
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _queue.then((_) async {
      if (_closed) throw StateError('执行宿主已关闭。');
      try {
        return await action();
      } finally {
        if (!_closed) _publish();
      }
    });
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<Object?> command(
    String operation, [
    Map<String, dynamic> data = const {},
  ]) => _enqueue(() async {
    if (_appClosing &&
        engine.state.connected &&
        engine.state.phase != ExecutionPhase.recovery &&
        engine.state.stalledMotors.isEmpty &&
        ![
          'view',
          'app_exit',
          'pending',
          'acknowledge',
          'shutdown',
          'task_photos',
          'sim_remove',
          'sim_insert',
        ].contains(operation)) {
      throw StateError('正在关闭软件，请等待设备完成。');
    }
    // Durable and serialized with claims/device commands, not a UI-only check.
    if (journal.setting('update_lock') != null &&
        ![
          'view',
          'ports',
          'pending',
          'acknowledge',
          'update_unlock',
        ].contains(operation)) {
      throw StateError('正在安装更新，请先完成或取消安装。');
    }
    if (engine.cleaning &&
        const {
          'configure',
          'claim_intent',
          'open_identification',
          'attach',
          'begin',
          'begin_next',
          'pause',
          'resume',
          'gate',
          'review_skip',
          'skip',
          'app_exit',
          'shutdown',
          'update_lock',
          'stop',
          'discard',
        }.contains(operation)) {
      throw StateError('请先停止清理转盘。');
    }
    switch (operation) {
      case 'set_cleaning':
        await engine.setCleaning(data['enabled'] as bool);
      case 'app_exit':
        if (data.containsKey('connected') &&
            (data['connected'] != engine.state.connected ||
                (engine.active && data['task_id'] != engine.task!.id))) {
          throw StateError('当前连接或任务已变化，请重新核对后关闭。');
        }
        if (_appClosing && engine.state.phase != ExecutionPhase.recovery) {
          return null;
        }
        if (engine.storageFailed) throw StateError('本机记录保存失败，请核对现场。');
        if (engine.state.connected &&
            (engine.state.phase == ExecutionPhase.recovery ||
                engine.state.stalledMotors.isNotEmpty)) {
          throw StateError('请先核对设备现场或处理堵转，再关闭软件。');
        }
        if (engine.state.connected && journal.setting('claim_intent') != null) {
          throw StateError('请先核对待确认的领取请求。');
        }
        if (engine.state.connected &&
            engine.active &&
            engine.state.permitted &&
            !(engine.state.phase == ExecutionPhase.changingTray &&
                engine.state.openPurpose == 'change') &&
            ![
              ExecutionPhase.collecting,
              ExecutionPhase.closing,
              ExecutionPhase.completed,
              ExecutionPhase.cancelled,
            ].contains(engine.state.phase)) {
          await engine.exitDuringBatch(
            data['task_id'] as String,
            data['batch'] as int,
            data['manual'] as bool,
          );
        }
        _appClosing = true;
        await _closeEmptyTray();
      case 'update_lock':
        await engine.tick();
        if (engine.active ||
            journal.active() != null ||
            journal.setting('claim_intent') != null ||
            journal.totalPendingCount != 0 ||
            engine.storageFailed ||
            engine.state.trayPresent ||
            engine.state.uid != null ||
            engine.state.barcode != null ||
            engine.state.pending != null ||
            engine.state.phase != ExecutionPhase.idle) {
          throw StateError('请先完成任务、取盒收仓和结果同步，再安装更新。');
        }
        final token = data['token'];
        if (token is! String || token.isEmpty) throw ArgumentError('缺少安装标识。');
        journal.setSetting('update_lock', token);
        await engine.disconnect();
      case 'update_unlock':
        if (journal.setting('update_lock') != data['token']) {
          throw StateError('安装标识不匹配，保留更新锁。');
        }
        journal.setSetting('update_lock', null);
      case 'view':
        return jsonDecode(jsonEncode(view()));
      case 'task_photos':
        return engine.task?.id == data['task_id']
            ? journal.photos(data['task_id'] as String)
            : {};
      case 'dismiss_disconnect_notice':
        final notice = journal.setting('disconnect_notice') as Map?;
        if (notice?['task_id'] == data['task_id']) {
          journal.setSetting('disconnect_notice', null);
        }
      case 'ports':
        return await ports();
      case 'configure':
        if (engine.active ||
            engine.identifying ||
            journal.setting('claim_intent') != null) {
          throw StateError('任务未结束，不能更换连接配置。');
        }
        if (engine.state.connected) await engine.disconnect();
        final previous = journal.setting('connection') as Map?;
        final devicePorts = Map<String, dynamic>.from(
          previous?['device_ports'] as Map? ?? {},
        );
        if (previous?['device_id'] case final String id) {
          devicePorts[id] = previous?['port'];
        }
        if (data['device_id'] case final String id) {
          devicePorts[id] = data['port'];
        }
        final config = {...data, 'device_ports': devicePorts};
        final portDevices = Map<String, dynamic>.from(
          previous?['port_devices'] as Map? ?? {},
        );
        if (data['port_identity'] case final String identity) {
          portDevices[identity] = data['device_id'];
        }
        if (portDevices.isNotEmpty) config['port_devices'] = portDevices;
        if (platform == 'windows' && data['device_id'] is String) {
          final transports = Map<String, dynamic>.from(
            previous?['device_transports'] as Map? ?? {},
          );
          final deviceId = data['device_id'] as String;
          if (data['transport'] != null) {
            transports[deviceId] = data['transport'];
          } else if (previous?['device_id'] != deviceId ||
              previous?['port'] != data['port'] ||
              data['mode'] != 'hardware') {
            transports.remove(deviceId);
          }
          config['device_transports'] = transports;
        }
        journal.setSetting('connection', config);
      case 'connect':
        final config = Map<String, dynamic>.from(
          journal.setting('connection') as Map? ?? {},
        );
        if (config.isEmpty) throw StateError('请先选择要连接的摆药机。');
        await engine.connect(
          config['mode'] == 'simulator'
              ? MachineSimulator(uid: config['uid'] as String? ?? 'A1B2C3D4')
              : hardwareTransport(config),
        );
        journal.setSetting('last_connected_device', config['device_id']);
      case 'disconnect':
        await engine.disconnect();
      case 'open_identification':
        await engine.openForIdentification();
      case 'close_identification':
        await engine.closeIdentification();
      case 'claim_intent':
        if (data['scan_barcode'] != null || data['scan_uid'] != null) {
          await engine.tick();
          if (!engine.identifying ||
              !engine.state.connected ||
              engine.state.phase != ExecutionPhase.recognizing ||
              engine.state.barcode != data['scan_barcode'] ||
              engine.state.uid != data['scan_uid']) {
            throw StateError('药盒已变化，请重新扫描并核对。');
          }
        }
        journal.setSetting('claim_intent', data.isEmpty ? null : data);
      case 'attach':
        await engine.attach(api.TaskView.fromJson(data)!);
      case 'begin':
        await engine.begin(api.TaskView.fromJson(data)!);
      case 'continue_tray':
        await engine.continueTray();
      case 'cancel_preparation':
        await engine.cancelPreparation();
      case 'pause':
        await engine.pause();
      case 'retry_collection':
        await engine.retryCollection(
          data['task_id'] as String,
          data['batch'] as int,
        );
      case 'review_skip':
        await engine.reviewSkip(
          data['task_id'] as String,
          data['batch'] as int,
        );
      case 'confirm_count_review':
        await engine.confirmCountReview(
          data['task_id'] as String,
          data['batch'] as int,
        );
      case 'skip':
        await engine.confirmSkip(
          data['task_id'] as String,
          data['batch'] as int,
          manual: data['manual'] == true,
        );
      case 'begin_next':
        await engine.beginNextBatch(
          data['task_id'] as String,
          data['batch'] as int,
        );
      case 'resume':
        await engine.resume(
          physicalProgressRetained: data['confirmed'] == true,
        );
      case 'gate':
        await engine.setGate((data['value'] as num).toDouble());
      case 'release_stall':
        await engine.releaseStall(data['motor'] as int);
      case 'confirm_stall_notice':
        await engine.confirmStallNotice(
          data['id'] as String,
          release: data['release'] == true,
        );
      case 'stop':
        await engine.stopForCancel();
      case 'cancel':
        await engine.confirmCancelled();
      case 'discard':
        await engine.requestDiscard();
      case 'discarded':
        engine.finishDiscard();
      case 'pending':
        return engine.task == null ? [] : journal.pending(engine.task!.id);
      case 'acknowledge':
        engine.acknowledge(
          data['sequence'] as int,
          taskState: api.TaskState.fromJson(data['task_state']),
          learningResults: data['learning_results'] == null
              ? null
              // In-process Android calls can contain nested SDK model objects.
              // Normalize them as on the serialized platform command boundary.
              : api.LearningResult.listFromJson(
                  jsonDecode(jsonEncode(data['learning_results'])),
                ),
        );
      case 'sim_remove':
      case 'sim_insert':
        if (engine.transport is! MachineSimulator) {
          throw StateError('仅模拟机可注入操作。');
        }
        final simulator = engine.transport as MachineSimulator;
        if (operation == 'sim_remove') {
          simulator.removeTray();
        } else {
          simulator.insertTray(data['uid'] as String);
        }
      case 'shutdown':
        final state = engine.state;
        final canExit =
            _appClosing &&
            (!state.connected ||
                [
                  ExecutionPhase.completed,
                  ExecutionPhase.cancelled,
                ].contains(state.phase));
        if (!canExit &&
            (engine.active ||
                engine.identifying ||
                journal.setting('claim_intent') != null)) {
          throw StateError('任务尚未结束。');
        }
        if (state.connected) {
          await engine.disconnect();
        } else {
          await engine.transport?.close();
        }
        _timer?.cancel();
        journal.close();
        _closed = true;
      default:
        throw ArgumentError('Unknown terminal operation: $operation');
    }
    return null;
  });
}
