import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'storage.dart';
import 'util.dart';

/// Отправка, которая ждёт появления получателя в сети.
class QueuedSend {
  QueuedSend({
    required this.id,
    required this.contactId,
    required this.created,
    this.text,
    this.files = const [],
  });

  factory QueuedSend.fromJson(Map<String, dynamic> json) => QueuedSend(
        id: '${json['id']}',
        contactId: '${json['contact']}',
        created: DateTime.fromMillisecondsSinceEpoch(json['created'] as int),
        text: json['text'] as String?,
        files: [
          for (final f in json['files'] as List)
            IoSourceFile((f as Map)['path'] as String, f['name'] as String,
                (f['size'] as num).toInt())
        ],
      );

  final String id;
  final String contactId;
  final DateTime created;
  final String? text;
  final List<IoSourceFile> files;

  // Состояние попыток живёт только до перезапуска.
  int failures = 0;
  DateTime nextTry = DateTime.fromMillisecondsSinceEpoch(0);
  String? note;
  bool sending = false;

  String get title {
    if (text != null) return 'Текст';
    if (files.length == 1) return files.first.name;
    return '${files.first.name} и ещё ${files.length - 1}';
  }

  Outgoing get content =>
      text != null ? Outgoing.text(text!) : Outgoing.files(files);

  Map<String, dynamic> toJson() => {
        'id': id,
        'contact': contactId,
        'created': created.millisecondsSinceEpoch,
        if (text != null) 'text': text,
        'files': [
          for (final f in files)
            {'path': f.path, 'name': f.name, 'size': f.size}
        ],
      };
}

class Outbox extends ChangeNotifier {
  Outbox(this.directory);

  final String directory;
  final List<QueuedSend> items = [];
  Future<void> _queue = Future<void>.value();

  File get _file => File(joinPath(directory, 'outbox.json'));
  String _folder(String id) => joinPath(joinPath(directory, 'outbox'), id);

  Future<void> load() async {
    try {
      final list = jsonDecode(await _file.readAsString()) as List;
      items
        ..clear()
        ..addAll(
            list.map((e) => QueuedSend.fromJson(e as Map<String, dynamic>)));
    } on PathNotFoundException {
      // Очередь пуста.
    } catch (error) {
      debugPrint('Очередь повреждена: $error');
    }
  }

  /// Файлы копируются внутрь приложения: доступ к оригиналу (особенно из
  /// «Поделиться» на Android) может пропасть до появления получателя.
  Future<QueuedSend> add(String contactId, Outgoing content) async {
    final id = randomHex(8);
    final copies = <IoSourceFile>[];
    try {
      for (var i = 0; i < content.files.length; i++) {
        final source = content.files[i];
        final folder = Directory(joinPath(_folder(id), '$i'));
        await folder.create(recursive: true);
        final path = joinPath(folder.path, safeFileName(source.name));
        final sink = File(path).openWrite();
        try {
          await sink.addStream(source.openRead());
        } finally {
          await sink.close();
        }
        copies.add(IoSourceFile(path, source.name, await File(path).length()));
      }
    } catch (_) {
      await _delete(id);
      rethrow;
    }
    final item = QueuedSend(
        id: id,
        contactId: contactId,
        created: DateTime.now(),
        text: content.text,
        files: copies);
    items.add(item);
    save();
    return item;
  }

  Future<void> remove(QueuedSend item) async {
    if (!items.remove(item)) return;
    save();
    await _delete(item.id);
  }

  Future<void> _delete(String id) async {
    try {
      await Directory(_folder(id)).delete(recursive: true);
    } on FileSystemException {
      // Копий не было.
    }
  }

  void save() {
    final data = jsonEncode([for (final i in items) i.toJson()]);
    _queue = _queue
        .then((_) => writeAtomic(_file, data))
        .catchError((Object error) => debugPrint('Очередь: $error'));
    notifyListeners();
  }

  Future<void> flush() => _queue;
}
