import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'cancel.dart';
import 'discovery.dart';
import 'models.dart';
import 'network.dart';
import 'pairing.dart';
import 'peer_client.dart';
import 'peer_server.dart';
import 'security.dart';
import 'storage.dart';
import 'store.dart';
import 'transfer.dart';
import 'util.dart';

export 'cancel.dart' show TransferError, ConnectException;
export 'discovery.dart' show Peer;
export 'models.dart';
export 'pairing.dart';
export 'storage.dart';
export 'store.dart';
export 'transfer.dart';

/// Связь ядра с системой: уведомления и защита фоновой передачи.
abstract class Notifier {
  void notify(String title, String body);
  void setBusy(bool busy, String text);
}

class SilentNotifier implements Notifier {
  const SilentNotifier();
  @override
  void notify(String title, String body) {}
  @override
  void setBusy(bool busy, String text) {}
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
  });

  static const int defaultPort = 47817;

  final String dataDirectory;
  final String os;
  final String defaultName;
  final String defaultDownloads;
  final Notifier notifier;
  final bool discoveryEnabled;
  final int preferredPort;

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

  /// Быстрая часть запуска: настройки и история.
  Future<void> load() async {
    await Directory(dataDirectory).create(recursive: true);
    settings = await Settings.load(dataDirectory, defaultName);
    history = History(dataDirectory);
    await history.load();
    history.addListener(notifyListeners);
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
  }

  void peersChanged() => notifyListeners();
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
      {List<PeerTarget>? candidates}) async {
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
      final reply = await client.postJson('/v1/pair',
          {'code': code, 'secret': secret, 'device': self.toJson()});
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
      )..remote = target;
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
      ..remote = target;
    _track(transfer);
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
      final reply = await client.postJson(
        '/v1/offer',
        {
          'id': transfer.id,
          'token': transfer.token,
          'device': self.toJson(),
          'ticket': target.ticket,
          'text': transfer.isText,
          'files': [for (final item in transfer.items) item.toJson()],
        },
        timeout: const Duration(seconds: 150),
      );
      if (reply.status != 200) {
        transfer.setStatus(
            TransferStatus.failed,
            reply.body['error'] == 'busy'
                ? 'Получатель занят, попробуйте позже'
                : 'Получатель не принял запрос');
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
            transfer, i, guardStream(response, transfer.cancelToken));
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

  Transfer hostOutgoing(Outgoing content, DeviceInfo device) {
    final transfer = Transfer(
      id: randomHex(16),
      token: randomHex(16),
      direction: TransferDirection.send,
      peer: device,
      items: content.metas(),
      isText: content.isText,
    )..text = content.text;
    outgoing[transfer.id] = content;
    _track(transfer);
    _events.add(OutgoingStartedEvent(transfer));
    _discovery?.announce();
    return transfer;
  }

  Transfer hostIncoming(String id, String token, DeviceInfo device,
      List<FileMeta> files, bool isText) {
    final transfer = Transfer(
      id: id,
      token: token,
      direction: TransferDirection.receive,
      peer: device,
      items: files,
      isText: isText,
    );
    _askUser(transfer);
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
      if (transfer.status == TransferStatus.transferring) {
        if (idle > const Duration(seconds: 90)) {
          fail(transfer, 'Соединение потеряно');
        }
      } else if (idle > const Duration(minutes: 3)) {
        fail(transfer, 'Нет ответа от другого устройства');
      }
    }
    if (pairing.expireIfNeeded()) notifyListeners();
    if (++_ticks % 2 == 0) {
      final next = await localAddresses();
      if (!listEquals(next, addresses)) {
        addresses = next;
        notifyListeners();
      }
    }
  }
}
