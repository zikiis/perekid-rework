import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/util.dart';

class DeviceDetails {
  DeviceDetails(this.name, this.dataDirectory, this.downloads);
  final String name;
  final String dataDirectory;
  final String downloads;
}

/// Данные, с которыми приложение открыли: QR-ссылка или «Поделиться».
class LaunchData {
  LaunchData({this.link, this.text, this.files = const [], this.target});
  final String? link;
  final String? text;
  final List<SourceFile> files;

  /// Id устройства, выбранного в Direct Share.
  final String? target;
}

/// Мост к нативному коду (MainActivity.kt и perekid_native.cpp).
class NativeBridge implements Notifier {
  NativeBridge() {
    channel.setMethodCallHandler(_handle);
  }

  static const MethodChannel channel = MethodChannel('perekid/native');

  VoidCallback? onLaunchData;
  void Function(List<SourceFile> files)? onFilesDropped;
  final ValueNotifier<bool> dragging = ValueNotifier(false);

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'onLaunchData') {
      onLaunchData?.call();
    } else if (call.method == 'onDrag') {
      dragging.value = call.arguments == true;
    } else if (call.method == 'onDrop') {
      dragging.value = false;
      final paths = [for (final p in call.arguments as List) p as String];
      onFilesDropped?.call(await filesFromPaths(paths));
    }
    return null;
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    }
  }

  Future<DeviceDetails> deviceInfo() async {
    final info = await _invoke<Map<Object?, Object?>>('deviceInfo') ?? {};
    final temp = Directory.systemTemp.path;
    return DeviceDetails(
      Platform.isWindows
          ? Platform.localHostname
          : (info['name'] as String? ?? 'Телефон'),
      info['dataDir'] as String? ?? joinPath(temp, 'Perekid'),
      info['downloads'] as String? ?? temp,
    );
  }

  Future<List<SourceFile>> pickFiles() async {
    final list = await _invoke<List<Object?>>('pickFiles') ?? const [];
    if (Platform.isAndroid) {
      return [
        for (final item in list) AndroidSourceFile.fromMap(item! as Map)
      ];
    }
    return filesFromPaths([for (final path in list) path! as String]);
  }

  /// Папки разворачиваются в список файлов (не более 2000).
  Future<List<SourceFile>> filesFromPaths(List<String> paths) async {
    final result = <SourceFile>[];
    Future<void> add(String path) async {
      if (result.length >= 2000) return;
      final file = await IoSourceFile.fromPath(path);
      if (file != null) result.add(file);
    }

    for (final path in paths) {
      try {
        if (await FileSystemEntity.isDirectory(path)) {
          await for (final entry
              in Directory(path).list(recursive: true, followLinks: false)) {
            if (entry is File) await add(entry.path);
          }
        } else {
          await add(path);
        }
      } on FileSystemException {
        // Нет доступа — пропускаем.
      }
    }
    return result;
  }

  Future<String?> pickFolder() => _invoke<String>('pickFolder');

  Future<String?> scanQr() => _invoke<String>('scanQr');

  Future<LaunchData?> takeLaunchData() async {
    final map = await _invoke<Map<Object?, Object?>>('takeLaunchData');
    if (map == null) return null;
    return LaunchData(
      link: map['link'] as String?,
      text: map['text'] as String?,
      target: map['target'] as String?,
      files: [
        for (final item in (map['files'] as List?) ?? const [])
          AndroidSourceFile.fromMap(item as Map)
      ],
    );
  }

  Future<bool> open(String location) async =>
      await _invoke<bool>('open', {'location': location}) ?? false;

  Future<void> reveal(String location) =>
      _invoke<void>('reveal', {'location': location});

  Future<void> openDownloads() => _invoke<void>('openDownloads');

  /// Включает приём multicast и сообщает, активен ли VPN.
  Future<bool> prepareNetwork() async =>
      await _invoke<bool>('prepareNetwork') ?? false;

  @override
  void notify(String title, String body) {
    _invoke<void>('notify', {'title': title, 'body': body});
  }

  @override
  void progress(String text, int percent) {
    _invoke<void>('progress', {'text': text, 'percent': percent});
  }

  /// null там, где разрешение на уведомления не нужно.
  Future<bool?> notificationsEnabled() =>
      _invoke<bool>('notificationsEnabled');

  Future<void> openNotificationSettings() =>
      _invoke<void>('openNotificationSettings');

  /// Избранные устройства в меню «Поделиться».
  Future<void> setShareTargets(List<Map<String, String>> targets) =>
      _invoke<void>('setShareTargets', {'targets': targets});

  @override
  void setBusy(bool busy, String text) {
    _invoke<void>('setBusy', {'busy': busy, 'text': text});
  }
}

/// Файл Android, доступный только через content-URI.
class AndroidSourceFile implements SourceFile {
  AndroidSourceFile(this.uri, this.name, this.size);

  factory AndroidSourceFile.fromMap(Map<Object?, Object?> map) =>
      AndroidSourceFile(map['uri']! as String, map['name']! as String,
          (map['size']! as num).toInt());

  final String uri;
  @override
  final String name;
  @override
  final int size;

  @override
  Stream<List<int>> openRead() async* {
    const channel = NativeBridge.channel;
    final handle = await channel.invokeMethod<int>('openRead', {'uri': uri});
    try {
      while (true) {
        final chunk = await channel.invokeMethod<Uint8List>(
            'read', {'handle': handle, 'length': 512 * 1024});
        if (chunk == null || chunk.isEmpty) break;
        yield chunk;
      }
    } finally {
      await channel.invokeMethod<void>('closeRead', {'handle': handle});
    }
  }
}

/// Сохранение в «Загрузки/Pereкид» через MediaStore.
class AndroidStorage implements Storage {
  @override
  Future<IncomingFile> create(String name, int size) async {
    final handle = await NativeBridge.channel
        .invokeMethod<int>('createFile', {'name': safeFileName(name)});
    return _AndroidIncomingFile(handle!);
  }
}

class _AndroidIncomingFile implements IncomingFile {
  _AndroidIncomingFile(this.handle);
  final int handle;
  final BytesBuilder _buffer = BytesBuilder();

  Future<void> _flush() async {
    if (_buffer.isEmpty) return;
    await NativeBridge.channel.invokeMethod<void>(
        'writeFile', {'handle': handle, 'bytes': _buffer.takeBytes()});
  }

  @override
  Future<void> write(List<int> chunk) async {
    _buffer.add(chunk);
    if (_buffer.length >= 512 * 1024) await _flush();
  }

  @override
  Future<SavedFile> commit() async {
    await _flush();
    final map = await NativeBridge.channel
        .invokeMapMethod<String, Object?>('finishFile', {'handle': handle});
    return SavedFile(map!['name']! as String, map['uri']! as String);
  }

  @override
  Future<void> abort() =>
      NativeBridge.channel.invokeMethod<void>('abortFile', {'handle': handle});
}
