import 'dart:async';

import 'package:hyprlink/services/hypr_api_client.dart';
import 'package:hyprlink/services/session_store.dart';

class ApiCall {
  final String method;
  final String path;
  final Map<String, dynamic>? body;
  final Map<String, String>? query;
  ApiCall(this.method, this.path, this.body, this.query);
  @override
  String toString() => '$method $path ${body ?? ''} ${query ?? ''}';
}

/// HyprApiClient double: records every request and answers from [responses] (by path).
class FakeApi extends HyprApiClient {
  FakeApi() : super(const StoredSession(baseUrl: 'https://192.168.1.20:8765', token: 't', certPin: 'AA'));

  final calls = <ApiCall>[];
  final responses = <String, Map<String, dynamic>>{};
  final streams = <StreamController<Map<String, dynamic>>>[];
  final streamOffsets = <int>[];

  Iterable<ApiCall> to(String path) => calls.where((c) => c.path == path);

  @override
  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    calls.add(ApiCall(method, path, body, query));
    final res = Map<String, dynamic>.from(responses[path] ?? {'ok': true, '_status': 200});
    checkVault(shellToken, res);
    return res;
  }

  @override
  Stream<Map<String, dynamic>> terminalStream(String id, int offset) {
    streamOffsets.add(offset);
    final c = StreamController<Map<String, dynamic>>();
    streams.add(c);
    return c.stream;
  }
}
