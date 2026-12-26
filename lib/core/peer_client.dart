import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cancel.dart';
import 'models.dart';
import 'security.dart';
import 'transfer.dart';

const String unreachableMessage =
    'Не удалось подключиться. Проверьте, что оба устройства в одной Wi-Fi сети, '
    'приложение открыто, а VPN выключен.';

class Reply {
  const Reply(this.status, this.body);
  final int status;
  final Map<String, dynamic> body;
}

/// HTTPS-клиент, который доверяет только тем сертификатам, что разрешит [trust].
HttpClient secureClient(
  bool Function(X509Certificate certificate) trust, {
  Duration connectTimeout = const Duration(seconds: 5),
}) {
  final client = HttpClient(context: SecurityContext(withTrustedRoots: false));
  client.connectionTimeout = connectTimeout;
  client.findProxy = (uri) => 'DIRECT';
  client.badCertificateCallback = (cert, host, port) => trust(cert);
  return client;
}

Future<Reply> readReply(HttpClientResponse response) async {
  final text = await utf8.decoder.bind(response).join();
  Object? decoded;
  try {
    decoded = text.isEmpty ? null : jsonDecode(text);
  } on FormatException {
    decoded = null;
  }
  return Reply(response.statusCode,
      decoded is Map<String, dynamic> ? decoded : <String, dynamic>{});
}

class PeerClient {
  PeerClient._(this.address, this.port, String fingerprint)
      : _client = secureClient(
            (cert) => fingerprintOfDer(cert.der) == fingerprint);

  final String address;
  final int port;
  final HttpClient _client;

  /// Пробует все адреса сразу и берёт первый с нужным сертификатом.
  static Future<PeerClient> connect(PeerTarget target) {
    if (target.addresses.isEmpty) {
      return Future.error(ConnectException(unreachableMessage));
    }
    final completer = Completer<PeerClient>();
    final total = target.addresses.length;
    var failed = 0;
    void oneFailed() {
      failed++;
      if (failed >= total && !completer.isCompleted) {
        completer.completeError(ConnectException(unreachableMessage));
      }
    }

    for (final address in List<String>.of(target.addresses)) {
      final client = PeerClient._(address, target.port, target.fingerprint);
      client.getJson('/v1/hello').then((reply) {
        final ok = reply.status == 200 && reply.body['app'] == 'perekid';
        if (ok && !completer.isCompleted) {
          target.addresses
            ..remove(address)
            ..insert(0, address);
          completer.complete(client);
        } else {
          client.close();
          if (!ok) oneFailed();
        }
      }, onError: (Object _) {
        client.close();
        oneFailed();
      });
    }
    return completer.future;
  }

  Uri _uri(String path) =>
      Uri(scheme: 'https', host: address, port: port, path: path);

  Future<Reply> getJson(String path,
      {Duration timeout = const Duration(seconds: 6)}) {
    Future<Reply> run() async {
      final request = await _client.openUrl('GET', _uri(path));
      return readReply(await request.close());
    }

    return run().timeout(timeout);
  }

  Future<Reply> postJson(String path, Map<String, dynamic> body,
      {String? token, Duration timeout = const Duration(seconds: 15)}) {
    Future<Reply> run() async {
      final request = await _client.openUrl('POST', _uri(path));
      if (token != null) request.headers.set('x-perekid-token', token);
      final bytes = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
      return readReply(await request.close());
    }

    return run().timeout(timeout);
  }

  Future<void> upload(String path, Transfer transfer, Stream<List<int>> data,
      int length) async {
    final request = await _client.openUrl('PUT', _uri(path));
    request.headers.set('x-perekid-token', transfer.token);
    request.headers.contentType = ContentType.binary;
    request.contentLength = length;
    request.bufferOutput = false;
    await request
        .addStream(guardStream(data, transfer.cancelToken).map((chunk) {
      transfer.addBytes(chunk.length);
      return chunk;
    }));
    final response = await request.close().timeout(const Duration(seconds: 90));
    final reply = await readReply(response);
    if (reply.status != 200) {
      throw TransferError('Получатель не смог принять файл');
    }
  }

  Future<HttpClientResponse> download(String path, String token) async {
    final request = await _client.openUrl('GET', _uri(path));
    request.headers.set('x-perekid-token', token);
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw TransferError('Отправитель не смог отдать файл');
    }
    return response;
  }

  void close() => _client.close(force: true);
}
