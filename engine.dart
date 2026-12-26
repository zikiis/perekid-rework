import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'cancel.dart';
import 'contacts.dart';
import 'discovery.dart';
import 'linking.dart';
import 'models.dart';
import 'network.dart';
import 'outbox.dart';
import 'pairing.dart';
import 'peer_client.dart';
import 'peer_server.dart';
import 'security.dart';
import 'storage.dart';
import 'store.dart';
import 'transfer.dart';
import 'util.dart';

export 'cancel.dart' show TransferError, ConnectException;
export 'contacts.dart';
export 'linking.dart' show shortFingerprint;
export 'outbox.dart';
export 'discovery.dart' show Peer;
export 'models.dart';
export 'pairing.dart';
export 'storage.dart';
export 'store.dart';
export 'transfer.dart';

part 'engine_extras.dart';

/// Сколько ждём на каждом этапе, прежде чем показать ошибку.
class Timeouts {
  static const connect = Duration(seconds: 8);
  static const search = Duration(seconds: 30);
  static const decision = Duration(seconds: 120);
  static const stall = Duration(seconds: 45);
}

/// Связь ядра с системой: уведомления и защита фоновой передачи.
abstract class Notifier {
  void notify(String title, String body);
  void setBusy(bool busy, String text);
  void progress(String text, int percent);
}

class SilentNotifier implements Notifier {
  const SilentNotifier();
  @override
  void notify(String title, String body) {}
  @override
  void setBusy(bool busy, String text) {}
  @override
  void progress(String text, int percent) {}
}

sealed class EngineEvent {}

class IncomingRequestEvent extends EngineEvent {
  IncomingRequestEvent(this.transfer);
  final Transfer transfer;
}

class OutgoingStartedEvent extends EngineEvent {
  OutgoingStartedEvent(this.transfer);
  final Transfer transfer;
}

class PeerPairedEvent extends EngineEvent {
  PeerPairedEvent(this.device);
  final DeviceInfo device;
}

/// Результат подключения по коду/QR: либо мы отправляем [target],
/// либо нам предлагают файлы [transfer].
class ConnectResult {
  const ConnectResult.target(PeerTarget this.target) : transfer = null;
  const ConnectResult.incoming(Transfer this.transfer) : target = null;
  final PeerTarget? target;
  final Transfer? transfer;
}

String describeError(Object error) {
  if (error is TransferError) return error.message;
  if (error is ConnectException) return error.message;
  if (error is TimeoutException) return 'Другое устройство не отвечает';
  if (error is FileSystemException) {
    return 'Ошибка файла: ${error.osError?.message ?? error.message}';
  }
  if (error is PlatformException) return 'Ошибка файла: ${error.message}';
  if (error is SocketException ||
      error is HttpException ||
      error is TlsException) {
    return 'Соединение прервано';
  }
  return 'Ошибка передачи';
}

class Engine extends ChangeNotifier {
  Engine({
    required this.dataDirectory,
    required this.os,
    required this.defaultName,
    this.defaultDownloads = '',
    this.notifier = const SilentNotifier(),
    this.discoveryEnabled = true,
    this.preferredPort = defaultPort,
    this.decisionTimeout = Timeouts.decision,
  });

  static const int defaultPort = 47817;

  final String dataDirectory;
  final String os;
  final String defaultName;
  final String defaultDownloads;
  final Notifier notifier;
  final bool discoveryEnabled;
  final int preferredPort;
  final Duration decisionTimeout;
  late ContactBook contacts;
  late Outbox outbox;
  final Map<String, (PeerTarget, Outgoing)> _retry = {};
  final Map<String, _PendingLink> _links = {};
  bool _pumping = false;
  DateTime? _lastContact;
  final DateTime _created = DateTime.now();
  DateTime _lastProgress = DateTime.fromMillisecondsSinceEpoch(0);

  late Storage storage;
  late Settings settings;
  late History history;
  Identity? identity;
  final PairingManager pairing = PairingManager();
  final List<Transfer> active = [];
  final List<Transfer> pending = [];
  final Map<String, Outgoing> outgoing = {};
  final Map<String, Transfer> _all = {};
  final StreamController<EngineEvent> _events = StreamController.broadcast();
  final Completer<void> _started = Completer<void>();
  List<String> addresses = const [];
  String? startError;
  PeerServer? _server;
  Discovery? _discovery;
  Timer? _timer;
  bool _busy = false;
  int _ticks = 0;

