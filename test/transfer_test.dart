import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:perekid/core/engine.dart';
import 'package:perekid/core/util.dart';

/// Настоящий узел Pereкид: свой сертификат, сервер и папка.
class Node {
  Node(this.engine, this.root);
  final Engine engine;
  final Directory root;
  final List<Transfer> incoming = [];
  final List<Transfer> hosted = [];

  static Future<Node> start(String name) async {
    final root = await Directory.systemTemp.createTemp('perekid_$name');
    final engine = Engine(
      dataDirectory: '${root.path}/data',
      os: 'test',
      defaultName: name,
      discoveryEnabled: false,
      preferredPort: 0,
    );
    engine.storage = IoStorage(() => '${root.path}/downloads');
    await engine.load();
    await engine.start();
    expect(engine.startError, isNull);
    final node = Node(engine, root);
    engine.events.listen((event) {
      if (event is IncomingRequestEvent) node.incoming.add(event.transfer);
      if (event is OutgoingStartedEvent) node.hosted.add(event.transfer);
    });
    return node;
  }

  PeerTarget get target => PeerTarget(
        addresses: ['127.0.0.1'],
        port: engine.port,
        fingerprint: engine.identity!.fingerprint,
        device: engine.self,
      );

  Future<IoSourceFile> file(String name, List<int> bytes) async {
    final file = File('${root.path}/$name');
    await file.writeAsBytes(bytes);
    return IoSourceFile(file.path, name, bytes.length);
  }

  Future<void> dispose() async {
    await engine.stop();
    await root.delete(recursive: true);
  }
}

class SlowSource implements SourceFile {
  @override
  String get name => 'big.bin';
  @override
  int get size => 200 * 64 * 1024;
  @override
  Stream<List<int>> openRead() async* {
    for (var i = 0; i < 200; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      yield Uint8List(64 * 1024);
    }
  }
}

