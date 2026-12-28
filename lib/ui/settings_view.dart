import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/engine.dart';
import '../core/update_check.dart';
import 'app.dart';
import 'background.dart';
import 'contacts_view.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsView extends StatelessWidget {
  const SettingsView(this.c, {super.key});
  final AppController c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c.engine,
        builder: (context, _) {
          final engine = c.engine;
          final settings = engine.settings;
          Widget card(Widget child) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child:
                    Panel(padding: const EdgeInsets.all(8), child: child),
              );
          return ListView(
            padding: EdgeInsets.all(c.desktop ? 28 : 16),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _SquareTile(
                              icon: Icons.language_rounded,
                              label: 'Язык',
                              onTap: () => _showLanguage(context)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _SquareTile(
                              icon: Icons.palette_rounded,
                              label: 'Темы',
                              onTap: () => _showThemes(context, c)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _SquareTile(
                              icon: Icons.help_outline_rounded,
                              label: 'О Перекиде',
                              onTap: () => _showAbout(context)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              card(ListTile(
                leading: const Icon(Icons.badge_rounded),
                title: const Text('Название устройства'),
                subtitle: Text(settings.deviceName),
                trailing: const Icon(Icons.edit_rounded),
                onTap: () => renameDevice(context, c),
              )),
              if (!Platform.isIOS) card(SwitchListTile(
                secondary: const Icon(Icons.visibility_rounded),
                title: const Text('Видно в сети'),
                subtitle: const Text(
                    'Другие устройства находят это без кода'),
                value: settings.visible,
                onChanged: (value) =>
                    engine.updateSettings((s) => s.visible = value),
              )),
              LinkedSection(c),
              const SizedBox(height: 12),
              if (engine.contacts.all.any((d) => !d.linked)) ...[
                const SectionTitle('Другие устройства'),
                for (final contact in engine.contacts.all)
                  if (!contact.linked) ContactTile(c, contact),
              ],
              if (Platform.isAndroid) card(_NotificationsTile(c)),
              card(Platform.isWindows
                  ? ListTile(
                      leading: const Icon(Icons.folder_rounded),
                      title: const Text('Папка для полученных файлов'),
                      subtitle: Text(engine.downloadDirectory),
                      trailing: const Text('Изменить'),
                      onTap: () async {
                        final folder = await c.bridge.pickFolder();
                        if (folder != null) {
                          await engine.updateSettings(
                              (s) => s.downloadDirectory = folder);
                        }
                      },
                    )
                  : ListTile(
                      leading: const Icon(Icons.folder_rounded),
                      title: const Text('Полученные файлы'),
                      subtitle: Text(Platform.isIOS
                          ? 'Файлы → На iPhone → Pereкид'
                          : 'Загрузки/Pereкид'),
                      trailing: const Icon(Icons.open_in_new_rounded),
                      onTap: c.bridge.openDownloads,
                    )),
              card(ListTile(
                leading: const Icon(Icons.lan_rounded),
                title: const Text('Сеть'),
                subtitle: Text(engine.addresses.isEmpty
                    ? 'Нет подключения'
                    : '${engine.addresses.map((a) => '$a:${engine.port}').join(', ')}\n'
                        'Отпечаток ${shortFingerprint(engine.identity?.fingerprint ?? '')}'),
              )),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 128,
                  child: _SquareTile(
                    icon: Icons.delete_forever_rounded,
                    label: 'Удалить данные',
                    color: Palette.red,
                    onTap: () => _deleteData(context, c),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _Footer(c),
            ],
          );
        },
      );
}

class _SquareTile extends StatelessWidget {
  const _SquareTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
        borderColor: color,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, size: 36, color: color),
            const SizedBox(height: 10),
            Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w700, color: color)),
          ],
        ),
      );
}

/// Заполняется только при сборке с --dart-define=BUILD_SHA=...
const String _buildSha = String.fromEnvironment('BUILD_SHA');

class _Footer extends StatelessWidget {
  const _Footer(this.c);
  final AppController c;

  static const _owner = 'https://github.com/$updateRepoOwner';
  static const _repo = '$_owner/$updateRepoName';

