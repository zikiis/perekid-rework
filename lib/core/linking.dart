import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Криптография «привязки»: общий ключ двух устройств и подписи запросов.
/// Отправитель всегда только сам это устройство: подписывается собственный id.

String sha256Hex(String value) => sha256.convert(utf8.encode(value)).toString();

String _mac(String key, List<Object?> parts) => Hmac(sha256, utf8.encode(key))
    .convert(utf8.encode(jsonEncode(parts)))
    .toString();

/// Подпись запроса на передачу. Привязана к обоим устройствам и списку файлов.
String offerProof(
  String key, {
  required String senderId,
  required String receiverId,
  required String transferId,
  required String token,
  required bool isText,
  required List<Object?> files,
}) =>
    _mac(key, [
      'offer',
      senderId,
      receiverId,
      transferId,
      token,
      isText,
      [
        for (final file in files) [(file as Map)['name'], file['size']]
      ],
    ]);

String revokeProof(String key, String senderId, String receiverId) =>
    _mac(key, ['revoke', senderId, receiverId]);

/// Код сверки: одинаков на обоих экранах, только если между ними никого нет.
String checkCode(String senderNonce, String receiverNonce,
    String senderFingerprint, String receiverFingerprint, String key) {
  final hex = sha256Hex(jsonEncode([
    senderNonce,
    receiverNonce,
    senderFingerprint,
    receiverFingerprint,
    key,
  ]));
  final number = int.parse(hex.substring(0, 12), radix: 16) % 1000000;
  return number.toString().padLeft(6, '0');
}

/// Начало отпечатка для сверки глазами: A1B2 C3D4 E5F6 0718.
String shortFingerprint(String fingerprint) {
  if (fingerprint.length < 16) return fingerprint;
  final value = fingerprint.substring(0, 16).toUpperCase();
  return [for (var i = 0; i < 16; i += 4) value.substring(i, i + 4)].join(' ');
}
