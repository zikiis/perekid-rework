import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/util.dart';
import 'app.dart';
import 'contacts_view.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

class HistoryTile extends StatelessWidget {
  const HistoryTile(this.c, this.entry, {super.key});
  final AppController c;
  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final done = entry.status == TransferStatus.done;
    final color = done ? Palette.green : Palette.red;
    final contact = c.engine.contacts.byId(entry.peerId);
    return Panel(
      padding: const EdgeInsets.all(14),
      onTap: () => showHistoryDetails(context, c, entry),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: color.withValues(alpha: 0.15),
            child: Icon(
              entry.direction == TransferDirection.send
                  ? Icons.north_east_rounded
                  : Icons.south_west_rounded,
              color: color,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(entry.statusLine,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.muted, fontSize: 13)),
                Text(
                    '${formatDate(entry.time)} · ${formatBytes(entry.size)}',
                    style: TextStyle(color: p.muted, fontSize: 12)),
              ],
            ),
          ),
          if (contact != null)
            IconButton(
              tooltip: contact.favorite ? 'Убрать из избранного' : 'В избранное',
              icon: Icon(
                  contact.favorite
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  color: contact.favorite ? Palette.amber : null),
              onPressed: () {
                contact.favorite = !contact.favorite;
                c.engine.contacts.save();
              },
            )
          else
            const Icon(Icons.chevron_right_rounded),
        ],
      ),
    );
  }
}

Future<void> showHistoryDetails(
    BuildContext context, AppController c, HistoryEntry entry) {
  return showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(entry.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(entry.statusLine),
              const SizedBox(height: 8),
              Text('Отправитель: ${entry.sender}'),
              Text('Получатель: ${entry.receiver}'),
              Text('Дата: ${formatDate(entry.time)}'),
              Text('Размер: ${formatBytes(entry.size)}'),
              if (entry.error != null) Text('Причина: ${entry.error}'),
              if (entry.text != null) ...[
                const SizedBox(height: 12),
                SelectableText(entry.text!),
                TextButton.icon(
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Копировать текст'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: entry.text!));
                    c.toast('Текст скопирован');
                  },
                ),
              ],
              for (final file in entry.files)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(fileIcon(file.name)),
                  title: Text(file.name,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(formatBytes(file.size)),
                  trailing: file.location == null
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Открыть',
                              icon: const Icon(Icons.open_in_new_rounded),
                              onPressed: () async {
                                if (!await c.bridge.open(file.location!)) {
                                  c.toast('Файл не удалось открыть');
                                }
                              },
                            ),
                            if (Platform.isWindows)
                              IconButton(
                                tooltip: 'Показать в папке',
                                icon: const Icon(Icons.folder_open_rounded),
                                onPressed: () =>
                                    c.bridge.reveal(file.location!),
                              ),
                          ],
                        ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            c.engine.history.remove(entry);
            Navigator.of(dialog).pop();
          },
          child: const Text('Удалить запись'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    ),
  );
}

Future<void> clearHistory(BuildContext context, AppController c) async {
  if (await confirm(context, 'Очистить историю?',
      'Сами файлы на устройстве останутся.', 'Очистить')) {
    c.engine.history.clear();
  }
}

class HistoryView extends StatelessWidget {
  const HistoryView(this.c, {super.key});
  final AppController c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c.engine,
        builder: (context, _) {
          final entries = c.engine.history.entries;
          return ListView.builder(
            padding: EdgeInsets.all(c.desktop ? 28 : 16),
            itemCount: entries.isEmpty ? 2 : entries.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FavoritesSection(c),
                    const SizedBox(height: 12),
                    SectionTitle(
                      'Всего записей: ${entries.length}',
                      trailing: TextButton.icon(
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Очистить'),
                        onPressed: entries.isEmpty
                            ? null
                            : () => clearHistory(context, c),
                      ),
                    ),
                  ],
                );
              }
              if (entries.isEmpty) {
                return const EmptyState(
                  icon: Icons.history_rounded,
                  title: 'История пуста',
                  message: 'Здесь появятся отправленные и полученные файлы.',
                );
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: HistoryTile(c, entries[i - 1]),
              );
            },
          );
        },
      );
}
