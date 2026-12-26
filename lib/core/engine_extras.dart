part of 'engine.dart';

/// Входящая просьба привязать устройство.
class LinkRequest {
  LinkRequest(this.device, this.fingerprint, this.port, this.address,
      this.key, this.code);
  final DeviceInfo device;
  final String fingerprint;
  final int port;
  final String address;
  final String key;
  final String code;
  final Completer<bool> decision = Completer<bool>();
}

class LinkRequestEvent extends EngineEvent {
  LinkRequestEvent(this.request);
  final LinkRequest request;
}

/// Передача от привязанного устройства принята без вопроса.
class AutoAcceptedEvent extends EngineEvent {
  AutoAcceptedEvent(this.transfer);
  final Transfer transfer;
}

extension EngineExtras on Engine {
  // ------------------------------------------------------------ IP:порт

  /// Прямое подключение по адресу. Отпечаток берётся из ответа, поэтому
  /// пользователь должен сверить его с экраном того устройства.
  Future<PeerTarget> probe(String input) async {
    final match = RegExp(r'^\s*(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?\s*$')
        .firstMatch(input);
    final port = int.tryParse(match?.group(2) ?? '${Engine.defaultPort}') ?? 0;
    if (match == null || port < 1 || port > 65535) {
      throw ConnectException('Введите адрес вида 192.168.1.5:47817');
    }
    final host = match.group(1)!;
    String? fingerprint;
    final client = secureClient((cert) {
      fingerprint = fingerprintOfDer(cert.der);
      return true;
    }, connectTimeout: Timeouts.connect);
    try {
      final request = await client
          .getUrl(Uri(
              scheme: 'https', host: host, port: port, path: '/v1/hello'))
          .timeout(Timeouts.connect);
      final reply =
          await readReply(await request.close().timeout(Timeouts.connect))
              .timeout(Timeouts.connect);
      final print = fingerprint;
      if (reply.body['app'] != 'perekid' || print == null) {
        throw ConnectException('По этому адресу нет Pereкид');
      }
      if (print == identity?.fingerprint) {
        throw ConnectException('Это адрес этого же устройства');
      }
      return PeerTarget(
          addresses: [host],
          port: port,
          fingerprint: print,
          device: DeviceInfo.fromJson(reply.body));
    } on ConnectException {
      rethrow;
    } catch (_) {
      throw ConnectException(
          'Адрес не отвечает. Проверьте IP, порт и что приложение открыто.');
    } finally {
      client.close(force: true);
    }
  }

  // ----------------------------------------------------- избранное

  Peer? onlinePeer(Contact contact) {
    for (final peer in peers) {
      if (peer.target.fingerprint == contact.fingerprint) return peer;
    }
    return null;
  }

  PeerTarget targetFor(Contact contact) =>
      onlinePeer(contact)?.target ?? contact.target;

  /// Запоминает устройство или возвращает уже известное.
  Contact? remember(PeerTarget target, {bool? favorite}) {
    final device = target.device;
    if (device == null || device.id.isEmpty) return null;
    var contact = contacts.byId(device.id);
    if (contact != null &&
        contact.linked &&
        contact.fingerprint != target.fingerprint) {
      // Привязанную запись нельзя молча переписать чужим отпечатком.
      return null;
    }
    contact ??= Contact(
        id: device.id,
        fingerprint: target.fingerprint,
        name: device.name,
        os: device.os,
        port: target.port);
    contact
      ..fingerprint = target.fingerprint
      ..name = device.name
      ..port = target.port
      ..addresses = List.of(target.addresses)
      ..favorite = favorite ?? contact.favorite;
    contacts.put(contact);
    return contact;
  }

  Future<bool> isReachable(PeerTarget target) async {
    PeerClient? client;
    try {
      client = await PeerClient.connect(target).timeout(Timeouts.connect);
      return true;
    } catch (_) {
      return false;
    } finally {
      client?.close();
    }
  }

  // ------------------------------------------------ отложенная отправка

  Future<void> enqueue(Contact contact, Outgoing content) async {
    await outbox.add(contact.id, content);
    unawaited(pumpOutbox());
  }

  Future<void> pumpOutbox() async {
    if (_pumping || !ready) return;
    _pumping = true;
    try {
      for (final item in List<QueuedSend>.of(outbox.items)) {
        if (item.sending || DateTime.now().isBefore(item.nextTry)) continue;
        final contact = contacts.byId(item.contactId);
        if (contact == null) {
          await outbox.remove(item);
          continue;
        }
        final target = targetFor(contact);
        if (!await isReachable(target)) continue;
        if (!outbox.items.contains(item)) continue;
        item.sending = true;
        target.device = contact.device;
        notifier.notify('${contact.name} в сети',
            'Отправляем отложенное: ${item.title}');
        final transfer = send(target, item.content);
        _retry.remove(transfer.id);
        void finished() {
          if (!transfer.status.isFinished) return;
          transfer.removeListener(finished);
          item.sending = false;
          if (transfer.status == TransferStatus.failed) {
            item.failures++;
            item.note = transfer.error;
            item.nextTry = DateTime.now()
                .add(Duration(seconds: 30 * min(item.failures, 10)));
            outbox.save();
          } else {
            unawaited(outbox.remove(item));
          }
        }

        transfer.addListener(finished);
      }
    } finally {
      _pumping = false;
    }
  }

  // ------------------------------------------------------------- повтор

  bool canRetry(Transfer transfer) =>
      transfer.status == TransferStatus.failed &&
      _retry.containsKey(transfer.id);

  Transfer retry(Transfer transfer) {
    final source = _retry.remove(transfer.id)!;
    return send(source.$1, source.$2);
  }

