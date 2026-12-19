import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pillxai_api_client/api.dart' as api;

import '../models/prescription_store.dart' show newRecordId, SaveFailure;
import 'backend_connection.dart';
import 'terminal_host.dart';

typedef BoxScan = ({String? barcode, String? uid});

/// Owns the terminal host and network synchronization for the whole login session.
class TerminalController extends ChangeNotifier {
  static final _bluetoothAddress = RegExp(
    r'^(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$',
  );
  TerminalController(this.backend, this.host);
  final BackendConnection backend;
  final TerminalHost host;
  late final api.ExecutionApi execution = api.ExecutionApi(backend.client);
  Map<String, dynamic> view = {};
  List<api.DeviceView> devices = [];
  List<String> ports = [];
  Map<String, String> portIdentities = {};
  Map<String, String> portNames = {};
  Map<String, String> portTransports = {};
  List<Map<String, dynamic>> nearbyDevices = [];
  String? deviceSetupStatus;
  String? connectingIdentity;
  api.TaskView? task;
  String? _photoTask;
  Map<String, dynamic> _photos = {};

  api.BatchPlan displayBatch(api.BatchPlan batch) =>
      batch.image == '@local-photo'
      ? batch.copyWith(image: _photos[batch.prescriptionId] as String? ?? '')
      : batch;

  Future<void> _loadPhotos(String id) async {
    try {
      final photos = await host.command('task_photos', {'task_id': id}) as Map;
      if (!_disposed && task?.id == id) {
        _photos = Map<String, dynamic>.from(photos);
        notifyListeners();
      }
    } catch (_) {
      if (_photoTask == id) _photoTask = null;
    }
  }

  String? error;
  String? _workerError;
  String? syncError;
  bool busy = false;
  bool initialized = false;
  VoidCallback? onRequestClose;
  bool _disposed = false;
  bool _closingHost = false;
  StreamSubscription<Map<String, dynamic>>? _subscription;
  Timer? _timer;
  Future<void>? _syncing;

  bool get supported => host.supported;
  bool get isAndroid => view['platform'] == 'android';
  Map<String, dynamic> get state =>
      Map<String, dynamic>.from(view['state'] as Map? ?? {});
  String get phase => state['phase'] as String? ?? 'idle';
  bool get active => task != null || view['claim_intent'] != null;
  bool get identifying => view['identifying'] == true;
  bool get connected => state['connected'] == true;
  bool get recognized => view['recognized'] == true;
  int get count => state['count'] as int? ?? 0;
  int get pending => view['pending_count'] as int? ?? 0;
  String get terminalId => view['terminal_id'] as String? ?? '';
  String? get observedUid {
    return connected ? view['observed_uid'] as String? : null;
  }

  api.BatchPlan? get batch =>
      task == null ? null : task!.batches[state['batch'] as int];
  Map<String, dynamic> get connection =>
      Map<String, dynamic>.from(view['configuration'] as Map? ?? {});
  List<api.DeviceView> get localDevices {
    final config = connection;
    final ids = {
      config['device_id'],
      ...?(config['device_ports'] as Map?)?.keys,
      ...?(config['device_transports'] as Map?)?.keys,
    };
    return devices.where((device) => ids.contains(device.id)).toList();
  }

  api.DeviceView? registeredDevice(String identity) => devices
      .where(
        (d) => d.configuration.identity.toUpperCase() == identity.toUpperCase(),
      )
      .firstOrNull;
  api.DeviceView? get device {
    for (final item in devices) {
      if (item.id == connection['device_id']) return item;
    }
    return task?.device;
  }

  bool get ownTask => task == null || task!.ownerId == backend.account?.id;
  bool get canMaintain =>
      backend.account?.role == api.Role.admin ||
      backend.account?.canMaintain == true;

  void _accept(Map<String, dynamic> value) {
    if (_disposed) return;
    if (value['worker_error'] != null) {
      error = _workerError = value['worker_error'] as String;
    } else {
      _workerError = null;
      view = value;
      task = api.TaskView.fromJson(value['task']);
      if (task?.id != _photoTask) {
        _photoTask = task?.id;
        _photos = {};
        if (task?.batches.any((b) => b.image == '@local-photo') == true) {
          unawaited(_loadPhotos(task!.id));
        }
      }
      if (isAndroid) syncError = value['sync_error'] as String?;
    }
    notifyListeners();
  }