Future<void> until(bool Function() ready) async {
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (!ready()) {
    if (DateTime.now().isAfter(end)) fail('Не дождались состояния');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Uint8List pattern(int length) =>
    Uint8List.fromList(List.generate(length, (i) => (i * 31) % 251));

void main() {
  late Node phone;
  late Node pc;

  setUp(() async {
    phone = await Node.start('Phone');
    pc = await Node.start('PC');
  });

  tearDown(() async {
    await phone.dispose();
    await pc.dispose();
  });

  Future<Transfer> offer(Node from, Node to, Outgoing content) async {
    final sent = from.engine.send(to.target, content);
    await until(() => to.incoming.isNotEmpty);
    return sent;
  }

  test('текст доходит и попадает в историю обоих устройств', () async {
    final sent = await offer(phone, pc, Outgoing.text('Привет, мир!'));
    final received = pc.incoming.single;
    expect(received.peer.name, 'Phone');
    pc.engine.accept(received);
    await until(() => sent.status.isFinished && received.status.isFinished);
    expect(sent.status, TransferStatus.done);
    expect(received.text, 'Привет, мир!');
    expect(pc.engine.history.entries.single.statusLine,
        'Доставлено с Phone на PC');
    expect(phone.engine.history.entries, hasLength(1));
  });

  for (final reverse in [false, true]) {
    test('несколько файлов, направление ${reverse ? 'PC → Phone' : 'Phone → PC'}',
        () async {
      final from = reverse ? pc : phone;
      final to = reverse ? phone : pc;
      final data = [pattern(3 * 1024 * 1024 + 7), <int>[], pattern(10)];
      final files = [
        await from.file('Отчёт (1).zip', data[0]),
        await from.file('empty.txt', data[1]),
        await from.file('фото.jpg', data[2]),
      ];
      final sent = await offer(from, to, Outgoing.files(files));
      final received = to.incoming.single;
      // До подтверждения ничего не сохраняется.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(Directory('${to.root.path}/downloads').existsSync(), isFalse);
      to.engine.accept(received);
      await until(() => sent.status.isFinished && received.status.isFinished);
      expect(sent.status, TransferStatus.done);
      expect(received.status, TransferStatus.done);
      for (var i = 0; i < data.length; i++) {
        expect(await File(received.items[i].location!).readAsBytes(), data[i]);
      }
    });
  }

  test('отклонение', () async {
    final sent = await offer(phone, pc, Outgoing.text('нет'));
    pc.engine.reject(pc.incoming.single);
    await until(() => sent.status.isFinished);
    expect(sent.status, TransferStatus.rejected);
  });

  test('отправка по коду получателя', () async {
    final slot = pc.engine.openSlot(PairingMode.receive);
    final result = await phone.engine
        .connectByCode(slot.code, candidates: [pc.target]);
    final sent = phone.engine.send(result.target!, Outgoing.text('по коду'));
    await until(() => pc.incoming.isNotEmpty);
    pc.engine.accept(pc.incoming.single);
    await until(() => sent.status.isFinished);
    expect(sent.status, TransferStatus.done);
  });

  test('получение по QR отправителя', () async {
    final bytes = pattern(500000);
    final file = await pc.file('qr.bin', bytes);
    final slot =
        pc.engine.openSlot(PairingMode.send, content: Outgoing.files([file]));
    final link = PairLink(
      addresses: ['127.0.0.1'],
      port: pc.engine.port,
      fingerprint: pc.engine.identity!.fingerprint,
      secret: slot.secret,
      name: 'PC',
    ).toString();
    final result = await phone.engine.connectByLink(link);
    final received = result.transfer!;
    phone.engine.accept(received);
    await until(() =>
        received.status.isFinished &&
        pc.hosted.isNotEmpty &&
        pc.hosted.single.status.isFinished);
    expect(received.status, TransferStatus.done);
    expect(pc.hosted.single.status, TransferStatus.done);
    expect(await File(received.items.single.location!).readAsBytes(), bytes);
    // Повторно тот же QR не работает.
    await expectLater(
        phone.engine.connectByLink(link), throwsA(isA<ConnectException>()));
  });

  test('неверный и повторный код', () async {
    final slot = pc.engine.openSlot(PairingMode.receive);
    final wrong = slot.code == '000000' ? '000001' : '000000';
    await expectLater(
        phone.engine.connectByCode(wrong, candidates: [pc.target]),
        throwsA(isA<ConnectException>()));
    await phone.engine.connectByCode(slot.code, candidates: [pc.target]);
    await expectLater(
        phone.engine.connectByCode(slot.code, candidates: [pc.target]),
        throwsA(isA<ConnectException>()));
  });

  test('срок кода и блокировка перебора', () {
    final manager = PairingManager();
    final old = manager.open(PairingMode.receive, ttl: Duration.zero);
    expect(manager.check(code: old.code, address: 'a').outcome,
        PairOutcome.expired);
    final slot = manager.open(PairingMode.receive);
    final wrong = slot.code == '000000' ? '000001' : '000000';
    for (var i = 0; i < 4; i++) {
      expect(manager.check(code: wrong, address: 'b').outcome,
          PairOutcome.wrong);
    }
    expect(manager.check(code: wrong, address: 'b').outcome,
        PairOutcome.locked);
    expect(manager.check(code: slot.code, address: 'b').outcome,
        isNot(PairOutcome.ok));
  });

  for (final bySender in [true, false]) {
    test('отмена ${bySender ? 'отправителем' : 'получателем'}', () async {
      final sent = await offer(phone, pc, Outgoing.files([SlowSource()]));
      final received = pc.incoming.single;
      pc.engine.accept(received);
      await until(() => received.doneBytes > 0);
      if (bySender) {
        phone.engine.cancel(sent);
      } else {
        pc.engine.cancel(received);
      }
      await until(() => sent.status.isFinished && received.status.isFinished);
      expect(sent.status, TransferStatus.cancelled);
      expect(received.status, TransferStatus.cancelled);
      await until(() {
        final folder = Directory('${pc.root.path}/downloads');
        return !folder.existsSync() || folder.listSync().isEmpty;
      });
    });
  }

  test('история переживает перезапуск', () async {
    final sent = await offer(phone, pc, Outgoing.text('сохранить'));
    pc.engine.accept(pc.incoming.single);
    await until(() => sent.status.isFinished);
    await phone.engine.history.flush();
    final again = History(phone.engine.dataDirectory);
    await again.load();
    expect(again.entries.single.text, 'сохранить');
  });

  test('опасные имена файлов', () {
    expect(safeFileName('../../etc/passwd'), 'passwd');
    expect(safeFileName(r'C:\Windows\a?.txt'), 'a_.txt');
    expect(safeFileName('CON.txt'), '_CON.txt');
    expect(safeFileName('...'), 'file');
  });
}
