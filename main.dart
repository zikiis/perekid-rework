import 'dart:io';

import 'package:flutter/material.dart';

import 'core/engine.dart';
import 'platform/bridge.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bridge = NativeBridge();
  final info = await bridge.deviceInfo();
  final engine = Engine(
    dataDirectory: info.dataDirectory,
    os: Platform.operatingSystem,
    // iOS без особого разрешения Apple не даёт искать устройства рассылкой.
    discoveryEnabled: !Platform.isIOS,
    defaultName: info.name,
    defaultDownloads: info.downloads,
    notifier: bridge,
  );
  engine.storage = Platform.isAndroid
      ? AndroidStorage()
      : IoStorage(() => engine.downloadDirectory);
  await engine.load();
  final controller = AppController(engine, bridge);
  runApp(PerekidApp(controller: controller));
  await controller.start();
}
