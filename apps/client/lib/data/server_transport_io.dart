import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

http.Client? internalServerTransport(String origin) =>
    _InternalServerClient(origin);

class _InternalServerClient extends http.BaseClient {
  _InternalServerClient(this.origin);
  final String origin;
  late final Future<IOClient> _transport = _open();
  IOClient? _opened;
  bool _closed = false;

  Future<IOClient> _open() async {
    final cert = await rootBundle.load(
      'assets/certificates/pillxa-client-ca.crt',
    );
    if (_closed) throw StateError('连接已关闭');
    final context = SecurityContext()
      ..setTrustedCertificatesBytes(
        cert.buffer.asUint8List(cert.offsetInBytes, cert.lengthInBytes),
      );
    return _opened = IOClient(HttpClient(context: context));
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_closed || request.url.origin != origin) {
      throw http.ClientException('服务器地址不匹配或连接已关闭', request.url);
    }
    request.followRedirects = false;
    return (await _transport).send(request);
  }

  @override
  void close() {
    _closed = true;
    _opened?.close();
  }
}
