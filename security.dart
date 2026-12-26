import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/asymmetric/api.dart';

import 'util.dart';

String fingerprintOfDer(List<int> der) => sha256.convert(der).toString();

String fingerprintOfPem(String pem) {
  final body = const LineSplitter()
      .convert(pem)
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('---'))
      .join();
  return fingerprintOfDer(base64Decode(body));
}

/// Собственный самоподписанный TLS-сертификат устройства.
class Identity {
  Identity(this.certificatePem, this.keyPem)
      : fingerprint = fingerprintOfPem(certificatePem);

  final String certificatePem;
  final String keyPem;
  final String fingerprint;

  SecurityContext serverContext() => SecurityContext(withTrustedRoots: false)
    ..useCertificateChainBytes(utf8.encode(certificatePem))
    ..usePrivateKeyBytes(utf8.encode(keyPem));

  static Future<Identity> loadOrCreate(Directory directory) async {
    final file = File(joinPath(directory.path, 'identity.json'));
    try {
      final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final identity = Identity(json['cert'] as String, json['key'] as String);
      identity.serverContext();
      return identity;
    } catch (_) {
      // Первый запуск или повреждённый файл — создаём заново.
    }
    final pems = await Isolate.run(_generatePems);
    await writeAtomic(file, jsonEncode({'cert': pems[0], 'key': pems[1]}));
    return Identity(pems[0], pems[1]);
  }
}

List<String> _generatePems() {
  final pair = CryptoUtils.generateRSAKeyPair(keySize: 2048);
  final privateKey = pair.privateKey as RSAPrivateKey;
  final publicKey = pair.publicKey as RSAPublicKey;
  final csr =
      X509Utils.generateRsaCsrPem({'CN': 'Perekid'}, privateKey, publicKey);
  final certificate =
      X509Utils.generateSelfSignedCertificate(privateKey, csr, 3650);
  return [certificate, CryptoUtils.encodeRSAPrivateKeyToPem(privateKey)];
}
