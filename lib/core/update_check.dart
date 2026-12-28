import 'dart:convert';
import 'dart:io';

/// Версия приложения. Меняйте вместе с `version:` в pubspec.yaml при каждом
/// релизе — страница GitHub Releases сравнивается именно с этой строкой.
const String appVersion = '1.2.0';

/// Репозиторий, где публикуются релизы и .apk-ассет.
const String updateRepoOwner = 'zikiis';
const String updateRepoName = 'perekid-rework';

/// Что нашлось в GitHub Releases, если есть версия новее текущей.
class UpdateInfo {
  UpdateInfo({
    required this.version,
    required this.htmlUrl,
    required this.notes,
    this.apkUrl,
  });

  /// Тег релиза без ведущей `v`, например «1.3.0».
  final String version;

  /// Страница релиза на github.com — на неё ведёт «Открыть на GitHub».
  final String htmlUrl;

  /// Прямая ссылка на приложенный .apk, если его приложили к релизу.
  final String? apkUrl;

  /// Текст описания релиза (может быть пустым).
  final String notes;
}

/// Сравнивает версии вида `1.2.3` или `v1.2.3+4`: суффикс `+build` и
/// необязательная буква `v` в начале игнорируются. >0, если [a] новее [b].
int compareVersions(String a, String b) {
  List<int> parts(String v) {
    final clean =
        v.trim().replaceFirst(RegExp('^v', caseSensitive: false), '').split('+').first;
    return [
      for (final piece in clean.split('.'))
        int.tryParse(RegExp(r'^\d+').stringMatch(piece) ?? '') ?? 0
    ];
  }

  final pa = parts(a);
  final pb = parts(b);
  for (var i = 0; i < (pa.length > pb.length ? pa.length : pb.length); i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// Спрашивает GitHub Releases API, есть ли версия новее [appVersion].
/// Никогда не бросает исключение наружу: нет сети, таймаут, GitHub недоступен
/// или ответ неожиданного вида — всё это просто null, без падения офлайн.
Future<UpdateInfo?> checkForUpdate(
    {Duration timeout = const Duration(seconds: 4)}) async {
  HttpClient? client;
  try {
    client = HttpClient()..connectionTimeout = timeout;
    final uri = Uri.https(
        'api.github.com', '/repos/$updateRepoOwner/$updateRepoName/releases/latest');
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
      ..set(HttpHeaders.userAgentHeader, 'Perekid-App');
    final response = await request.close().timeout(timeout);
    if (response.statusCode != 200) {
      await response.drain<void>();
      return null;
    }
    final body =
        await response.transform(utf8.decoder).join().timeout(timeout);
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return null;

    final tag = '${json['tag_name'] ?? ''}';
    if (tag.isEmpty || compareVersions(tag, appVersion) <= 0) return null;

    String? apkUrl;
    final assets = json['assets'];
    if (assets is List) {
      for (final asset in assets) {
        if (asset is! Map) continue;
        final name = '${asset['name'] ?? ''}';
        if (name.toLowerCase().endsWith('.apk')) {
          final url = '${asset['browser_download_url'] ?? ''}';
          if (url.isNotEmpty) apkUrl = url;
          break;
        }
      }
    }

    final htmlUrl = '${json['html_url'] ?? ''}';
    return UpdateInfo(
      version: tag,
      htmlUrl: htmlUrl.isNotEmpty
          ? htmlUrl
          : 'https://github.com/$updateRepoOwner/$updateRepoName/releases/latest',
      apkUrl: apkUrl,
      notes: '${json['body'] ?? ''}',
    );
  } catch (_) {
    // Офлайн, таймаут, 404 (релизов ещё нет) — молча считаем, что обновлений нет.
    return null;
  } finally {
    client?.close(force: true);
  }
}
