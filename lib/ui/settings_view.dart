import 'dart:io';

import 'package:flutter/material.dart';

import '../core/engine.dart';
import '../core/update_check.dart';
import 'app.dart';
import 'background.dart';
import 'contacts_view.dart';
import 'dialogs.dart';
import 'history_view.dart';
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
          final p = context.palette;
          Widget card(Widget child) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child:
                    Panel(padding: const EdgeInsets.all(8), child: child),
              );
          return ListView(
            padding: EdgeInsets.all(c.desktop ? 28 : 16),
            children: [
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
              card(Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Тема'),
                    const SizedBox(height: 10),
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
                  ],
                ),
              )),
              LinkedSection(c),
              const SizedBox(height: 12),
              if (engine.contacts.all.any((d) => !d.linked)) ...[
                const SectionTitle('Другие устройства'),
                for (final contact in engine.contacts.all)
                  if (!contact.linked) ContactTile(c, contact),
              ],
              card(Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                ),
              )),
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
              card(ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: Palette.red),
                title: const Text('Очистить историю'),
                enabled: engine.history.entries.isNotEmpty,
                onTap: () => clearHistory(context, c),
              )),
              Text(
                'Pereкид $appVersion · передача по локальной сети с шифрованием TLS',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ],
          );
        },
      );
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
