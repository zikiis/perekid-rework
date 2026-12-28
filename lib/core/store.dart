import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'transfer.dart';
import 'util.dart';

class HistoryEntry {
  HistoryEntry({
    required this.id,
    required this.time,
    required this.direction,
    required this.title,
    required this.files,
    required this.size,
    required this.sender,
    required this.receiver,
    required this.status,
    required this.isText,
    this.text,
    this.error,
    this.peerId = '',
  });

  factory HistoryEntry.of(Transfer transfer, String selfName) {
    final sending = transfer.direction == TransferDirection.send;
    return HistoryEntry(
      id: transfer.id,
      time: DateTime.now(),
      direction: transfer.direction,
      title: transfer.title,
      files: transfer.isText ? <FileMeta>[] : List.of(transfer.items),
      size: transfer.totalBytes,
      sender: sending ? selfName : transfer.peer.name,
      receiver: sending ? transfer.peer.name : selfName,
      status: transfer.status,
      isText: transfer.isText,
      text: transfer.text,
      error: transfer.error,
      peerId: transfer.peer.id,
    );
  }

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
        id: '${json['id']}',
        time: DateTime.fromMillisecondsSinceEpoch(json['time'] as int),
        direction: TransferDirection.values.byName(json['direction'] as String),
        title: '${json['title']}',
        files: [
          for (final file in json['files'] as List)
            FileMeta.fromJson(file as Map<String, dynamic>)
        ],
        size: (json['size'] as num).toInt(),
        sender: '${json['sender']}',
        receiver: '${json['receiver']}',
        status: TransferStatus.values.byName(json['status'] as String),
        isText: json['isText'] == true,
        text: json['text'] as String?,
        error: json['error'] as String?,
        peerId: (json['peer'] as String?) ?? '',
      );

  final String id;
  final DateTime time;
  final TransferDirection direction;
  final String title;
  final List<FileMeta> files;
  final int size;
  final String sender;
  final String receiver;
  final TransferStatus status;
  final bool isText;
  final String? text;
  final String? error;

  /// Id другого устройства.
  final String peerId;

  /// «Доставлено с Galaxy S26 Ultra на Windows PC»
  String get statusLine {
    final route = 'с $sender на $receiver';
    return switch (status) {
      TransferStatus.done => 'Доставлено $route',
      TransferStatus.rejected => 'Отклонено: $route',
      TransferStatus.cancelled => 'Отменено: $route',
      _ => 'Не доставлено $route',
    };
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'time': time.millisecondsSinceEpoch,
        'direction': direction.name,
        'title': title,
        'files': [for (final file in files) file.toJson()],
        'size': size,
        'sender': sender,
        'receiver': receiver,
        'status': status.name,
        'isText': isText,
        if (text != null) 'text': text,
        if (error != null) 'error': error,
        'peer': peerId,
      };
}

class History extends ChangeNotifier {
  History(this.directory);

  final String directory;
  final List<HistoryEntry> entries = [];
  Future<void> _queue = Future<void>.value();

  File get _file => File(joinPath(directory, 'history.json'));

  Future<void> load() async {
    try {
      final list = jsonDecode(await _file.readAsString()) as List;
      entries
        ..clear()
        ..addAll(list
            .map((e) => HistoryEntry.fromJson(e as Map<String, dynamic>)));
    } on PathNotFoundException {
      // Истории ещё нет.
    } catch (error) {
      debugPrint('История повреждена: $error');
    }
  }

  void add(HistoryEntry entry) {
    entries.insert(0, entry);
    if (entries.length > 500) entries.removeLast();
    _changed();
  }

  void remove(HistoryEntry entry) {
    entries.remove(entry);
    _changed();
  }

  void clear() {
    entries.clear();
    _changed();
  }

  void _changed() {
    final data = jsonEncode([for (final e in entries) e.toJson()]);
    _queue = _queue
        .then((_) => writeAtomic(_file, data))
        .catchError((Object error) => debugPrint('История: $error'));
    notifyListeners();
  }

  Future<void> flush() => _queue;
}

class Settings {
  Settings._(this._file, this.deviceId, this.deviceName);

  final File _file;
  final String deviceId;
  String deviceName;
  String downloadDirectory = '';
  bool visible = true;

  /// dark, light или system.
  String theme = 'dark';

  /// aurora, ocean, sunset, graphite или photo:путь.
  String background = 'aurora';

  /// Версию, которую пользователь пропустил в диалоге обновления, больше не
  /// предлагаем, пока не выйдет ещё более новая.
  String skippedVersion = '';

  static Future<Settings> load(String directory, String defaultName) async {
    final file = File(joinPath(directory, 'settings.json'));
    Map<String, dynamic> json = {};
    try {
      json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      // Первый запуск.
    }
    final settings = Settings._(
      file,
      (json['id'] as String?) ?? randomHex(16),
      cleanName((json['name'] as String?) ?? defaultName),
    )
      ..downloadDirectory = (json['downloads'] as String?) ?? ''
      ..visible = json['visible'] != false
      ..theme = (json['theme'] as String?) ?? 'dark'
      ..background = (json['background'] as String?) ?? 'aurora'
      ..skippedVersion = (json['skippedVersion'] as String?) ?? '';
    await settings.save();
    return settings;
  }

  Future<void> save() => writeAtomic(
      _file,
      jsonEncode({
        'id': deviceId,
        'name': deviceName,
        'downloads': downloadDirectory,
        'visible': visible,
        'theme': theme,
        'background': background,
        'skippedVersion': skippedVersion,
      }));
}
