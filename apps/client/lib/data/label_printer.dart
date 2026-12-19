import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:niimbot_print/niimbot_print.dart';

import 'resident_labels.dart';

class SubmittedLabelException implements Exception {
  const SubmittedLabelException(this.cause);
  final Object cause;
  @override
  String toString() => '本张结果待核对：$cause';
}

class LabelPrinter extends ChangeNotifier {
  LabelPrinter(this.sdk);
  static final instance = LabelPrinter(NiimbotPrint());
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static const _storage = FlutterSecureStorage();
  static const _key = 'niimbot.savedPrinter';

  final NiimbotPrint sdk;
  BlueDeviceInfoModel? saved;
  List<BlueDeviceInfoModel> nearby = [];
  bool connected = false;
  bool busy = false;
  String? notice;

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    notice = null;
    notifyListeners();
    try {
      await action();
    } catch (e) {
      notice = '打印机操作失败：$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> refresh() => _run(() async {
    final value = await _storage.read(key: _key);
    if (value != null) saved = BlueDeviceInfoModel.fromJson(jsonDecode(value));
    connected = await sdk.isConnected();
  });

  Future<void> checkConnection() async {
    if (busy || saved == null) return;
    final previous = saved;
    final active = await sdk.isConnected();
    if (!busy && identical(previous, saved) && connected != active) {
      connected = active;
      notifyListeners();
    }
  }

  Future<void> search() => _run(() async {
    nearby = await sdk.onStartScan(onError: (error) => notice = error);
    if (nearby.isEmpty) notice ??= '未发现设备，请确认打印机已开机。';
  });

  Future<void> connect(BlueDeviceInfoModel device) => _run(() async {
    if (await sdk.isConnected() && !await sdk.onDisconnect()) {
      throw StateError('无法断开当前打印机');
    }
    connected = false;
    await sdk.onStartConnect(
      model: device,
      onResult: (ok, message) {
        connected = ok;
        if (!ok) notice = '连接失败：$message';
      },
    );
    if (connected) {
      saved = device;
      await _storage.write(key: _key, value: jsonEncode(device.toJson()));
    }
  });

  Future<void> disconnect() => _run(() async {
    await sdk.onDisconnect();
    connected = await sdk.isConnected();
    if (connected) notice = '打印机仍处于连接状态。';
  });

  Future<void> printBatch(
    List<LabelArtwork> labels, {
    required void Function(int) confirmed,
    required bool Function() stopped,
  }) async {
    if (busy) throw StateError('打印机正在使用');
    busy = true;
    notifyListeners();
    try {
      LabelArtwork? previous;
      Uint8List? png;
      for (var i = 0; i < labels.length; i++) {
        if (stopped()) break;
        connected = await sdk.isConnected();
        if (!connected) throw StateError('打印机未连接');
        if (previous != labels[i]) {
          png = await labels[i].squarePng();
          previous = labels[i];
        }
        if (stopped()) break;
        try {
          await sdk
              .onStartPrint(
                layout: const NiimbotLabelLayout(
                  size: NiimbotLabelSize(width: 22, height: 22),
                  padding: 0,
                ),
                elements: [
                  NiimbotImageElement.bytes(
                    bytes: png!,
                    frame: const NiimbotRect(x: 0, y: 0, width: 22, height: 22),
                  ),
                ],
                onResult: (ok, message) {
                  if (!ok) throw StateError(message);
                },
              )
              .timeout(const Duration(seconds: 60));
        } catch (error) {
          throw SubmittedLabelException(error);
        }
        confirmed(i + 1);
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
