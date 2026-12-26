import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'engine.dart';
import 'cancel.dart';
import 'util.dart';

/// HTTPS-сервер, который принимает подключения других устройств.
class PeerServer {
  PeerServer(this.engine);

  final Engine engine;
  HttpServer? _server;
  final Map<String, DateTime> _tickets = {};

  int get port => _server?.port ?? 0;

  Future<void> start(int preferredPort, SecurityContext context) async {
    HttpServer server;
    try {
      server = await HttpServer.bindSecure(
          InternetAddress.anyIPv4, preferredPort, context);
    } on SocketException {
      server =
          await HttpServer.bindSecure(InternetAddress.anyIPv4, 0, context);
    }
    server.autoCompress = false;
    server.listen(
      (request) => unawaited(_handle(request)),
      onError: (Object _) {},
    );
    _server = server;
  }

  Future<void> stop() async => _server?.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      engine.sawNetwork();
      final path = request.uri.pathSegments;
      final method = request.method;
      if (path.length >= 2 && path[0] == 'v1') {
        if (path[1] == 'hello' && method == 'GET') {
          return await _send(response, 200, engine.hello());
        }
        if (path[1] == 'pair' && method == 'POST') {
          return await _pair(request);
        }
        if (path[1] == 'offer' && method == 'POST') {
          return await _offer(request);
        }
        if (path[1] == 'link' && path.length == 3 && method == 'POST') {
          return await _link(request, path[2]);
        }
        if (path[1] == 't' && path.length >= 4) {
          return await _transfer(request, path);
        }
      }
      await _send(response, 404, {'error': 'not_found'});
    } catch (_) {
      try {
        await _send(response, 400, {'error': 'bad_request'});
      } catch (_) {
        // Соединение уже закрыто.
      }
    }
  }

  Future<void> _send(
      HttpResponse response, int status, Map<String, dynamic> body) async {
    final bytes = utf8.encode(jsonEncode(body));
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }

  Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
    final builder = BytesBuilder();
    await for (final chunk in request) {
      builder.add(chunk);
      if (builder.length > 2 * 1024 * 1024) {
        throw const FormatException('too large');
      }
    }
    return jsonDecode(utf8.decode(builder.takeBytes())) as Map<String, dynamic>;
  }

  Future<void> _link(HttpRequest request, String step) async {
    final body = await _readJson(request);
    final response = request.response;
    switch (step) {
      case 'begin':
        final reply = engine.linkBegin(
            body, request.connectionInfo?.remoteAddress.address ?? '');
        return _send(response, reply == null ? 429 : 200, reply ?? {});
      case 'finish':
        final accepted = await engine.linkFinish(body);
        return _send(response, 200, {'accepted': accepted});
      case 'revoke':
        return _send(response, engine.linkRevoked(body) ? 200 : 403, {});
      default:
        return _send(response, 404, {});
    }
  }

  PeerTarget? _from(HttpRequest request, Map<String, dynamic> body) {
    final fingerprint = body['fp'];
    final port = body['port'];
    final address = request.connectionInfo?.remoteAddress.address;
    if (fingerprint is! String || port is! int || address == null) return null;
    return PeerTarget(
        addresses: [address], port: port, fingerprint: fingerprint);
  }

  Future<void> _pair(HttpRequest request) async {
    final body = await _readJson(request);
    final device = DeviceInfo.fromJson(body['device']);
    final check = engine.pairing.check(
      code: body['code'] as String?,
      secret: body['secret'] as String?,
      address: request.connectionInfo?.remoteAddress.address ?? '',
    );
    final slot = check.slot;
    if (check.outcome != PairOutcome.ok || slot == null) {
      engine.refresh();
      return _send(request.response,
          check.outcome == PairOutcome.locked ? 429 : 403,
          {'error': check.outcome.name});
    }
    if (slot.mode == PairingMode.receive) {
      final ticket = randomHex(16);
      _tickets[ticket] = DateTime.now().add(const Duration(minutes: 15));
      await _send(request.response, 200, {
        'mode': 'receive',
        'ticket': ticket,
        'device': engine.self.toJson(),
      });
      engine.peerPaired(device);
      return;
    }
    final transfer = engine.hostOutgoing(slot.content!, device,
        from: _from(request, body));
    await _send(request.response, 200, {
      'mode': 'send',
      'id': transfer.id,
      'token': transfer.token,
      'text': transfer.isText,
      'files': [for (final item in transfer.items) item.toJson()],
      'device': engine.self.toJson(),
    });
  }

  Future<void> _offer(HttpRequest request) async {
    final body = await _readJson(request);
    final id = body['id'] as String;
    final token = body['token'] as String;
    final hex = RegExp(r'^[0-9a-f]{32}$');
    if (!hex.hasMatch(id) || !hex.hasMatch(token) || engine.find(id) != null) {
      return _send(request.response, 409, {'error': 'bad_id'});
    }
    if (engine.pending.length >= 5) {
      return _send(request.response, 429, {'error': 'busy'});
    }
    final isText = body['text'] == true;
    final files = [
      for (final file in body['files'] as List)
        FileMeta(safeFileName('${(file as Map)['name']}'),
            (file['size'] as num).toInt())
    ];
    if (files.isEmpty ||
        files.length > 2000 ||
        files.any((f) => f.size < 0) ||
        (isText && (files.length != 1 || files.first.size > 5 * 1024 * 1024))) {
      return _send(request.response, 400, {'error': 'bad_files'});
    }
    _tickets.removeWhere((_, until) => until.isBefore(DateTime.now()));
    _tickets.remove(body['ticket']);
    final transfer = engine.hostIncoming(
        id, token, DeviceInfo.fromJson(body['device']), files, isText,
        rawFiles: body['files'] as List,
        proof: body['proof'] is String ? body['proof'] as String : null,
        from: _from(request, body));
    var timedOut = false;
    final accepted = await transfer.decision.future.timeout(
      engine.decisionTimeout,
      onTimeout: () {
        timedOut = true;
        engine.reject(transfer);
        return false;
      },
    );
    await _send(request.response, 200,
        {'accepted': accepted, if (timedOut) 'reason': 'timeout'});
  }

  Future<void> _transfer(HttpRequest request, List<String> path) async {
    final transfer = engine.find(path[2]);
    final token = request.headers.value('x-perekid-token') ?? '';
    if (transfer == null || !sameSecret(token, transfer.token)) {
      return _send(request.response, 404, {'error': 'unknown'});
    }
    final sending = transfer.direction == TransferDirection.send;
    // Эта сторона обслуживает передачу только если сама не клиент.
    final hosted = transfer.remote == null;
    final running = transfer.status == TransferStatus.transferring;
    switch (path[3]) {
      case 'status':
        break;
      case 'cancel':
        transfer.setStatus(
            TransferStatus.cancelled, 'Отменено на другом устройстве');
        transfer.cancelToken.cancel();
      case 'reject':
        transfer.setStatus(TransferStatus.rejected);
      case 'accept':
        if (!hosted || !sending || transfer.status != TransferStatus.waiting) {
          return _send(request.response, 409, {'error': transfer.status.name});
        }
        transfer.setStatus(TransferStatus.transferring);
      case 'done':
        if (hosted && sending && running) {
          transfer.setStatus(TransferStatus.done);
        }
      case 'file':
        final index = path.length == 5 ? int.tryParse(path[4]) ?? -1 : -1;
        if (!hosted ||
            !running ||
            index < 0 ||
            index >= transfer.items.length) {
          return _send(request.response, 409, {'error': transfer.status.name});
        }
        if (request.method == 'PUT' && !sending) {
          return _upload(request, transfer, index);
        }
        if (request.method == 'GET' && sending) {
          return _download(request, transfer, index);
        }
        return _send(request.response, 405, {'error': 'method'});
      default:
        return _send(request.response, 404, {'error': 'not_found'});
    }
    await request.drain<void>();
    await _send(request.response, 200, {'status': transfer.status.name});
  }

  Future<void> _upload(
      HttpRequest request, Transfer transfer, int index) async {
    if (request.contentLength != transfer.items[index].size ||
        transfer.received.contains(index)) {
      return _send(request.response, 400, {'error': 'size'});
    }
    try {
      await engine.receiveItem(transfer, index,
          guardStream(request.timeout(Timeouts.stall), transfer.cancelToken));
      if (transfer.received.length == transfer.items.length) {
        transfer.setStatus(TransferStatus.done);
      }
      await _send(request.response, 200, {'status': transfer.status.name});
    } catch (error) {
      // Даём время прийти сообщению об отмене, чтобы не назвать её ошибкой.
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      engine.fail(transfer, describeError(error));
      await _send(request.response, 409, {'error': transfer.status.name});
    }
  }

  Future<void> _download(
      HttpRequest request, Transfer transfer, int index) async {
    final content = engine.outgoing[transfer.id];
    if (content == null) {
      return _send(request.response, 409, {'error': 'gone'});
    }
    final Stream<List<int>> source;
    final int size;
    if (content.isText) {
      final bytes = utf8.encode(content.text!);
      source = Stream.value(bytes);
      size = bytes.length;
    } else {
      source = content.files[index].openRead();
      size = content.files[index].size;
    }
    final response = request.response;
    transfer.currentIndex = index;
    response.headers.contentType = ContentType.binary;
    response.contentLength = size;
    response.bufferOutput = false;
    try {
      await response
          .addStream(guardStream(source, transfer.cancelToken).map((chunk) {
        transfer.addBytes(chunk.length);
        return chunk;
      }));
      await response.close();
      transfer.received.add(index);
      transfer.touch();
    } catch (error) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      engine.fail(transfer, describeError(error));
      try {
        await response.close();
      } catch (_) {
        // Ответ оборван намеренно.
      }
    }
  }
}
