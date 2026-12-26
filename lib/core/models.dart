import 'util.dart';

enum TransferDirection { send, receive }

enum TransferStatus {
  connecting,
  waiting,
  transferring,
  done,
  rejected,
  cancelled,
  failed;

  bool get isFinished =>
      this == done || this == rejected || this == cancelled || this == failed;
}

class DeviceInfo {
  const DeviceInfo({required this.id, required this.name, required this.os});

  factory DeviceInfo.fromJson(Object? json) {
    final map = json is Map ? json : const <String, Object?>{};
    return DeviceInfo(
      id: '${map['id'] ?? ''}',
      name: cleanName('${map['name'] ?? ''}'),
      os: '${map['os'] ?? ''}',
    );
  }

  final String id;
  final String name;
  final String os;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'os': os};
}

/// Куда подключаться: адреса, порт и отпечаток TLS-сертификата.
class PeerTarget {
  PeerTarget({
    required List<String> addresses,
    required this.port,
    required this.fingerprint,
    this.device,
    this.ticket,
  }) : addresses = List.of(addresses);

  final List<String> addresses;
  final int port;
  final String fingerprint;
  DeviceInfo? device;

  /// Билет, выданный после подключения по коду или QR.
  String? ticket;
}

class FileMeta {
  FileMeta(this.name, this.size, {this.location});

  factory FileMeta.fromJson(Map<String, dynamic> json) => FileMeta(
        '${json['name']}',
        (json['size'] as num?)?.toInt() ?? 0,
        location: json['location'] as String?,
      );

  String name;
  final int size;

  /// Путь или content-URI сохранённого файла.
  String? location;

  Map<String, dynamic> toJson() => {
        'name': name,
        'size': size,
        if (location != null) 'location': location,
      };
}

/// Содержимое QR-кода: perekid://pair?...
class PairLink {
  PairLink({
    required this.addresses,
    required this.port,
    required this.fingerprint,
    required this.secret,
    required this.name,
  });

  final List<String> addresses;
  final int port;
  final String fingerprint;
  final String secret;
  final String name;

  static PairLink? parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'perekid' || uri.host != 'pair') {
      return null;
    }
    final query = uri.queryParameters;
    final port = int.tryParse(query['p'] ?? '');
    final ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
    final addresses =
        (query['a'] ?? '').split(',').where(ipv4.hasMatch).take(6).toList();
    final fingerprint = query['f'] ?? '';
    final secret = query['s'] ?? '';
    if (port == null ||
        port <= 0 ||
        port > 65535 ||
        addresses.isEmpty ||
        fingerprint.length != 64 ||
        secret.isEmpty) {
      return null;
    }
    return PairLink(
      addresses: addresses,
      port: port,
      fingerprint: fingerprint,
      secret: secret,
      name: cleanName(query['n'] ?? ''),
    );
  }

  @override
  String toString() => Uri(scheme: 'perekid', host: 'pair', queryParameters: {
        'v': '1',
        'a': addresses.join(','),
        'p': '$port',
        'f': fingerprint,
        's': secret,
        'n': name,
      }).toString();
}
