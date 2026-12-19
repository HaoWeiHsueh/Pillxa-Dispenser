import '../data/server_api_client.dart';
import '../widgets/dialog_confirmation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, kIsWeb, kDebugMode;
import 'package:flutter/services.dart';
import 'package:pillxai_api_client/api.dart' as api;

import '../data/backend_connection.dart';
import 'server_address_dialog.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/session_store.dart';
import '../data/medicine_image.dart';
import '../data/app_update_controller.dart';
import '../data/prescription_repository.dart';
import '../models/prescription_controller.dart';
import '../models/prescription_store.dart';
import '../data/settings_controller.dart';
import '../data/terminal_controller.dart';
import '../data/terminal_host.dart';
import '../theme/app_page.dart';
import '../widgets/workspace_layout.dart';
import '../widgets/workspace_header.dart';
import '../widgets/collection_banner.dart';
import 'task_history_dialog.dart';
import '../widgets/device_connection_button.dart';
import '../widgets/prescription_forms.dart';
import 'login_page.dart';
import 'prescriptions_page.dart';
import 'settings_page.dart';
import 'plan_preview_page.dart';
import 'terminal_device_dialog.dart';
import 'pillbox_layout_dialog.dart';
import 'device_disconnected_dialog.dart';
import 'motor_stall_dialog.dart';
import 'collection_reminder_dialog.dart';
import 'count_review_dialog.dart';
import 'terminal_execution_panel.dart';
import 'workspace_lifecycle.dart';

class ConnectedWorkspace extends StatefulWidget {
  const ConnectedWorkspace({
    super.key,
    required this.accent,
    required this.onAccentChanged,
    this.backend,
    this.terminalHost,
  });
  final Color accent;
  final ValueChanged<Color> onAccentChanged;
  final BackendConnection? backend;
  final TerminalHost? terminalHost;
  @override
  State<ConnectedWorkspace> createState() => _ConnectedWorkspaceState();
}

