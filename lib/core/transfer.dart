import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cancel.dart';
import 'models.dart';
import 'util.dart';

class Transfer extends ChangeNotifier {
  Transfer({
    required this.id,
    required this.token,
    required this.direction,
    required this.peer,
    required this.items,
    required this.isText,
    this.status = TransferStatus.waiting,
  });

  final String id;

  /// Секрет, без которого к передаче нельзя обратиться по сети.
  final String token;
  final TransferDirection direction;
  DeviceInfo peer;
  final List<FileMeta> items;
  final bool isText;

  TransferStatus status;

  /// Отправитель доказал, что это привязанное устройство.
  bool verified = false;

  /// Как снова найти другое устройство (для списка устройств).
  PeerTarget? peerTarget;
  String? warning;
  String? text;
  String? error;

  /// Задан, когда эта сторона сама подключается к другой (HTTP-клиент).
  PeerTarget? remote;

  final CancelToken cancelToken = CancelToken();
  final Completer<bool> decision = Completer<bool>();
  final Set<int> received = {};
  int currentIndex = 0;
  int doneBytes = 0;
  double speed = 0;
  DateTime lastActivity = DateTime.now();
  final Stopwatch _clock = Stopwatch();
  int _markBytes = 0;
  int _markMs = 0;

  int get totalBytes => items.fold(0, (sum, item) => sum + item.size);

  double get progress {
    if (status == TransferStatus.done) return 1.0;
    if (totalBytes == 0) return 0.0;
    return (doneBytes / totalBytes).clamp(0.0, 1.0).toDouble();
  }

  Duration? get eta => speed < 1
      ? null
      : Duration(seconds: ((totalBytes - doneBytes) / speed).ceil());

  String get title {
    if (isText) {
      final value = text?.trim() ?? '';
      if (value.isEmpty) return 'Текстовое сообщение';
      final line = value.split('\n').first;
      return line.length > 60
          ? '${String.fromCharCodes(line.runes.take(60))}…'
          : line;
    }
    if (items.length == 1) return items.first.name;
    return '${items.first.name} и ещё ${items.length - 1}';
  }

  String get summary => isText
      ? 'Текст · ${formatBytes(totalBytes)}'
      : '${filesCount(items.length)} · ${formatBytes(totalBytes)}';

  void setStatus(TransferStatus next, [String? message]) {
    if (status.isFinished) return;
    status = next;
    error = message;
    lastActivity = DateTime.now();
    if (next == TransferStatus.transferring) _clock.start();
    if (next.isFinished) _clock.stop();
    notifyListeners();
  }

  void addBytes(int count) {
    doneBytes += count;
    lastActivity = DateTime.now();
    final now = _clock.elapsedMilliseconds;
    if (now - _markMs >= 200) {
      final instant = (doneBytes - _markBytes) * 1000 / (now - _markMs);
      speed = speed == 0 ? instant : speed * 0.6 + instant * 0.4;
      _markMs = now;
      _markBytes = doneBytes;
      notifyListeners();
    }
  }

  void touch() => notifyListeners();
}
