import 'dart:io';

import 'package:flutter/material.dart';

import 'app.dart';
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
                    : '${engine.addresses.join(', ')} · порт ${engine.port}'),
              )),
              card(ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: Palette.red),
                title: const Text('Очистить историю'),
                enabled: engine.history.entries.isNotEmpty,
                onTap: () => clearHistory(context, c),
              )),
              Text(
                'Pereкид 1.0.0 · передача по локальной сети с шифрованием TLS',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ],
          );
        },
      );
}