class _ConnectedWorkspaceState extends State<ConnectedWorkspace>
    with WidgetsBindingObserver, WorkspaceLifecycle {
  static const storage = FlutterSecureStorage();
  static const addressKey = 'pillxa_server_address';
  TerminalHost? loginHost;
  late BackendConnection backend =
      widget.backend ??
      BackendConnection(sessionStore: const SecureSessionStore());
  PrescriptionController? controller;
  SettingsController? settings;
  TerminalController? terminal;
  AppUpdateController? updates;
  static const window = MethodChannel('pillxai/window');
  int page = 1;
  bool signingOut = false;
  bool disconnectDialogOpen = false;
  bool stallDialogOpen = false;
  bool collectionDialogOpen = false;
  bool countReviewOpen = false;
  bool restoringLogin = true;
  String? restoreError;

  void _checkDeviceNotices() {
    if (closingApp) return;
    _checkDisconnectNotice();
    if (!disconnectDialogOpen) _checkStallNotice();
    if (!disconnectDialogOpen && !stallDialogOpen) {
      _checkCountReview();
      if (!countReviewOpen) _checkCollection();
    }
  }

  void _checkCountReview() {
    final current = terminal;
    final task = current?.task;
    final batch = current?.batch;
    if (!mounted ||
        countReviewOpen ||
        current == null ||
        task == null ||
        batch == null ||
        !current.ownTask ||
        !CountReviewDialog.active(current.phase)) {
      return;
    }
    countReviewOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted ||
            disconnectDialogOpen ||
            stallDialogOpen ||
            !CountReviewDialog.active(current.phase)) {
          return;
        }
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) =>
              CountReviewDialog(terminal: current, task: task, batch: batch),
        );
      } finally {
        countReviewOpen = false;
        if (mounted) _checkDeviceNotices();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _checkCollection() {
    final current = terminal;
    final task = current?.task;
    if (!mounted ||
        collectionDialogOpen ||
        current == null ||
        task == null ||
        !current.ownTask ||
        current.phase != 'collecting' ||
        (current.state['tray_present'] == false &&
            current.state['absent_at'] != null)) {
      return;
    }
    collectionDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted || disconnectDialogOpen || current.task?.id != task.id) {
          return;
        }
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => CollectionReminderDialog(
            terminal: current,
            taskId: task.id,
            name: task.plan.residentName,
            bed: task.plan.bed,
            hasSkipped: task.skippedBatches.isNotEmpty,
          ),
        );
      } finally {
        collectionDialogOpen = false;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _checkStallNotice() {
    final current = terminal;
    if (!mounted ||
        stallDialogOpen ||
        current == null ||
        backend.account == null) {
      return;
    }
    final notice =
        [
              ...?current.view['stall_notices'] as List?,
              ...?current.view['stall_reports'] as List?,
            ]
            .cast<Map>()
            .where(
              (notice) =>
                  notice['seen'] != true &&
                  (notice['owner_id'] == null ||
                      notice['owner_id'] == backend.account!.id),
            )
            .firstOrNull;
    if (notice == null) return;
    stallDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted || disconnectDialogOpen) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => MotorStallDialog(
            terminal: current,
            notice: Map<String, dynamic>.from(notice),
          ),
        );
      } finally {
        stallDialogOpen = false;
        if (mounted && !disconnectDialogOpen) _checkStallNotice();
        if (mounted && !disconnectDialogOpen && !stallDialogOpen) {
          _checkCollection();
        }
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _checkDisconnectNotice() {
    final current = terminal;
    final notice = current?.view['disconnect_notice'] as Map?;
    if (!mounted ||
        disconnectDialogOpen ||
        notice == null ||
        backend.account == null ||
        (notice['owner_id'] != null &&
            backend.account?.id != notice['owner_id'])) {
      return;
    }
    disconnectDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => DeviceDisconnectedDialog(
            onAcknowledged: () async {
              await current!.host.command('dismiss_disconnect_notice', {
                'task_id': notice['task_id'],
              });
            },
          ),
        );
        if (mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          setState(() => page = 1);
          controller?.refresh();
          current?.refreshAfterResume();
        }
      } finally {
        disconnectDialogOpen = false;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    window.setMethodCallHandler((call) async {
      if (call.method == 'requestClose') await _requestClose();
    });
    if (backend.sessionStore == null && backend.account == null) {
      restoringLogin = false;
    } else {
      _restoreLogin();
    }
    if (widget.backend == null) _checkInterruptedPhoto();
  }

  Future<void> _checkInterruptedPhoto() async {
    if (!await discardedInterruptedMedicinePhoto() || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('拍照期间应用曾重启，未保存的处方请重新填写并选择图片。')),
      );
    });
  }

  Future<void> _restoreLogin() async {
    setState(() {
      restoringLogin = true;
      restoreError = null;
    });
    try {
      if (widget.backend == null) {
        final address =
            await storage.read(key: addressKey) ??
            await _initialServerAddress();
        if (!mounted) return;
        if (backend.client.basePath != address) {
          backend.dispose();
          backend = _connection(address);
        }
      }
      // Retry session validation only. Never repeat workspace or device startup.
      bool restored;
      try {
        restored = await backend.restoreLogin();
      } on SaveFailure {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted) return;
        restored = await backend.restoreLogin();
      }
      if (restored && mounted) await _openWorkspace();
    } catch (_) {
      if (mounted) restoreError = '暂时无法恢复登录，请检查网络后重试。';
    } finally {
      if (mounted) setState(() => restoringLogin = false);
    }
  }

  Future<String> _initialServerAddress() async {
    // Keep an existing deployment session available for task recovery on upgrade.
    const previous = 'https://ixd.sjtu.edu.cn/pillxai';
    final oldToken = await backend.sessionStore?.read(previous);
    if (oldToken != null && oldToken.isNotEmpty) {
      await storage.write(key: addressKey, value: previous);
      return previous;
    }
    return defaultServerAddress;
  }

  BackendConnection _connection(String address) => BackendConnection(
    client: createServerClient(address),
    sessionStore: const SecureSessionStore(),
  );

  void _editServer() => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ServerAddressDialog(
      current: backend.client.basePath,
      signedIn: backend.account != null,
      apply: _applyServer,
    ),
  );

  Future<void> _applyServer(String address) async {
    final probe = createServerClient(address);
    try {
      final health = await api.DefaultApi(probe)
          .getReadiness()
          .timeout(const Duration(seconds: 8));
      if (health?.status != 'ready') throw const FormatException();
    } catch (_) {
      throw const SaveFailure('无法连接到就绪的 Pillxa 服务，请检查地址和网络。');
    } finally {
      probe.client.close();
    }
    if (updates?.busy == true || signingOut || terminal?.busy == true) {
      throw const SaveFailure('请等待当前操作结束后再切换。');
    }
    final host = terminal?.host ?? (loginHost ??= createTerminalHost());
    if (host.supported) {
      await host.initialize();
      final view = await host.command('view') as Map;
      if (view['task'] != null ||
          view['claim_intent'] != null ||
          view['identifying'] == true ||
          view['update_lock'] != null ||
          (view['pending_count'] as int? ?? 0) > 0 ||
          (view['state'] as Map?)?['phase'] != 'idle') {
        throw const SaveFailure('请先完成本机任务、收仓和结果同步，再切换服务器。');
      }
    }
    if (backend.account != null) {
      await _logout();
      if (backend.account != null || terminal != null)
        throw const SaveFailure('原会话尚未关闭，请重试。');
    } else if (host.supported) {
      await host.close();
      loginHost = null;
    }
    await storage.write(key: addressKey, value: address);
    if (!mounted) return;
    backend.dispose();
    setState(() {
      backend = _connection(address);
      restoreError = null;
    });
  }

  bool closingApp = false;

  Future<void> _requestClose() async {
    if (closingApp) return;
    closingApp = true;
    final nav = Navigator.of(context);
    DialogRoute<void>? progress;
    final t = terminal;
    try {
      if (t != null && t.supported) {
        if (t.busy) throw const SaveFailure('请等待当前操作完成后再关闭。');
        final snapshot = await t.host.command('view') as Map;
        final state = snapshot['state'] as Map;
        final connected = state['connected'] == true;
        final task = api.TaskView.fromJson(snapshot['task']);
        var manual = true;
        if (connected && task != null && task.ownerId != backend.account?.id) {
          throw const SaveFailure('请使用领取任务的原账号处理。');
        }
        if (!mounted) return;
        if (connected &&
            task != null &&
            state['permitted'] == true &&
            !(state['open_purpose'] == 'change' &&
                [
                  'changingTray',
                  'ready',
                  'recognizing',
                ].contains(state['phase'])) &&
            ![
              'collecting',
              'closing',
              'completed',
              'cancelled',
            ].contains(state['phase'])) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, update) => AlertDialog(
                title: const Text('正在摆药，是否退出？'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '当前药物：${task.batches[state['batch'] as int].name}。确认退出后请停止投料。',
                    ),
                    CheckboxListTile(
                      value: manual,
                      title: const Text('将当前药物记为已完成'),
                      subtitle: Text(
                        manual ? '今天再次选择时，从下一药开始。' : '今天再次选择时，从当前药重新开始。',
                      ),
                      onChanged: (v) => update(() => manual = v == true),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('继续摆药'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('确认退出'),
                  ),
                ],
              ),
            ),
          );
          if (confirmed != true || !mounted) return;
        }
        if (connected && (task != null || t.identifying)) {
          progress = DialogRoute<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => PopScope(
              canPop: false,
              child: ListenableBuilder(
                listenable: t,
                builder: (_, _) => AlertDialog(
                  title: const Text('正在关闭软件'),
                  content: Text(
                    t.phase == 'collecting' ||
                            (t.state['tray_present'] == true &&
                                ['ready', 'recognizing'].contains(t.phase))
                        ? '请取走药盒，轨道将自动收回。'
                        : t.state['permitted'] != true || t.phase == 'closing'
                        ? '轨道将自动收回，请等待设备确认。'
                        : '请停止投料，等待药盒弹出。',
                  ),
                  actions: [
                    if (t.connection['mode'] == 'simulator' &&
                        t.state['tray_present'] == true)
                      TextButton(
                        onPressed: () => t.host.command('sim_remove'),
                        child: const Text('模拟取出药盒'),
                      ),
                  ],
                ),
              ),
            ),
          );
          nav.push(progress);
        }
        await t.host.command('app_exit', {
          'connected': connected,
          'task_id': task?.id,
          'batch': state['batch'],
          'manual': manual,
        });
        if (connected) await t.waitForExitMotion();
        if (connected && task != null) {
          // A slow or offline server must not keep a safely closed machine occupied.
          await t.syncExitResults().timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
        }
        await t.shutdown(appExit: true);
      }
      await window.invokeMethod<void>('close');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (progress?.isActive == true) nav.removeRoute(progress!);
      closingApp = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller?.dispose();
    settings?.dispose();
    updates?.dispose();
    terminal?.dispose();
    window.setMethodCallHandler(null);
    if (widget.backend == null) backend.dispose();
    super.dispose();
  }

  @override
  void onWorkspaceResumed() {
    terminal?.refreshAfterResume();
    updates?.resumed();
  }

  Future<void> _login(String username, String password) async {
    await backend.login(username, password);
    await _openWorkspace();
  }

  Future<void> _openWorkspace() async {
    if (!mounted) return;
    controller?.dispose();
    settings?.dispose();
    setState(() {
      restoringLogin = false;
      settings = SettingsController(
        backend,
        onSaved: () =>
            controller?.updateBedtime(backend.settings!.bedtimeEnabled),
      );
      page = 1;
      terminal ??= TerminalController(
        backend,
        widget.terminalHost ?? loginHost ?? createTerminalHost(),
      );
      loginHost = null;
      controller = PrescriptionController(
        PrescriptionRepository(backend),
        bedtime: backend.settings!.bedtimeEnabled,
        canEdit:
            backend.account!.role != api.Role.staff ||
            backend.account!.canMaintain,
      );
    });
    controller!.refresh();
    terminal!.removeListener(_checkDeviceNotices);
    terminal!.onRequestClose = kIsWeb ? null : _requestClose;
    terminal!.addListener(_checkDeviceNotices);
    await terminal!.initialize();
    if (!mounted) return;
    updates?.dispose();
    final updater = AppUpdateController(backend, terminal!);
    setState(() => updates = updater);
    await updater.initialize();
  }

  Future<void> _logout() async {
    if (signingOut) return;
    if (updates?.installing == true) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先完成或取消更新安装。')));
      return;
    }
    final retainTerminal =
        terminal?.active == true &&
        terminal?.ownTask == false &&
        terminal?.connected == false;
    if ((terminal?.active == true && !retainTerminal) ||
        terminal?.identifying == true ||
        terminal?.busy == true) {
      setState(() => page = 1);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先结束本机任务并完成同步，再退出登录。')));
      return;
    }
    setState(() => signingOut = true);
    try {
      await backend.logout();
      if (!retainTerminal) await terminal?.shutdown();
      if (!mounted) return;
      controller?.dispose();
      settings?.dispose();
      updates?.dispose();
      if (!retainTerminal) terminal?.dispose();
      setState(() {
        controller = null;
        settings = null;
        updates = null;
        if (!retainTerminal) terminal = null;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      // A phone drawer adds a local history entry to the workspace route.
      if (ModalRoute.of(context)?.willHandlePopInternally == true) {
        Navigator.of(context).pop();
        return;
      }
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        window.invokeMethod<void>('background');
      } else {
        _requestClose();
      }
    },
    child: _buildWorkspace(context),
  );

  Widget _buildWorkspace(BuildContext context) {
    final hideAccount = const bool.fromEnvironment('PILLXA_HIDE_ACCOUNT_UI') &&
        kDebugMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (restoringLogin || restoreError != null || (hideAccount && backend.account == null)) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Pillxa',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 24),
                if (restoringLogin) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(hideAccount ? '正在打开工作区…' : '正在恢复登录…'),
                ] else ...[
                  Text(hideAccount
                      ? (restoreError == null
                          ? '测试会话已失效或尚未配置，请联系管理员重新授权。'
                          : '工作区暂时无法打开，请检查网络后重试。')
                      : restoreError!),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _restoreLogin,
                    child: const Text('重试'),
                  ),
                  if (!hideAccount)
                    TextButton(
                      onPressed: () => setState(() => restoreError = null),
                      child: const Text('使用账号密码登录'),
                    ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    final account = backend.account;
    if (account == null)
      return LoginPage(
        onLogin: _login,
        onServerAddress: widget.backend == null ? _editServer : null,
      );
    final roleLabel = switch (account.role) {
      api.Role.admin => '管理员',
      api.Role.staff => '工作人员',
    };
    return WorkspaceLayout(
      selected: page,
      displayName: account.displayName,
      roleLabel: roleLabel,
      onSelect: (value) => setState(() => page = value),
      onSignOut: hideAccount ? null : _logout,
      onExit: kIsWeb ? null : _requestClose,
      child: Column(
        children: [
          if (page != 2)
            WorkspaceHeader(
              title: ListenableBuilder(
                listenable: terminal!,
                builder: (context, _) => PageTitle(
                  page == 1 &&
                          terminal!.active &&
                          ![
                            'collecting',
                            'closing',
                            'completed',
                            'cancelled',
                          ].contains(terminal!.phase)
                      ? '正在分药'
                      : ['处方管理', '摆药', '设置'][page],
                  key: ValueKey(
                    'page-title-${page == 0 ? 'prescriptions' : 'dispensing'}',
                  ),
                ),
              ),
              actions: [
                if (page == 0 && controller != null)
                  IconButton(
                    tooltip: '刷新资料',
                    onPressed: controller!.refresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                if (page == 1 && terminal != null) ...[
                  const SizedBox(width: 16),
                  ListenableBuilder(
                    listenable: terminal!,
                    builder: (context, _) => DeviceConnectionButton(
                      connecting: terminal!.connectingIdentity != null,
                      label: terminal!.connected ? '已连接' : '未连接',
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            TerminalDeviceDialog(terminal: terminal!),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          if (testStallUi)
            ListenableBuilder(
              listenable: terminal!,
              builder: (context, _) {
                final pending = [
                  for (final n in terminal!.view['stall_notices'] as List? ?? [])
                    if (n['unverified'] == true || n['awaiting_sync'] == true)
                      n['motor'],
                ];
                if (pending.isEmpty) return const SizedBox.shrink();
                return Container(
                  width: double.infinity,
                  color: const Color(0xfffff2d6),
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                  child: Text("${pending.join('、')} 号电机状态待核对，堵转保护仍有效。请停止投料并核对设备。",
                    style: const TextStyle(color: Color(0xff794500))),
                );
              },
            ),
          Expanded(
            child: IndexedStack(
              index: page,
              children: [
                _prescriptions(),
                TickerMode(enabled: page == 1, child: _execution()),
                SettingsPage(
                  model: settings!,
                  updates: updates,
                  serverAddress: backend.client.basePath,
                  onServerAddress: widget.backend == null ? _editServer : null,
                  accent: widget.accent,
                  onAccentChanged: widget.onAccentChanged,
                  onConfigureMapping: () => showDialog<void>(
                    context: context,
                    builder: (_) => PillboxLayoutDialog(settings: settings!),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _execution() => ListenableBuilder(
    listenable: terminal!,
    builder: (context, _) {
      final current = terminal!;
      final collecting = [
        'collecting',
        'closing',
        'completed',
        'cancelled',
        'deleting',
      ].contains(current.phase);
      if (current.active && (!collecting || current.task == null)) {
        return SingleChildScrollView(
          padding: AppPage.insets(context),
          child: TerminalExecutionPanel(
            terminal: current,
            residentAvatar: controller!.residents
                .where((r) => r.id == current.task?.plan.residentId)
                .firstOrNull
                ?.avatarAsset,
          ),
        );
      }
      return PlanPreviewPage(
        visible: page == 1,
        key: ValueKey(current.active ? current.task?.id : 'idle'),
        backend: backend,
        residents: controller!,
        settings: settings!,
        terminal: current,
        status: current.active
            ? CollectionBanner(
                title: current.task!.plan.residentName,
                message:
                    current.error ??
                    switch (current.phase) {
                      'cancelled' => '本次摆药已取消。',
                      'deleting' => '正在结束本次摆药。',
                      _ => current.state['message'] as String? ?? '等待设备反馈',
                    },
                action: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => TaskHistoryDialog(terminal: current),
                  ),
                  child: const Text('结果详情'),
                ),
              )
            : null,
      );
    },
  );
  Widget _prescriptions() {
    final current = controller;
    if (current == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return ListenableBuilder(
      listenable: current,
      builder: (context, _) {
        if (current.error != null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(current.error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: current.refresh,
                    child: const Text('重新加载'),
                  ),
                ],
              ),
            ),
          );
        }
        return Stack(
          children: [
            PrescriptionsPage(
              loadingDetails: current.loading,
              terminal: terminal,
              key: ObjectKey(current),
              model: current,
              onDelete: current.deleteRecord,
              onHistory: (resident) => showDialog<void>(
                context: context,
                builder: (_) => TaskHistoryDialog(
                  terminal: terminal!,
                  residentId: resident.id,
                ),
              ),
              onVersions: (resident, medicine) =>
                  _versions(current.repository, resident, medicine),
            ),
            if (current.loading && current.residents.isEmpty)
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0xeef7f7f6),
                  child: const Center(child: CircularProgressIndicator()),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _versions(
    PrescriptionRepository repository,
    Resident resident,
    Medicine medicine,
  ) async {
    final future = repository.versions(resident.id, medicine.id);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${medicine.name}的版本记录'),
        content: SizedBox(
          width: 560,
          height: 360,
          child: FutureBuilder(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text(snapshot.error.toString());
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return ListView(
                children: snapshot.data!.map((row) {
                  final item = medicineFromApi(row);
                  return ListTile(
                    title: Text(
                      '版本 ${row.revision}（${item.stopped ? "已停用" : "启用"}）',
                    ),
                    subtitle: Text(
                      '${item.name} ${item.strength}，${item.form}\n'
                      '${item.schedule}，${item.meal}\n${formatDate(item.startDate!)} — '
                      '${item.endDate == null ? "长期" : formatDate(item.endDate!)}\n'
                      '${row.updatedAt.toLocal()}',
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ).asDialogConfirmation(),
        ],
      ),
    );
  }
}