  Future<void> _open(String url) async {
    if (!await c.bridge.open(url)) c.toast('Не удалось открыть: $url');
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: context.palette.muted, fontSize: 12);
    return Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Text('версия: $appVersion', style: muted),
          if (_buildSha.isNotEmpty) Text('сборка: $_buildSha', style: muted),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 16,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.code_rounded),
                label: const Text('Наш GitHub'),
                onPressed: () => _open(_owner),
              ),
              TextButton(
                onPressed: () => _open(_repo),
                child: const Text('PEREKID'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

void _showLanguage(BuildContext context) => unawaited(showDialog<void>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Язык'),
        children: [
          ListTile(
            title: const Text('Русский'),
            subtitle: const Text('Другие языки пока не добавлены'),
            trailing: const Icon(Icons.check_rounded),
            onTap: () => Navigator.of(dialog).pop(),
          ),
        ],
      ),
    ));

void _showThemes(BuildContext context, AppController c) =>
    unawaited(showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Темы'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c.engine,
              builder: (context, _) {
                final settings = c.engine.settings;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'dark', label: Text('Тёмная')),
                        ButtonSegment(value: 'light', label: Text('Светлая')),
                        ButtonSegment(value: 'system', label: Text('Авто')),
                      ],
                      selected: {settings.theme},
                      onSelectionChanged: (v) => c.setTheme(v.first),
                    ),
                    const SizedBox(height: 16),
                    const Text('Фон'),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in backgrounds.entries)
                          ChoiceChip(
                            label: Text(entry.value.$1),
                            selected: settings.background == entry.key,
                            onSelected: (_) => c.setBackground(entry.key),
                          ),
                        ChoiceChip(
                          label: const Text('Своё фото…'),
                          selected: settings.background.startsWith('photo:'),
                          onSelected: (_) => c.pickBackground(),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: const Text('Готово')),
        ],
      ),
    ));

void _showAbout(BuildContext context) => unawaited(showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('О Перекиде'),
        content: Text(
            'Передача файлов и текста по локальной сети с шифрованием TLS. '
            'Получатель подтверждает приём, кроме привязанных устройств с автоприёмом.\n\n'
            'Версия $appVersion.'),
        actions: [
          FilledButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: const Text('Закрыть')),
        ],
      ),
    ));

/// Удаляет только отмеченное и только после явного нажатия красной кнопки.
Future<void> _deleteData(BuildContext context, AppController c) async {
  var history = true;
  var queue = false;
  var devices = false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Удалить данные?'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('История перекидов'),
                  value: history,
                  onChanged: (v) => setState(() => history = v ?? false),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Очередь отправки'),
                  value: queue || devices,
                  onChanged: devices
                      ? null
                      : (v) => setState(() => queue = v ?? false),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Устройства, избранное и привязки'),
                  value: devices,
                  onChanged: (v) => setState(() => devices = v ?? false),
                ),
                const Text(
                    'Отменить удаление нельзя. Полученные файлы и настройки останутся.'),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('Отмена')),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: Palette.red, foregroundColor: Colors.white),
              onPressed: history || queue || devices
                  ? () => Navigator.of(dialog).pop(true)
                  : null,
              child: const Text('Удалить')),
        ],
      ),
    ),
  );
  if (confirmed != true) return;
  final engine = c.engine;
  var busy = false;
  if (queue || devices) {
    for (final item in List.of(engine.outbox.items)) {
      // То, что отправляется прямо сейчас, не трогаем.
      if (item.sending) {
        busy = true;
      } else {
        await engine.outbox.remove(item);
      }
    }
  }
  if (history) engine.history.clear();
  if (devices) {
    for (final contact in List.of(engine.contacts.all)) {
      // Ключ стирается сразу, уведомление другому устройству идёт в фоне.
      unawaited(engine.revoke(contact));
      engine.contacts.remove(contact);
    }
    c.draft.setContact(null);
    c.draft.setTarget(null);
  }
  c.toast(busy
      ? 'Удалено. Текущая отправка осталась в очереди'
      : 'Данные удалены');
}

class _NotificationsTile extends StatefulWidget {
  const _NotificationsTile(this.c);
  final AppController c;

  @override
  State<_NotificationsTile> createState() => _NotificationsTileState();
}

class _NotificationsTileState extends State<_NotificationsTile>
    with WidgetsBindingObserver {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final value = await widget.c.bridge.notificationsEnabled();
    if (mounted) setState(() => _enabled = value);
  }

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(Icons.notifications_rounded),
        title: const Text('Уведомления'),
        subtitle: Text(_enabled == false ? 'Выключены' : 'Включены'),
        trailing: const Icon(Icons.open_in_new_rounded),
        onTap: widget.c.bridge.openNotificationSettings,
      );
}