  Stream<EngineEvent> get events => _events.stream;
  bool get ready => _started.isCompleted && startError == null;
  Future<void> get whenStarted => _started.future;
  int get port => _server?.port ?? preferredPort;
  List<Peer> get peers => _discovery?.peers ?? const [];
  DeviceInfo get self =>
      DeviceInfo(id: settings.deviceId, name: settings.deviceName, os: os);
  String get downloadDirectory => settings.downloadDirectory.isNotEmpty
      ? settings.downloadDirectory
      : joinPath(defaultDownloads, 'Pereкид');

  /// Локальная сеть точно работает: кто-то виден или недавно подключался.
  bool get lanAlive =>
      peers.isNotEmpty ||
      (_lastContact != null &&
          DateTime.now().difference(_lastContact!) <
              const Duration(minutes: 3));

  /// Поиск уже должен был что-то найти.
  bool get searchSettled =>
      DateTime.now().difference(_created) > const Duration(seconds: 25);

  void sawNetwork() {
    final was = lanAlive;
    _lastContact = DateTime.now();
    if (!was) notifyListeners();
  }

  /// Быстрая часть запуска: настройки и история.
  Future<void> load() async {
    await Directory(dataDirectory).create(recursive: true);
    settings = await Settings.load(dataDirectory, defaultName);
    history = History(dataDirectory);
    await history.load();
    history.addListener(notifyListeners);
    contacts = ContactBook(dataDirectory);
    await contacts.load();
    contacts.addListener(notifyListeners);
    outbox = Outbox(dataDirectory);
    await outbox.load();
    outbox.addListener(notifyListeners);
  }

  /// Сеть: сертификат, сервер и поиск устройств.
  Future<void> start() async {
    try {
      identity = await Identity.loadOrCreate(Directory(dataDirectory));
      addresses = await localAddresses();
      final server = PeerServer(this);
      await server.start(preferredPort, identity!.serverContext());
      _server = server;
      if (discoveryEnabled) {
        final discovery = Discovery(this);
        await discovery.start();
        _discovery = discovery;
      }
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
    } catch (error) {
      startError = 'Не удалось запустить сеть: $error';
    }
    if (!_started.isCompleted) _started.complete();
    notifyListeners();
  }

  /// iOS может закрыть слушающий сокет, пока приложение спит.
  Future<void> restartServer() async {
    final old = _server;
    if (old == null || active.isNotEmpty) return;
    final port = old.port;
    await old.stop();
    final next = PeerServer(this);
    await next.start(port, identity!.serverContext());
    _server = next;
    addresses = await localAddresses();
    notifyListeners();
  }

  Future<void> stop() async {
    _timer?.cancel();
    _discovery?.stop();
    await _server?.stop();
    await history.flush();
    await contacts.flush();
    await outbox.flush();
  }

  void peersChanged() {
    var moved = false;
    for (final peer in peers) {
      final contact = contacts.byFingerprint(peer.target.fingerprint);
      if (contact == null) continue;
      if (!listEquals(contact.addresses, peer.target.addresses) ||
          contact.port != peer.target.port) {
        contact
          ..addresses = List.of(peer.target.addresses)
          ..port = peer.target.port;
        moved = true;
      }
    }
    if (moved) contacts.save();
    notifyListeners();
    unawaited(pumpOutbox());
  }
  void refresh() => notifyListeners();

  Future<void> updateSettings(void Function(Settings settings) change) async {
    change(settings);
    notifyListeners();
    await settings.save();
    _discovery?.announce();
  }

  Map<String, dynamic> hello() => {
        'app': 'perekid',
        'v': 1,
        ...self.toJson(),
        'port': port,
        'fp': identity?.fingerprint,
        'pairing': pairing.current != null,
        'visible': settings.visible,
      };

  // ---------------------------------------------------------------- коды

  PairingSlot openSlot(PairingMode mode, {Outgoing? content}) {
    final slot = pairing.open(mode, content: content);
    _discovery?.announce();
    notifyListeners();
    return slot;
  }

  void closeSlot(PairingSlot slot) {
    pairing.close(slot);
    _discovery?.announce();
    notifyListeners();
  }

