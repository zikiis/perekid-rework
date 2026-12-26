import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'engine.dart';

class Peer {
  Peer(this.device, this.target, this.pairing) : seen = DateTime.now();
  final DeviceInfo device;
  final PeerTarget target;
  final bool pairing;
  final DateTime seen;
}

/// Поиск устройств в локальной сети через UDP broadcast и multicast.
class Discovery {
  Discovery(this.engine);

  static const int port = 47818;
  static final InternetAddress _group = InternetAddress('239.255.78.17');

  final Engine engine;
  RawDatagramSocket? _socket;
  Timer? _timer;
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
      return;
    }
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      announce();
      _prune();
    });
    _send('query');
    announce();
  }

  void stop() {
    _timer?.cancel();
    _send('bye');
    _socket?.close();
    _socket = null;
  }

  void announce() {
    if (engine.settings.visible) _send('here');
  }

  void _send(String type, [InternetAddress? to, int? toPort]) {
    final socket = _socket;
    if (socket == null) return;
    final data = utf8.encode(jsonEncode({...engine.hello(), 't': type}));
    final targets = to != null
        ? <InternetAddress>[to]
        : <InternetAddress>[
            InternetAddress('255.255.255.255'),
            _group,
            for (final a in engine.addresses)
              InternetAddress('${a.substring(0, a.lastIndexOf('.'))}.255'),
          ];
    for (final target in targets) {
      try {
        socket.send(data, target, toPort ?? port);
      } on Exception {
        // Интерфейс временно недоступен.
      }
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
          old.pairing != peer.pairing ||
          old.target.fingerprint != fingerprint) {
        engine.peersChanged();
      }
      if (message['t'] == 'query' && engine.settings.visible) {
        _send('here', datagram.address, datagram.port);
      }
    } catch (_) {
      // Чужой или повреждённый пакет.
    }
  }

  void _prune() {
    final before = _peers.length;
    final now = DateTime.now();
    _peers.removeWhere(
        (_, peer) => now.difference(peer.seen) > const Duration(seconds: 8));
    if (before != _peers.length) engine.peersChanged();
  }
}