  // Local diagnostics never restore credentials, register devices or sync tasks.
  Future<void> initializeLocalTest() => run(() async {
    _subscription ??= host.updates.listen(_accept);
    await host.initialize();
    _accept(Map<String, dynamic>.from(await host.command('view') as Map));
    initialized = true;
    nearbyDevices = (await host.command('ports') as List)
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  });

  Future<void> initialize() async {
    if (_subscription != null) {
      await run(() async {
        await _setBackgroundSession();
        await refreshDevices();
      });
      await synchronize();
      return;
    }
    if (!supported) {
      initialized = true;
      notifyListeners();
      return;
    }
    _subscription = host.updates.listen(_accept);
    await run(() async {
      await host.initialize();
      _accept(Map<String, dynamic>.from(await host.command('view') as Map));
      await _setBackgroundSession();
      await refreshDevices();
      initialized = true;
    });
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => synchronize());
    if (active && !connected && ['completed', 'cancelled'].contains(phase)) {
      await syncExitResults();
    }
    final previous = view['last_connected_device'];
    final target = devices.where((item) => item.id == previous).firstOrNull;
    if (initialized &&
        !connected &&
        !identifying &&
        !active &&
        phase == 'idle' &&
        view['update_lock'] == null &&
        view['disconnect_notice'] == null &&
        target != null) {
      // Resolve the current port again. Windows may reassign COM numbers.
      await connectSaved(target, automatic: true);
    }
    await synchronize();
  }

  Future<void> _setBackgroundSession() async {
    if (!isAndroid || backend.account == null) return;
    await host.command('session', {
      'api_url': backend.client.basePath,
      'authorization': backend.client.defaultHeaderMap['Authorization'] ?? '',
      'owner_id': backend.account!.id,
    });
  }

  Future<void> refreshAfterResume() async {
    if (!supported || !initialized) return;
    await run(() async {
      _accept(Map<String, dynamic>.from(await host.command('view') as Map));
    });
    await synchronize();
  }

  Future<void> discoverDevices() => run(() async {
    if (active || identifying) return;
    deviceSetupStatus = '正在搜索摆药机…';
    nearbyDevices = [];
    if (!isAndroid) {
      await refreshDevices();
      return;
    }
    final found = await host.command('discover_devices') as List;
    await refreshDevices();
    final candidates = <String, Map<String, dynamic>>{
      for (final address in ports)
        if (deviceForPort(address) case final device?)
          address.toUpperCase(): {
            'address': address,
            'name': device.configuration.name,
            'paired': true,
          },
      for (final item in found)
        (item['address'] as String).toUpperCase(): Map<String, dynamic>.from(
          item as Map,
        ),
    };
    final saved = localDevices.map((d) => d.id).toSet();
    nearbyDevices = candidates.entries
        .where((e) => !saved.contains(deviceForPort(e.key)?.id))
        .map((e) => e.value)
        .toList();
  });

  String? candidateIdentity(String port) =>
      isAndroid ? port : portIdentities[port];

  api.DeviceView? deviceForPort(String port) {
    final identity = candidateIdentity(port);
    if (identity == null) return null;
    final localId = (connection['port_devices'] as Map?)?[identity];
    return devices.where((d) => d.id == localId).firstOrNull ??
        registeredDevice(identity);
  }

  Future<void> connectCandidate(
    String port,
    String name, {
    api.DeviceView? selected,
  }) => run(() async {
    if (active || identifying) return;
    final identity = candidateIdentity(port);
    if (identity == null) throw const SaveFailure('无法识别设备，请重新搜索。');
    if (isAndroid) {
      deviceSetupStatus = '正在配对 $name…';
      notifyListeners();
      await host.command('pair_device', {'address': port});
    }
    var target = deviceForPort(port) ?? selected;
    if (target == null) {
      try {
        target = await _registerDevice(
          api.DeviceConfiguration(
            name: name,
            identity: identity,
            terminalId: terminalId,
            mode: api.DeviceMode.hardware,
            rows: [2, 1, 0, 3],
            barcodeRemovalCloses: true,
          ),
        );
        devices = [...devices, target];
      } on SaveFailure catch (failure) {
        if (failure.code != 'device_identity') rethrow;
        // Another terminal registered this machine while discovery was open.
        await refreshDevices();
        target = registeredDevice(identity);
        if (target == null) rethrow;
      }
    }
    await _configureAndConnect(target, port);
  }, connectingTo: candidateIdentity(port));

  Future<void> connectSaved(
    api.DeviceView target, {
    bool automatic = false,
  }) async {
    if (active) {
      if (target.id == device?.id && !connected) await action('connect');
      return;
    }
    await run(() async {
      if (identifying) return;
      String? port;
      if (target.configuration.mode == api.DeviceMode.simulator) {
        port = '';
      } else if (isAndroid) {
        final saved = target.id == device?.id
            ? connection['port']
            : (connection['device_ports'] as Map?)?[target.id];
        port = target.configuration.identity;
        if (saved is String &&
            !_bluetoothAddress.hasMatch(port) &&
            (deviceForPort(saved)?.id ?? target.id) == target.id) {
          port = saved;
        }
        if (!_bluetoothAddress.hasMatch(port)) {
          throw const SaveFailure('请重新搜索并选择蓝牙设备。');
        }
      } else {
        await refreshDevices();
        final saved = target.id == device?.id
            ? connection['port']
            : (connection['device_ports'] as Map?)?[target.id];
        port =
            saved is String &&
                ports.contains(saved) &&
                deviceForPort(saved)?.id == target.id
            ? saved
            : ports.where((p) => deviceForPort(p)?.id == target.id).firstOrNull;
        // Older manually registered devices only kept the local port.
        if (port == null &&
            !automatic &&
            saved is String &&
            ports.contains(saved) &&
            deviceForPort(saved) == null &&
            !target.configuration.identity.startsWith('win:') &&
            !target.configuration.identity.contains(':')) {
          port = saved;
        }
        if (port == null) throw const SaveFailure('未找到这台摆药机，请检查连接后重新搜索。');
      }
      await _configureAndConnect(target, port);
    }, connectingTo: target.configuration.identity);
  }

  Future<void> _configureAndConnect(api.DeviceView target, String port) async {
    if (active || identifying) throw const SaveFailure('请先结束当前操作再连接设备。');
    if (device?.id != target.id ||
        connection['port'] != port ||
        (!isAndroid &&
            portIdentities[port] != null &&
            deviceForPort(port)?.id != target.id)) {
      await _configureLocal(target, port);
    }
    deviceSetupStatus = '正在连接 ${target.configuration.name}…';
    notifyListeners();
    await host.command('connect');
    _accept(Map<String, dynamic>.from(await host.command('view') as Map));
  }

  Future<void> run(
    Future<void> Function() action, {
    String? connectingTo,
  }) async {
    if (busy || _disposed) return;
    busy = true;
    connectingIdentity = connectingTo?.toUpperCase();
    error = null;
    notifyListeners();
    try {
      await action();
    } catch (failure) {
      error = failure.toString();
    } finally {
      busy = false;
      connectingIdentity = null;
      deviceSetupStatus = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> refreshDevices() async {
    devices = await backend.request(execution.listDevices()) ?? [];
    if (supported) {
      final candidates = await host.command('ports') as List;
      portIdentities = {};
      portNames = {};
      portTransports = {};
      ports = candidates.map((value) {
        if (value is Map) {
          final address = value['address'] as String;
          if (value['identity'] case final String identity) {
            portIdentities[address] = identity;
          } else if (value['instance'] case final String instance) {
            portIdentities[address] = 'win:$terminalId:$instance';
          }
          if (value['name'] case final String name) {
            final label = isAndroid
                ? name
                : name
                      .replaceFirst(
                        RegExp(r'\s*\(COM\d+\)$', caseSensitive: false),
                        '',
                      )
                      .trim();
            if (label.isNotEmpty) portNames[address] = label;
          }
          if (value['transport'] is String) {
            portTransports[address] = value['transport'];
          }
          return address;
        }
        return value as String;
      }).toList();
    }
    if (!_disposed) notifyListeners();
  }

  Future<api.DeviceView> _registerDevice(api.DeviceConfiguration config) async {
    final result = await backend.request(
      execution.saveDevice(
        newRecordId(),
        api.SaveDevice(expectedRevision: 0, configuration: config),
      ),
    );
    if (result == null) throw const SaveFailure('设备保存未确认。');
    return result;
  }

  Future<void> _configureLocal(api.DeviceView target, String port) async {
    await host.command('configure', {
      'device_id': target.id,
      'mode': target.configuration.mode.toJson(),
      'port': port,
      if (target.configuration.mode == api.DeviceMode.hardware &&
          candidateIdentity(port) != null)
        'port_identity': candidateIdentity(port),
      if (!isAndroid && portTransports[port] != null)
        'transport': portTransports[port],
      'uid': (target.id == device?.id ? connection['uid'] : null) ?? 'A1B2C3D4',
    });
    _accept(Map<String, dynamic>.from(await host.command('view') as Map));
  }

  Future<void> action(
    String operation, [
    Map<String, dynamic> data = const {},
  ]) => run(
    () async {
      if (!ownTask) throw const SaveFailure('请使用领取任务的原账号处理本机任务。');
      await host.command(operation, data);
      if (operation == 'connect' && view['claim_intent'] != null) {
        await recoverClaim();
      }
      await synchronize();
    },
    connectingTo: operation == 'connect'
        ? device?.configuration.identity
        : null,
  );

  Map<String, dynamic> jsonMap(Object value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

  Future<void> claim(api.PlanSnapshot plan, {BoxScan? scan}) => run(() async {
    if (!connected ||
        device == null ||
        active ||
        (identifying && scan == null)) {
      throw const SaveFailure('请先连接本机设备并结束原任务。');
    }
    final id = newRecordId();
    final data = api.ClaimTask(
      planId: plan.id,
      deviceId: device!.id,
      terminalId: terminalId,
    );
    await host.command('claim_intent', {
      'id': id,
      ...data.toJson(),
      'scan_barcode': ?scan?.barcode,
      'scan_uid': ?scan?.uid,
    });
    api.TaskView? result;
    try {
      result = await backend.request(execution.claimTask(id, data));
    } on SaveFailure catch (failure) {
      if (failure.code == 'already_claimed') await _clearIfUnclaimed(id);
      rethrow;
    }
    if (result == null) throw const SaveFailure('领取结果未确认，请恢复领取结果。');
    await host.command('attach', jsonMap(result));
  });

  Future<void> recoverClaim() async {
    final intent = Map<String, dynamic>.from(
      view['claim_intent'] as Map? ?? {},
    );
    if (intent.isEmpty) return;
    final request = api.ClaimTask.fromJson(intent)!;
    // Same ID and payload: retries the business claim only, never a physical command.
    final result = await backend.request(
      execution.claimTask(intent['id'] as String, request),
    );
    if (result == null) throw const SaveFailure('领取结果仍未确认。');
    await host.command('attach', jsonMap(result));
  }

  Future<void> forgetRejectedClaim() => run(() async {
    final intent = Map<String, dynamic>.from(
      view['claim_intent'] as Map? ?? {},
    );
    if (intent.isEmpty) return;
    await _clearIfUnclaimed(intent['id'] as String);
  });

  Future<void> _clearIfUnclaimed(String id) async {
    try {
      final existing = await execution.getTask(id);
      if (existing != null) throw const SaveFailure('中央已领取，须连接原设备恢复处理。');
      throw const SaveFailure('领取结果尚未确认，请稍后重试。');
    } on api.ApiException catch (failure) {
      if (failure.code != 404) rethrow;
    }
    await host.command('claim_intent');
  }

  Future<void> start() => run(() async {
    if (!ownTask ||
        task == null ||
        !recognized ||
        (state['stalled_motors'] as List? ?? []).isNotEmpty) {
      throw const SaveFailure('请重新识别当前长者的药盒。');
    }
    if (state['permitted'] == true) {
      await host.command('continue_tray');
      return;
    }
    await synchronize();
    final latest = await backend.request(execution.getTask(task!.id));
    if (latest == null) throw const SaveFailure('任务读取失败。');
    if (!recognized) throw const SaveFailure('药盒识别已变化，请重新核对。');
    final source = view['recognition_source'] as String? ?? 'rfid';
    final value =
        view['recognition_value'] as String? ?? state['uid'] as String;
    final observed = DateTime.parse(
      view['recognition_at'] as String? ?? state['uid_at'] as String,
    );
    final allowed = await backend.request(
      execution.startTask(
        latest.id,
        api.StartTask(
          terminalId: terminalId,
          expectedRevision: latest.revision,
          uid: source == 'rfid' ? value : null,
          barcode: source == 'barcode' ? value : null,
          observedAt: observed,
          checkedAt: DateTime.now().toUtc(),
        ),
      ),
    );
    if (allowed == null) throw const SaveFailure('启动许可未确认，请重新核对，未发送矩阵。');
    await host.command('begin', jsonMap(allowed));
  });

  Future<void> synchronize() {
    if (_disposed || _closingHost || !supported || task == null || !ownTask) {
      return Future.value();
    }
    return _syncing ??= _upload().whenComplete(() => _syncing = null);
  }

  Future<void> _upload() async {
    try {
      if (isAndroid) {
        syncError = await host.command('sync') as String?;
        return;
      }
      final current = task!;
      if (phase == 'deleting') {
        final receipt = await backend.request(
          execution.discardTask(
            current.id,
            api.DiscardTask(
              terminalId: terminalId,
              physicalSceneSafe: state['disconnected_discard'] != true,
              reason: state['disconnected_discard'] == true
                  ? api.DiscardTaskReasonEnum.deviceDisconnected
                  : api.DiscardTaskReasonEnum.operator_,
            ),
          ),
        );
        if (receipt?.deleted != true || receipt?.taskId != current.id) {
          throw const SaveFailure('中央删除结果未确认，本机保留删除意图。');
        }
        if (!_closingHost) await host.command('discarded');
      } else {
        final raw = await host.command('pending') as List;
        if (raw.isNotEmpty) {
          final result = await backend.request(
            execution.syncEvents(
              current.id,
              api.SyncEvents(
                terminalId: terminalId,
                events: raw
                    .map((row) => api.ExecutionEvent.fromJson(row)!)
                    .toList(),
              ),
            ),
          );
          if (result == null) throw const SaveFailure('同步结果未确认。');
          if (_closingHost) return;
          await host.command('acknowledge', {
            'sequence': result.sequence,
            'task_state': result.state.toJson(),
            'learning_results': result.learningResults
                .map((r) => r.toJson())
                .toList(),
          });
        }
      }
      syncError = null;
    } catch (failure) {
      syncError = failure.toString();
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> syncExitResults() async {
    var previousPending = -1;
    while (!_disposed &&
        !_closingHost &&
        ownTask &&
        task != null &&
        pending > 0 &&
        pending != previousPending) {
      previousPending = pending;
      await synchronize();
      if (_closingHost || _disposed || syncError != null) return;
      _accept(Map<String, dynamic>.from(await host.command('view') as Map));
    }
  }

  Future<void> waitForExitMotion() async {
    final settled = Completer<void>();
    void observe(Map<String, dynamic> snapshot) {
      if (settled.isCompleted) return;
      final state = snapshot['state'] as Map?;
      if (state == null) {
        if (snapshot['worker_error'] != null) {
          settled.completeError(
            SaveFailure(snapshot['worker_error'].toString()),
          );
        }
        return;
      }
      final done = ['idle', 'completed', 'cancelled'].contains(state['phase']);
      if (snapshot['disconnect_notice'] != null ||
          state['phase'] == 'recovery' ||
          !done && state['connected'] != true ||
          (state['stalled_motors'] as List? ?? []).isNotEmpty) {
        settled.completeError(
          SaveFailure(state['message'] as String? ?? '请先核对设备。'),
        );
      } else if (done) {
        settled.complete();
      }
    }

    void changed() {
      if (_workerError != null && !settled.isCompleted) {
        settled.completeError(SaveFailure(_workerError!));
      } else {
        observe(view);
      }
    }

    addListener(changed);
    try {
      // Subscribe before reading so even an immediate close ACK/DONE is observed.
      final read = host
          .command('view')
          .then((v) => observe(Map<String, dynamic>.from(v as Map)));
      await Future.wait([settled.future, read], eagerError: true);
    } finally {
      removeListener(changed);
    }
  }

  Future<void> shutdown({bool appExit = false}) async {
    if (!appExit && active) throw const SaveFailure('请先结束本机任务并完成同步。');
    if (!appExit && identifying) throw const SaveFailure('请取出药盒并完成收仓，再退出软件。');
    _closingHost = true;
    try {
      await host.close();
    } catch (_) {
      _closingHost = false;
      rethrow;
    }
    _timer?.cancel();
    unawaited(_subscription?.cancel());
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _subscription?.cancel();
    super.dispose();
  }
}