  String qrLink(PairingSlot slot) => PairLink(
        addresses: addresses.take(4).toList(),
        port: port,
        fingerprint: identity!.fingerprint,
        secret: slot.secret,
        name: settings.deviceName,
      ).toString();

  // ---------------------------------------------------------- подключение

  Future<ConnectResult> connectByLink(String raw) async {
    final link = PairLink.parse(raw);
    if (link == null) throw ConnectException('Это не QR-код Pereкид');
    if (link.fingerprint == identity?.fingerprint) {
      throw ConnectException('Это QR-код этого же устройства');
    }
    return _pair(
      PeerTarget(
          addresses: link.addresses,
          port: link.port,
          fingerprint: link.fingerprint),
      secret: link.secret,
    );
  }

  Future<ConnectResult> connectByCode(String code,
          {List<PeerTarget>? candidates}) =>
      _byCode(code, candidates).timeout(Timeouts.search,
          onTimeout: () => throw ConnectException(
              'Не нашли устройство за 30 секунд. Повторите или подключитесь по IP-адресу.'));

  Future<ConnectResult> _byCode(
      String code, List<PeerTarget>? candidates) async {
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw ConnectException('Код состоит из 6 цифр');
    }
    if (pairing.current?.code == code) {
      throw ConnectException(
          'Это код этого устройства. Введите его на другом.');
    }
    ConnectException? last;
    final tried = <String>{};

    Future<ConnectResult?> attempt(List<PeerTarget> targets) async {
      for (final target in targets) {
        if (!tried.add(target.fingerprint)) continue;
        try {
          return await _pair(target, code: code);
        } on ConnectException catch (error) {
          last = error;
        }
      }
      return null;
    }

