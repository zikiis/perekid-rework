import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'engine.dart';
import 'network.dart';

class Peer {
  Peer(this.device, this.target, this.pairing, {this.scanned = false})
      : seen = DateTime.now();

  /// Найден прямым опросом, а не рассылкой.
  final bool scanned;
  final DeviceInfo device;
  final PeerTarget target;
  final bool pairing;
  final DateTime seen;
}

/// Поиск устройств: UDP broadcast и multicast, а если они не проходят —
/// прямой опрос адресов локальной сети.
class Discovery {
  Discovery(this.engine);

  static const int port = 47818;
  static final InternetAddress _group = InternetAddress('239.255.78.17');

  final Engine engine;
  RawDatagramSocket? _socket;
  Timer? _timer;
  bool _scanning = false;
  int _ticks = 0;
  final Map<String, Peer> _peers = {};

  List<Peer> get peers => _peers.values.toList()
    ..sort((a, b) => a.device.name.compareTo(b.device.name));

  Future<void> start() async {
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port,
          reuseAddress: true);
      socket.broadcastEnabled = true;
      try {
        socket.joinMulticast(_group);
      } on Exception {
        // Нет сети с multicast — остаётся broadcast.
      }
      _socket = socket;
      socket.listen(_onEvent, onError: (Object _) {});
    } on SocketException {
      // Порт занят или запрещён — остаётся прямой опрос.
    }
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      announce();
      _prune();
      // Примерно раз в 20 секунд, пока рассылка никого не нашла.
      if (++_ticks % 10 == 2) unawaited(_scan());
    });
    _send('query');
    announce();
  }

  Future<void> _scan() async {
    if (_scanning || _peers.values.any((peer) => !peer.scanned)) return;
    _scanning = true;
    try {
      final found = await scanSubnet(engine.addresses, Engine.defaultPort,
          engine.identity!.fingerprint);
      for (final item in found) {
        final id = item.hello['id'];
        if (_timer == null ||
            item.hello['visible'] == false ||
            id is! String ||
            id == engine.settings.deviceId ||
            _peers[id]?.scanned == false) {
          continue;
        }
        final device = DeviceInfo.fromJson(item.hello);
        item.target.device = device;
        _peers[id] = Peer(
            device, item.target, item.hello['pairing'] == true,
            scanned: true);
      }
      engine.peersChanged();
    } finally {
      _scanning = false;
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _send('bye');
    _socket?.close();
    _socket = null;
  }

  void announce() {
    if (engine.settings.visible) _send('here');
  }

  void _send(String type, [InternetAddress? to]) {
    final data = utf8.encode(jsonEncode({...engine.hello(), 't': type}));
    for (final own in engine.addresses) {
      final targets = to != null
          ? [to]
          : [
              InternetAddress('255.255.255.255'),
              _group,
              InternetAddress('${own.substring(0, own.lastIndexOf('.'))}.255'),
            ];
      for (final target in targets) {
        unawaited(_sendOnce(InternetAddress(own), target, data));
      }
    }
  }

  /// Отдельный сокет на каждую отправку: Dart закрывает сокет после ошибки,
  /// и один недоступный адрес не должен отключать весь поиск.
  Future<void> _sendOnce(
      InternetAddress from, InternetAddress to, List<int> data) async {
    try {
      final socket = await RawDatagramSocket.bind(from, 0);
      socket.listen((_) {}, onError: (Object _) {});
      socket.broadcastEnabled = true;
      socket.send(data, to, port);
      socket.close();
    } on Exception {
      // Интерфейс временно недоступен.
    }
  }

  void _onEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final datagram = _socket?.receive();
    if (datagram == null) return;
    try {
      final message =
          jsonDecode(utf8.decode(datagram.data)) as Map<String, dynamic>;
      final id = message['id'];
      if (message['app'] != 'perekid' ||
          id is! String ||
          id == engine.settings.deviceId) {
        return;
      }
      if (message['t'] == 'bye') {
        if (_peers.remove(id) != null) engine.peersChanged();
        return;
      }
      final fingerprint = message['fp'];
      final peerPort = message['port'];
      if (fingerprint is! String || peerPort is! int) return;
      final device = DeviceInfo.fromJson(message);
      final peer = Peer(
        device,
        PeerTarget(
          addresses: [datagram.address.address],
          port: peerPort,
          fingerprint: fingerprint,
          device: device,
        ),
        message['pairing'] == true,
      );
      final old = _peers[id];
      _peers[id] = peer;
      if (old == null ||
          old.device.name != device.name ||
          old.scanned ||
          old.pairing != peer.pairing ||
          old.target.fingerprint != fingerprint) {
        engine.peersChanged();
      }
      if (message['t'] == 'query' && engine.settings.visible) {
        _send('here', datagram.address);
      }
    } catch (_) {
      // Чужой или повреждённый пакет.
    }
  }

  void _prune() {
    final before = _peers.length;
    final now = DateTime.now();
    _peers.removeWhere((_, peer) =>
        now.difference(peer.seen) > Duration(seconds: peer.scanned ? 45 : 8));
    if (before != _peers.length) engine.peersChanged();
  }
}
