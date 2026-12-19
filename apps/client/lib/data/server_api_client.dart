import 'package:pillxai_api_client/api.dart' as api;

import 'server_transport_stub.dart'
    if (dart.library.io) 'server_transport_io.dart';

api.ApiClient createServerClient(String address) {
  final apiClient = api.ApiClient(basePath: address);
  final uri = Uri.parse(address);
  if (uri.scheme == 'https' && uri.host == '8.159.129.94' && uri.port == 443) {
    final transport = internalServerTransport(uri.origin);
    if (transport != null) {
      apiClient.client.close();
      apiClient.client = transport;
    }
  }
  return apiClient;
}
