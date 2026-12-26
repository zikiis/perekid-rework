import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:perekid/core/engine.dart';

class Node {
  Node(this.engine, this.root);
  final Engine engine;
  final Directory root;
  final List<Transfer> incoming = [];
  final List<Transfer> automatic = [];
  final List<LinkRequest> links = [];

  static Future<Node> start(String name,
      {Duration decision = const Duration(seconds: 30)}) async {
    final root = await Directory.systemTemp.createTemp('perekid_$name');
    final engine = Engine(
      dataDirectory: '${root.path}/data',
      os: 'test',
      defaultName: name,
      discoveryEnabled: false,
      preferredPort: 0,
      decisionTimeout: decision,
    );
    engine.storage = IoStorage(() => '${root.path}/downloads');
    await engine.load();
    await engine.start();
    final node = Node(engine, root);
    engine.events.listen((event) {
      if (event is IncomingRequestEvent) node.incoming.add(event.transfer);
      if (event is AutoAcceptedEvent) node.automatic.add(event.transfer);
      if (event is LinkRequestEvent) node.links.add(event.request);
    });
    return node;
  }

  PeerTarget get target => PeerTarget(
        addresses: ['127.0.0.1'],
        port: engine.port,
        fingerprint: engine.identity!.fingerprint,
        device: engine.self,
      );

  Future<void> dispose() async {
    await engine.stop();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await root.delete(recursive: true);
  }
}

Future<void> until(bool Function() ready) async {
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (!ready()) {
    if (DateTime.now().isAfter(end)) fail('Не дождались состояния');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late Node a;
  late Node b;

  setUp(() async {
    a = await Node.start('A');
    b = await Node.start('B');
  });

  tearDown(() async {
    await a.dispose();
    await b.dispose();
  });

  Future<Contact> linkDevices() async {
    String? code;
    final future =
        a.engine.link(b.target, onCode: (value) => code = value);
    await until(() => b.links.isNotEmpty);
    expect(b.links.single.code, code);
    b.engine.answerLink(b.links.single, accept: true, autoAccept: true);
    return future;
  }

  test('привязка и автоприём с общей историей', () async {
    await linkDevices();
    final sent = a.engine.send(b.target, Outgoing.text('без вопроса'));
    await until(() => sent.status.isFinished && b.automatic.isNotEmpty);
    await until(() => b.automatic.single.status.isFinished);
    expect(sent.status, TransferStatus.done);
    expect(b.automatic.single.verified, isTrue);
    expect(b.incoming, isEmpty);
    expect(b.engine.history.entries.single.peerId, a.engine.settings.deviceId);
  });

  test('чужой ключ не даёт автоприёма', () async {
    final contact = await linkDevices();
    contact.key = '0' * 64;
    final sent = a.engine.send(b.target, Outgoing.text('подделка'));
    await until(() => b.incoming.isNotEmpty);
    expect(b.incoming.single.verified, isFalse);
    expect(b.incoming.single.warning, isNotNull);
    expect(b.automatic, isEmpty);
    b.engine.reject(b.incoming.single);
    await until(() => sent.status.isFinished);
    expect(sent.status, TransferStatus.rejected);
  });

  test('отзыв привязки возвращает подтверждение', () async {
    final contact = await linkDevices();
    await a.engine.revoke(contact);
    expect(contact.linked, isFalse);
    expect(
        b.engine.contacts.byId(a.engine.settings.deviceId)!.linked, isFalse);
    a.engine.send(b.target, Outgoing.text('снова спроси'));
    await until(() => b.incoming.isNotEmpty);
    expect(b.automatic, isEmpty);
    b.engine.reject(b.incoming.single);
  });

  test('отклонённая привязка не сохраняется', () async {
    final future = expectLater(a.engine.link(b.target, onCode: (_) {}),
        throwsA(isA<ConnectException>()));
    await until(() => b.links.isNotEmpty);
    b.engine.answerLink(b.links.single, accept: false);
    await future;
    expect(a.engine.contacts.all, isEmpty);
    expect(b.engine.contacts.all, isEmpty);
  });

  test('отложенная отправка уходит и удаляется из очереди', () async {
    final contact = a.engine.remember(b.target, favorite: true)!;
    await a.engine.enqueue(contact, Outgoing.text('из очереди'));
    await until(() => b.incoming.isNotEmpty);
    b.engine.accept(b.incoming.single);
    await until(() => a.engine.outbox.items.isEmpty);
    expect(b.incoming.single.text, 'из очереди');
  });

  test('подключение по IP и порту', () async {
    final target = await a.engine.probe('127.0.0.1:${b.engine.port}');
    expect(target.device!.name, 'B');
    expect(target.fingerprint, b.engine.identity!.fingerprint);
    await expectLater(a.engine.probe('127.0.0.1:${a.engine.port}'),
        throwsA(isA<ConnectException>()));
    await expectLater(
        a.engine.probe('не адрес'), throwsA(isA<ConnectException>()));
  });

  test('нет ответа: понятная ошибка и повтор', () async {
    final slow =
        await Node.start('Slow', decision: const Duration(seconds: 1));
    final sent = a.engine.send(slow.target, Outgoing.text('эй'));
    await until(() => sent.status.isFinished);
    expect(sent.status, TransferStatus.failed);
    expect(sent.error, contains('не ответил'));
    expect(a.engine.canRetry(sent), isTrue);
    await slow.dispose();
  });
}