  // ------------------------------------------------------------ привязка

  /// Просит другое устройство создать общий ключ. [onCode] показывает код
  /// сверки, пока там принимают решение.
  Future<Contact> link(PeerTarget target,
      {required void Function(String code) onCode,
      bool autoAccept = false}) async {
    final client = await PeerClient.connect(target);
    try {
      final nonce = randomHex(32);
      final commit = sha256Hex(nonce);
      final begin = await client.postJson('/v1/link/begin', {
        'device': self.toJson(),
        'fp': identity!.fingerprint,
        'port': port,
        'commit': commit,
      });
      final theirs = begin.body['nonce'];
      if (begin.status == 404) {
        throw ConnectException(
            'На другом устройстве старая версия Pereкид. Установите там 1.1.0.');
      }
      if (begin.status != 200 || theirs is! String) {
        throw ConnectException(
            'Другое устройство сейчас не принимает привязку (ответ ${begin.status}). Повторите через пару минут.');
      }
      final device = DeviceInfo.fromJson(begin.body['device']);
      final key = randomHex(32);
      onCode(checkCode(nonce, theirs, identity!.fingerprint,
          target.fingerprint, key));
      final reply = await client.postJson(
          '/v1/link/finish', {'commit': commit, 'nonce': nonce, 'key': key},
          timeout: decisionTimeout + const Duration(seconds: 10));
      if (reply.body['accepted'] != true) {
        throw ConnectException('Привязку отклонили или не подтвердили вовремя');
      }
      final contact = Contact(
          id: device.id,
          fingerprint: target.fingerprint,
          name: device.name,
          os: device.os,
          port: target.port,
          addresses: target.addresses,
          favorite: true,
          key: key,
          autoAccept: autoAccept);
      contacts.put(contact);
      return contact;
    } on ConnectException {
      rethrow;
    } catch (error) {
      throw ConnectException(describeError(error));
    } finally {
      client.close();
    }
  }

  Map<String, dynamic>? linkBegin(Map<String, dynamic> body, String address) {
    final commit = body['commit'];
    final fingerprint = body['fp'];
    final port = body['port'];
    final device = DeviceInfo.fromJson(body['device']);
    _links.removeWhere((_, l) => l.until.isBefore(DateTime.now()));
    if (commit is! String ||
        fingerprint is! String ||
        fingerprint.length != 64 ||
        port is! int ||
        device.id.isEmpty ||
        _links.length >= 3) {
      return null;
    }
    final nonce = randomHex(32);
    _links[commit] = _PendingLink(device, fingerprint, port, address, nonce,
        DateTime.now().add(decisionTimeout));
    return {'nonce': nonce, 'device': self.toJson()};
  }

  Future<bool> linkFinish(Map<String, dynamic> body) async {
    final commit = body['commit'];
    final nonce = body['nonce'];
    final key = body['key'];
    final pendingLink = _links.remove(commit);
    if (pendingLink == null ||
        nonce is! String ||
        key is! String ||
        key.length != 64 ||
        sha256Hex(nonce) != commit) {
      return false;
    }
    final request = LinkRequest(
        pendingLink.device,
        pendingLink.fingerprint,
        pendingLink.port,
        pendingLink.address,
        key,
        checkCode(nonce, pendingLink.nonce, pendingLink.fingerprint,
            identity!.fingerprint, key));
    _events.add(LinkRequestEvent(request));
    notifier.notify('Просьба о привязке', request.device.name);
    return request.decision.future.timeout(decisionTimeout, onTimeout: () {
      request.decision.complete(false);
      return false;
    });
  }

  void answerLink(LinkRequest request,
      {required bool accept, bool autoAccept = false}) {
    if (request.decision.isCompleted) return;
    if (accept) {
      contacts.put(Contact(
          id: request.device.id,
          fingerprint: request.fingerprint,
          name: request.device.name,
          os: request.device.os,
          port: request.port,
          addresses: [request.address],
          favorite: true,
          key: request.key,
          autoAccept: autoAccept));
    }
    request.decision.complete(accept);
  }

  /// Ключ удаляется сразу; другое устройство предупреждаем, если оно в сети.
  Future<void> revoke(Contact contact) async {
    final key = contact.key;
    if (key == null) return;
    contact
      ..key = null
      ..autoAccept = false;
    contacts.save();
    PeerClient? client;
    try {
      client = await PeerClient.connect(targetFor(contact));
      await client.postJson('/v1/link/revoke', {
        'id': settings.deviceId,
        'proof': revokeProof(key, settings.deviceId, contact.id),
      });
    } catch (_) {
      // Не в сети: его подпись всё равно больше не принимается.
    } finally {
      client?.close();
    }
  }

  bool linkRevoked(Map<String, dynamic> body) {
    final contact = contacts.byId('${body['id']}');
    final key = contact?.key;
    if (contact == null ||
        key == null ||
        !sameSecret('${body['proof']}',
            revokeProof(key, contact.id, settings.deviceId))) {
      return false;
    }
    contact
      ..key = null
      ..autoAccept = false;
    contacts.save();
    notifier.notify('Привязка отозвана', contact.name);
    return true;
  }
}

class _PendingLink {
  _PendingLink(this.device, this.fingerprint, this.port, this.address,
      this.nonce, this.until);
  final DeviceInfo device;
  final String fingerprint;
  final int port;
  final String address;
  final String nonce;
  final DateTime until;
}

extension EngineRetryContent on Engine {
  Outgoing? failedContent(Transfer transfer) => _retry[transfer.id]?.$2;
  PeerTarget? failedTarget(Transfer transfer) => _retry[transfer.id]?.$1;
}
