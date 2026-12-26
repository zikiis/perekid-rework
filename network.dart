import 'dart:async';
import 'dart:io';

import 'models.dart';
import 'peer_client.dart';
import 'security.dart';

/// Локальные IPv4-адреса, самые вероятные для Wi-Fi — первыми.
Future<List<String>> localAddresses() async {
  final virtual = RegExp(
      r'tun|tap|ppp|vpn|veth|virtual|vmware|wsl|docker|hamachi|rmnet|clat|radmin|zerotier|tailscale');
  try {
    final interfaces = await NetworkInterface.list(
        includeLoopback: false, type: InternetAddressType.IPv4);
    final scored = <(int, String)>[];
    for (final interface in interfaces) {
      final name = interface.name.toLowerCase();
      for (final address in interface.addresses) {
        final ip = address.address;
        if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;
        final second = int.tryParse(ip.split('.')[1]) ?? 0;
        var score = ip.startsWith('192.168.')
            ? 2
            : ip.startsWith('10.')
                ? 3
                : ip.startsWith('172.') && second >= 16 && second <= 31
                    ? 4
                    : 5;
        if (virtual.hasMatch(name)) score += 10;
        if (name.contains('wlan') ||
            name.contains('wi-fi') ||
            name.contains('wifi')) {
          score -= 2;
        }
        scored.add((score, ip));
      }
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final entry in scored) entry.$2];
  } on SocketException {
    return const [];
  }
}

class Found {
  Found(this.target, this.hello);
  final PeerTarget target;
  final Map<String, dynamic> hello;
}

/// Запасной поиск: опрашивает подсеть /24, если широковещание не проходит.
Future<List<Found>> scanSubnet(
    List<String> own, int port, String ownFingerprint) async {
  final hosts = <String>{};
  for (final address in own.take(3)) {
    final prefix = address.substring(0, address.lastIndexOf('.') + 1);
    for (var i = 1; i < 255; i++) {
      final host = '$prefix$i';
      if (!own.contains(host)) hosts.add(host);
    }
  }
  final queue = hosts.toList();
  final found = <Found>[];

  Future<void> worker() async {
    while (queue.isNotEmpty) {
      final host = queue.removeLast();
      String? fingerprint;
      final client = secureClient((cert) {
        fingerprint = fingerprintOfDer(cert.der);
        return true;
      }, connectTimeout: const Duration(milliseconds: 900));
      try {
        final request = await client
            .getUrl(Uri(
                scheme: 'https', host: host, port: port, path: '/v1/hello'))
            .timeout(const Duration(seconds: 2));
        final reply = await readReply(
                await request.close().timeout(const Duration(seconds: 2)))
            .timeout(const Duration(seconds: 2));
        final print = fingerprint;
        if (reply.body['app'] == 'perekid' &&
            print != null &&
            print != ownFingerprint) {
          found.add(Found(
              PeerTarget(addresses: [host], port: port, fingerprint: print),
              reply.body));
        }
      } catch (_) {
        // По этому адресу никого нет.
      } finally {
        client.close(force: true);
      }
    }
  }

  await Future.wait(List.generate(48, (_) => worker()));
  return found;
}