    var result = await attempt(candidates ??
        [
          for (final peer in peers)
            if (peer.pairing) peer.target
        ]);
    if (result == null && candidates == null) {
      final found =
          await scanSubnet(addresses, defaultPort, identity!.fingerprint);
      result = await attempt([
        for (final item in found)
          if (item.hello['pairing'] == true) item.target
      ]);
    }
    if (result != null) return result;
    throw last ??
        ConnectException(
            'Устройство с таким кодом не найдено. Проверьте, что оба устройства '
            'в одной Wi-Fi сети и на другом открыт экран с кодом.');
  }

  Future<ConnectResult> _pair(PeerTarget target,
      {String? code, String? secret}) async {
    final client = await PeerClient.connect(target);
    try {
      final reply = await client.postJson('/v1/pair', {
        'code': code,
        'secret': secret,
        'device': self.toJson(),
        'fp': identity!.fingerprint,
        'port': port,
      });
      final body = reply.body;
      if (reply.status != 200) {
        throw ConnectException(switch (body['error']) {
          'expired' => 'Срок действия кода истёк — возьмите новый',
          'used' => 'Этот код уже использован — возьмите новый',
          'locked' => 'Слишком много попыток. Подождите минуту',
          _ => 'Неверный код',
        });
      }
      final device = DeviceInfo.fromJson(body['device']);
      target.device = device;
      if (body['mode'] == 'receive') {
        target.ticket = body['ticket'] as String?;
        return ConnectResult.target(target);
      }
      final transfer = Transfer(
        id: body['id'] as String,
        token: body['token'] as String,
        direction: TransferDirection.receive,
        peer: device,
        items: [
          for (final file in body['files'] as List)
            FileMeta(safeFileName('${(file as Map)['name']}'),
                (file['size'] as num).toInt())
        ],
        isText: body['text'] == true,
      )
        ..remote = target
        ..peerTarget = target;
      _askUser(transfer);
      return ConnectResult.incoming(transfer);
    } on ConnectException {
      rethrow;
    } catch (error) {
      throw ConnectException(describeError(error));
    } finally {
      client.close();
    }
  }

  // ------------------------------------------------------------- отправка

  /// Отправка на выбранное устройство (получатель должен подтвердить).
  Transfer send(PeerTarget target, Outgoing content) {
    final transfer = Transfer(
      id: randomHex(16),
      token: randomHex(16),
      direction: TransferDirection.send,
      peer: target.device ??
          const DeviceInfo(id: '', name: 'Устройство', os: ''),
      items: content.metas(),
      isText: content.isText,
      status: TransferStatus.connecting,
    )
      ..text = content.text
      ..remote = target
      ..peerTarget = target;
    _track(transfer);
    _retry[transfer.id] = (target, content);
    if (_retry.length > 20) _retry.remove(_retry.keys.first);
    unawaited(_push(transfer, target, content));
    return transfer;
  }

  Future<void> _push(
      Transfer transfer, PeerTarget target, Outgoing content) async {
    PeerClient? client;
    try {
      client = await PeerClient.connect(target);
      if (transfer.status.isFinished) return;
      transfer.cancelToken.onCancel(client.close);
      transfer.setStatus(TransferStatus.waiting);
      sawNetwork();
      final files = [for (final item in transfer.items) item.toJson()];
      final contact = contacts.byFingerprint(target.fingerprint);
      final key = contact?.key;
      final reply = await client.postJson(
        '/v1/offer',
        {
          'id': transfer.id,
          'token': transfer.token,
          'device': self.toJson(),
          'ticket': target.ticket,
          'text': transfer.isText,
          'files': files,
          'fp': identity!.fingerprint,
          'port': port,
          if (key != null)
            'proof': offerProof(key,
                senderId: settings.deviceId,
                receiverId: contact!.id,
                transferId: transfer.id,
                token: transfer.token,
                isText: transfer.isText,
                files: files),
        },
        timeout: decisionTimeout + const Duration(seconds: 20),
      );
      if (reply.status != 200) {
        transfer.setStatus(
            TransferStatus.failed,
            reply.body['error'] == 'busy'
                ? 'Получатель занят, попробуйте позже'
                : 'Получатель не принял запрос');
        return;
      }
      if (reply.body['reason'] == 'timeout') {
        transfer.setStatus(
            TransferStatus.failed, 'Получатель не ответил вовремя');
        return;
      }
      if (reply.body['accepted'] != true) {
        transfer.setStatus(TransferStatus.rejected);
        return;
      }
      transfer.setStatus(TransferStatus.transferring);
      if (content.isText) {
        final bytes = utf8.encode(content.text!);
        await client.upload('/v1/t/${transfer.id}/file/0', transfer,
            Stream.value(bytes), bytes.length);
      } else {
        for (var i = 0; i < content.files.length; i++) {
          transfer.currentIndex = i;
          final file = content.files[i];
          await client.upload('/v1/t/${transfer.id}/file/$i', transfer,
              file.openRead(), file.size);
          transfer.received.add(i);
          transfer.touch();
        }
      }
      transfer.setStatus(TransferStatus.done);
    } catch (error) {
      await _explainFailure(transfer, target, error);
    } finally {
      client?.close();
    }
  }

  Future<void> _pull(Transfer transfer, PeerTarget target) async {
    PeerClient? client;
    try {
      client = await PeerClient.connect(target);
      if (transfer.status.isFinished) return;
      transfer.cancelToken.onCancel(client.close);
      final accepted = await client.postJson(
          '/v1/t/${transfer.id}/accept', const {},
          token: transfer.token);
      if (accepted.status != 200) {
        throw TransferError('Отправитель больше не ждёт');
      }
      for (var i = 0; i < transfer.items.length; i++) {
        final response = await client.download(
            '/v1/t/${transfer.id}/file/$i', transfer.token);
        await receiveItem(
            transfer,
            i,
            guardStream(
                response.timeout(Timeouts.stall), transfer.cancelToken));
      }
      await client.postJson('/v1/t/${transfer.id}/done', const {},
          token: transfer.token);
      transfer.setStatus(TransferStatus.done);
    } catch (error) {
      await _explainFailure(transfer, target, error);
    } finally {
      client?.close();
    }
  }

  /// Отличает отмену на другой стороне от обрыва связи.
  Future<void> _explainFailure(
      Transfer transfer, PeerTarget target, Object error) async {
    if (transfer.status.isFinished) return;
    PeerClient? client;
    String? remote;
    try {
      client = await PeerClient.connect(target);
      final reply = await client.postJson(
          '/v1/t/${transfer.id}/status', const {},
          token: transfer.token);
      remote = reply.body['status'] as String?;
    } catch (_) {
      remote = null;
    } finally {
      client?.close();
    }
    if (remote == 'cancelled') {
      transfer.setStatus(
          TransferStatus.cancelled, 'Отменено на другом устройстве');
    } else if (remote == 'rejected') {
      transfer.setStatus(TransferStatus.rejected);
    } else {
      fail(transfer, describeError(error));
    }
  }

  /// Принимает содержимое одного файла (или текста) из потока.
  Future<void> receiveItem(
      Transfer transfer, int index, Stream<List<int>> body) async {
    final item = transfer.items[index];
    transfer.currentIndex = index;
    if (transfer.isText) {
      final buffer = BytesBuilder();
      await for (final chunk in body) {
        buffer.add(chunk);
        transfer.addBytes(chunk.length);
        if (buffer.length > item.size) throw TransferError('Лишние данные');
      }
      if (buffer.length != item.size) {
        throw TransferError('Текст получен не полностью');
      }
      transfer.text = utf8.decode(buffer.takeBytes(), allowMalformed: true);
    } else {
      final file = await storage.create(item.name, item.size);
      try {
        var count = 0;
        await for (final chunk in body) {
          count += chunk.length;
          if (count > item.size) throw TransferError('Лишние данные');
          await file.write(chunk);
          transfer.addBytes(chunk.length);
        }
        if (count != item.size) {
          throw TransferError('Файл получен не полностью');
        }
        final saved = await file.commit();
        item
          ..name = saved.name.isEmpty ? item.name : saved.name
          ..location = saved.location;
      } catch (_) {
        await file.abort();
        rethrow;
      }
    }
    transfer.received.add(index);
    transfer.touch();
  }

  // -------------------------------------------------------------- решения

  void accept(Transfer transfer) {
    if (!pending.remove(transfer) || transfer.status.isFinished) return;
    transfer.setStatus(TransferStatus.transferring);
    final target = transfer.remote;
    if (target != null) {
      unawaited(_pull(transfer, target));
    } else if (!transfer.decision.isCompleted) {
      transfer.decision.complete(true);
    }
    notifyListeners();
  }

  void reject(Transfer transfer) {
    if (!pending.remove(transfer)) return;
    transfer.setStatus(TransferStatus.rejected);
    if (transfer.remote != null) unawaited(_tellPeer(transfer, 'reject'));
  }

  void cancel(Transfer transfer) {
    if (transfer.status.isFinished) return;
    transfer.setStatus(TransferStatus.cancelled);
    transfer.cancelToken.cancel();
    if (transfer.remote != null) unawaited(_tellPeer(transfer, 'cancel'));
  }

  void fail(Transfer transfer, String message) {
    transfer.setStatus(TransferStatus.failed, message);
    transfer.cancelToken.cancel();
  }

  Future<void> _tellPeer(Transfer transfer, String action) async {
    PeerClient? client;
    try {
      client = await PeerClient.connect(transfer.remote!);
      await client.postJson('/v1/t/${transfer.id}/$action', const {},
          token: transfer.token);
    } catch (_) {
      // Другая сторона узнает об этом по таймауту.
    } finally {
      client?.close();
    }
  }

  // ------------------------------------------------- вызывается сервером

  Transfer? find(String id) => _all[id];

  void peerPaired(DeviceInfo device) {
    _events.add(PeerPairedEvent(device));
    _discovery?.announce();
    notifyListeners();
  }

  Transfer hostOutgoing(Outgoing content, DeviceInfo device,
      {PeerTarget? from}) {
    final transfer = Transfer(
      id: randomHex(16),
      token: randomHex(16),
      direction: TransferDirection.send,
      peer: device,
      items: content.metas(),
      isText: content.isText,
    )
      ..text = content.text
      ..peerTarget = from;
    outgoing[transfer.id] = content;
    _track(transfer);
    _events.add(OutgoingStartedEvent(transfer));
    _discovery?.announce();
    return transfer;
  }

  Transfer hostIncoming(String id, String token, DeviceInfo device,
      List<FileMeta> files, bool isText,
      {List<Object?> rawFiles = const [], String? proof, PeerTarget? from}) {
    final transfer = Transfer(
      id: id,
      token: token,
      direction: TransferDirection.receive,
      peer: device,
      items: files,
      isText: isText,
    )..peerTarget = from;
    final contact = contacts.byId(device.id);
    final key = contact?.key;
    final verified = key != null &&
        proof != null &&
        sameSecret(
            proof,
            offerProof(key,
                senderId: device.id,
                receiverId: settings.deviceId,
                transferId: id,
                token: token,
                isText: isText,
                files: rawFiles));
    if (verified) {
      transfer.verified = true;
      if (contact!.name != device.name) {
        contact.name = device.name;
        contacts.save();
      }
    } else if (key != null) {
      transfer.warning =
          'Называет себя «${contact!.name}», но ключ привязки не совпадает';
    } else if (contacts.all
        .any((c) => c.linked && c.id != device.id && c.name == device.name)) {
      transfer.warning = 'Имя как у привязанного устройства, но это не оно';
    }
    if (verified && contact!.autoAccept) {
      _track(transfer);
      pending.add(transfer);
      accept(transfer);
      _events.add(AutoAcceptedEvent(transfer));
      notifier.notify('Принимаем от ${contact.name}', transfer.summary);
    } else {
      _askUser(transfer);
    }
    return transfer;
  }

  // ----------------------------------------------------------- внутреннее

  void _askUser(Transfer transfer) {
    _track(transfer);
    pending.add(transfer);
    _events.add(IncomingRequestEvent(transfer));
    notifyListeners();
  }

  void _track(Transfer transfer) {
    _all[transfer.id] = transfer;
    active.add(transfer);
    var finished = false;
    transfer.addListener(() {
      if (!transfer.status.isFinished) {
        _updateBusy();
        _reportProgress(transfer);
      } else if (!finished) {
        finished = true;
        _finish(transfer);
      }
    });
    notifyListeners();
  }

  void _finish(Transfer transfer) {
    pending.remove(transfer);
    active.remove(transfer);
    outgoing.remove(transfer.id);
    if (!transfer.decision.isCompleted) transfer.decision.complete(false);
    history.add(HistoryEntry.of(transfer, settings.deviceName));
    _updateBusy();
    if (transfer.status == TransferStatus.done) {
      _retry.remove(transfer.id);
      sawNetwork();
      _noteDevice(transfer);
    }
    final incoming = transfer.direction == TransferDirection.receive;
    if (transfer.status == TransferStatus.done) {
      notifier.notify(incoming ? 'Получено' : 'Доставлено',
          '${transfer.title} · ${transfer.peer.name}');
    } else if (transfer.status == TransferStatus.failed) {
      notifier.notify(
          'Передача не выполнена', '${transfer.title} · ${transfer.error}');
    }
    notifyListeners();
  }

  /// После удачной передачи устройство попадает в список, чтобы его можно
  /// было добавить в избранное. Известные записи здесь не меняются.
  void _noteDevice(Transfer transfer) {
    final target = transfer.peerTarget;
    final device = transfer.peer;
    if (target == null ||
        device.id.isEmpty ||
        target.fingerprint.length != 64 ||
        contacts.byId(device.id) != null) {
      return;
    }
    contacts.put(Contact(
        id: device.id,
        fingerprint: target.fingerprint,
        name: device.name,
        os: device.os,
        port: target.port,
        addresses: target.addresses));
  }

  void _reportProgress(Transfer transfer) {
    if (transfer.status != TransferStatus.transferring) return;
    final now = DateTime.now();
    if (now.difference(_lastProgress) < const Duration(seconds: 1)) return;
    _lastProgress = now;
    notifier.progress('${transfer.title} · ${transfer.peer.name}',
        (transfer.progress * 100).floor());
  }

  void _updateBusy() {
    final busy = active.any((t) => t.status == TransferStatus.transferring);
    if (busy == _busy) return;
    _busy = busy;
    notifier.setBusy(busy, 'Идёт передача файлов');
  }

  Future<void> _tick() async {
    final now = DateTime.now();
    for (final transfer in List<Transfer>.of(active)) {
      final idle = now.difference(transfer.lastActivity);
      switch (transfer.status) {
        case TransferStatus.transferring:
          if (idle > Timeouts.stall) {
            fail(transfer, 'Связь пропала во время передачи. Повторите.');
          }
        case TransferStatus.connecting:
          if (idle > const Duration(seconds: 20)) {
            fail(transfer, 'Не удалось подключиться. Повторите.');
          }
        default:
          if (idle > decisionTimeout + const Duration(seconds: 30)) {
            fail(transfer, 'Нет ответа от другого устройства');
          }
      }
    }
    if (pairing.expireIfNeeded()) notifyListeners();
    unawaited(pumpOutbox());
    if (_ticks == 5) notifyListeners();
    if (++_ticks % 2 == 0) {
      final next = await localAddresses();
      if (!listEquals(next, addresses)) {
        addresses = next;
        notifyListeners();
      }
    }
  }
}
