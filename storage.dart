import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'util.dart';

/// Файл для отправки. Читается потоком, целиком в память не загружается.
abstract class SourceFile {
  String get name;
  int get size;
  Stream<List<int>> openRead();
}

class IoSourceFile implements SourceFile {
  IoSourceFile(this.path, this.name, this.size);

  static Future<IoSourceFile?> fromPath(String path) async {
    final stat = await FileStat.stat(path);
    if (stat.type != FileSystemEntityType.file) return null;
    return IoSourceFile(path, baseName(path), stat.size);
  }

  final String path;
  @override
  final String name;
  @override
  final int size;

  @override
  Stream<List<int>> openRead() => File(path).openRead();
}

/// То, что отправляем: набор файлов или текст.
class Outgoing {
  Outgoing.files(this.files) : text = null;
  Outgoing.text(String this.text) : files = const [];

  final List<SourceFile> files;
  final String? text;

  bool get isText => text != null;

  List<FileMeta> metas() => isText
      ? [FileMeta('Текст', utf8.encode(text!).length)]
      : [for (final file in files) FileMeta(file.name, file.size)];
}

class SavedFile {
  SavedFile(this.name, this.location);
  final String name;
  final String location;
}

abstract class IncomingFile {
  Future<void> write(List<int> chunk);
  Future<SavedFile> commit();
  Future<void> abort();
}

abstract class Storage {
  Future<IncomingFile> create(String name, int size);
}

/// Сохранение в обычную папку (Windows и тесты).
class IoStorage implements Storage {
  IoStorage(this.directory);
  final String Function() directory;

  @override
  Future<IncomingFile> create(String name, int size) async {
    final folder = Directory(directory());
    await folder.create(recursive: true);
    final safe = safeFileName(name);
    final dot = safe.lastIndexOf('.');
    final stem = dot > 0 ? safe.substring(0, dot) : safe;
    final ext = dot > 0 ? safe.substring(dot) : '';
    for (var i = 0;; i++) {
      final candidate = i == 0 ? safe : '$stem ($i)$ext';
      final target = File(joinPath(folder.path, candidate));
      final part = File('${target.path}.part');
      if (await target.exists() || await part.exists()) continue;
      await part.create(exclusive: true);
      final handle = await part.open(mode: FileMode.write);
      return _IoIncomingFile(candidate, target, part, handle);
    }
  }
}

class _IoIncomingFile implements IncomingFile {
  _IoIncomingFile(this.name, this.target, this.part, this.handle);
  final String name;
  final File target;
  final File part;
  final RandomAccessFile handle;
  bool _closed = false;

  @override
  Future<void> write(List<int> chunk) async {
    await handle.writeFrom(chunk);
  }

  @override
  Future<SavedFile> commit() async {
    await handle.close();
    _closed = true;
    await part.rename(target.path);
    return SavedFile(name, target.path);
  }

  @override
  Future<void> abort() async {
    try {
      if (!_closed) await handle.close();
      _closed = true;
      if (await part.exists()) await part.delete();
    } on FileSystemException {
      // Файл уже закрыт или удалён.
    }
  }
}
