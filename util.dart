import 'dart:io';
import 'dart:math';

final Random _random = Random.secure();

String randomHex([int bytes = 16]) => List.generate(
    bytes, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

String randomCode() => _random.nextInt(1000000).toString().padLeft(6, '0');

/// Сравнение секретов без утечки по времени.
bool sameSecret(String a, String b) {
  if (a.length != b.length || a.isEmpty) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

String cleanName(String value) {
  final name = value.replaceAll(RegExp(r'[\x00-\x1F]'), '').trim();
  if (name.isEmpty) return 'Устройство';
  return String.fromCharCodes(name.runes.take(40));
}

/// Имя файла, безопасное для Windows и Android: без путей и запрещённых знаков.
String safeFileName(String name) {
  var result = name.split(RegExp(r'[/\\]')).last;
  result = result.replaceAll(RegExp(r'[<>:"|?*\x00-\x1F]'), '_');
  result = result.replaceAll(RegExp(r'[. ]+$'), '').trim();
  if (result.isEmpty) result = 'file';
  if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$', caseSensitive: false)
      .hasMatch(result)) {
    result = '_$result';
  }
  if (result.length > 150) {
    final dot = result.lastIndexOf('.');
    final ext = dot > 0 && result.length - dot <= 16 ? result.substring(dot) : '';
    result = result.substring(0, 150 - ext.length) + ext;
  }
  return result;
}

String baseName(String path) => path.split(RegExp(r'[/\\]')).last;

String joinPath(String directory, String name) =>
    '$directory${Platform.pathSeparator}$name';

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes Б';
  const units = ['КБ', 'МБ', 'ГБ', 'ТБ'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1).replaceAll('.0', '').replaceAll('.', ',');
  return '$text ${units[unit]}';
}

String formatDate(DateTime date) {
  const months = [
    'янв', 'фев', 'мар', 'апр', 'мая', 'июн', //
    'июл', 'авг', 'сен', 'окт', 'ноя', 'дек'
  ];
  String two(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(date.year, date.month, date.day);
  final time = '${two(date.hour)}:${two(date.minute)}';
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Сегодня, $time';
  if (diff == 1) return 'Вчера, $time';
  final year = date.year == now.year ? '' : ' ${date.year}';
  return '${date.day} ${months[date.month - 1]}$year, $time';
}

String plural(int n, String one, String few, String many) {
  final m10 = n % 10;
  final m100 = n % 100;
  if (m10 == 1 && m100 != 11) return one;
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return few;
  return many;
}

String filesCount(int n) => '$n ${plural(n, 'файл', 'файла', 'файлов')}';

/// Запись через временный файл, чтобы не повредить данные при сбое.
Future<void> writeAtomic(File file, String data) async {
  final temp = File('${file.path}.tmp');
  await temp.writeAsString(data, flush: true);
  await temp.rename(file.path);
}
