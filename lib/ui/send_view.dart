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

class SendView extends StatelessWidget {
  const SendView(this.c, {super.key});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([c.draft, c.engine]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final content = _content(context);
          final recipients = _recipients(context);
          return SingleChildScrollView(
            padding: EdgeInsets.all(c.desktop ? 28 : 16),
            child: constraints.maxWidth > 700
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: content),
                      const SizedBox(width: 16),
                      Expanded(flex: 2, child: recipients),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      content,
                      const SizedBox(height: 16),
                      recipients,
                    ],
                  ),
          );
        },
      ),
    );
  }

  Future<void> _pick() async {
    try {
      final files = await c.bridge.pickFiles();
      if (files.isNotEmpty) c.draft.addFiles(files);
    } catch (_) {
      c.toast('Не удалось открыть выбранные файлы');
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) {
      c.toast('Буфер обмена пуст');
    } else {
      c.draft.setText(c.draft.text.text + text);
    }
  }

  Widget _content(BuildContext context) {
    final draft = c.draft;
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
                value: false,
                icon: Icon(Icons.insert_drive_file_rounded),
                label: Text('Файлы')),
            ButtonSegment(
                value: true,
                icon: Icon(Icons.notes_rounded),
                label: Text('Текст')),
          ],
          selected: {draft.textMode},
          onSelectionChanged: (value) => draft.setTextMode(value.first),
        ),
        const SizedBox(height: 14),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          alignment: Alignment.topCenter,
          child: draft.textMode
              ? Column(
                  children: [
                    TextField(
                      controller: draft.text,
                      minLines: 8,
                      maxLines: 14,
                      onChanged: (_) => draft.touch(),
                      decoration: InputDecoration(
                        hintText: 'Введите или вставьте текст, ссылку…',
                        filled: true,
                        fillColor: p.surface,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.content_paste_rounded),
                          label: const Text('Вставить'),
                          onPressed: _paste,
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: draft.text.text.isEmpty
                              ? null
                              : () => draft.setText(''),
                          child: const Text('Очистить'),
                        ),
                      ],
                    ),
                  ],
                )
              : _files(context),
        ),
      ],
    );
  }

  Widget _files(BuildContext context) {
    final files = c.draft.files;
    final p = context.palette;
    final total = files.fold<int>(0, (sum, file) => sum + file.size);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: c.bridge.dragging,
          builder: (context, dragging, _) => Panel(
            onTap: _pick,
            borderColor: dragging ? Palette.blue : null,
            color: dragging ? Palette.blue.withValues(alpha: 0.14) : null,
            padding: EdgeInsets.symmetric(
                horizontal: 20, vertical: files.isEmpty ? 44 : 18),
            child: Column(
              children: [
                const Icon(Icons.cloud_upload_rounded,
                    size: 40, color: Palette.blue),
                const SizedBox(height: 10),
                Text(
                  Platform.isWindows
                      ? 'Перетащите файлы сюда или нажмите'
                      : 'Нажмите, чтобы выбрать файлы',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
                Text('Любой размер, можно несколько',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted)),
              ],
            ),
          ),
        ),
        if (files.isNotEmpty) ...[
          const SizedBox(height: 10),
          SectionTitle(
            '${filesCount(files.length)} · ${formatBytes(total)}',
            trailing: TextButton(
                onPressed: c.draft.clear, child: const Text('Убрать все')),
          ),
          for (final file in files.take(100))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                child: Row(
                  children: [
                    Icon(fileIcon(file.name), color: Palette.blue),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(file.name,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text(formatBytes(file.size),
                              style: TextStyle(color: p.muted, fontSize: 12)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Убрать',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => c.draft.removeFile(file),
                    ),
                  ],
                ),
              ),
            ),
          if (files.length > 100)
            Text('…и ещё ${files.length - 100}',
                style: TextStyle(color: p.muted)),
        ],
      ],
    );
  }

  Widget _recipients(BuildContext context) {
    final p = context.palette;
    final target = c.draft.target;
    final favorites = c.engine.contacts.favorites;
    final peers = [
      for (final peer in c.engine.peers)
        if (!favorites.any((f) => f.fingerprint == peer.target.fingerprint))
          peer
    ];
    final chosen = c.draft.contactId == null
        ? null
        : c.engine.contacts.byId(c.draft.contactId!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Кому отправить'),
        if (chosen != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: FilledButton.icon(
              icon: const Icon(Icons.send_rounded),
              label: Text('Отправить: ${chosen.name}',
                  overflow: TextOverflow.ellipsis),
              onPressed: () => c.sendToContact(chosen),
            ),
          ),
        for (final contact in favorites)
          ContactTile(c, contact, onTap: () => c.sendToContact(contact)),
        if (target != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Panel(
              borderColor: Palette.green,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.link_rounded, color: Palette.green),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(
                              'Подключено: ${target.device?.name ?? 'устройство'}')),
                      IconButton(
                        tooltip: 'Отключить',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => c.draft.setTarget(null),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    icon: const Icon(Icons.send_rounded),
                    label: const Text('Отправить'),
                    onPressed: () => c.sendDraft(target),
                  ),
                  const SizedBox(height: 8),
                  // Работает и без автопоиска: после кода, QR или IP-адреса.
                  OutlinedButton.icon(
                    icon: const Icon(Icons.star_rounded),
                    label: const Text('В избранное и привязка'),
                    onPressed: () {
                      final contact =
                          c.engine.remember(target, favorite: true);
                      if (contact == null) {
                        c.toast('Не удалось запомнить это устройство');
                      } else {
                        showContact(context, c, contact);
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        if (Platform.isIOS)
          Panel(
            child: Text(
                'На iPhone подключайтесь по QR или 6-значному коду.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted)),
          )
        else if (peers.isEmpty)
          Panel(
            child: Column(
              children: [
                const Pulse(label: 'Ищем устройства в сети…'),
                const SizedBox(height: 10),
                Text(
                    'Откройте Pereкид на другом устройстве в той же Wi-Fi сети',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted, fontSize: 13)),
              ],
            ),
          )
        else
          for (final peer in peers)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                padding: const EdgeInsets.all(14),
                onTap: () => c.sendDraft(peer.target),
                child: Row(
                  children: [
                    Icon(deviceIcon(peer.device.os), color: Palette.blue),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(peer.device.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    IconButton(
                      tooltip: 'В избранное',
                      icon: const Icon(Icons.star_border_rounded),
                      onPressed: () =>
                          c.engine.remember(peer.target, favorite: true),
                    ),
                    const Icon(Icons.send_rounded, size: 20),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 10),
        if (Platform.isAndroid || Platform.isIOS) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: const Text('Сканировать QR'),
            onPressed: () => c.scanQr(send: true),
          ),
          const SizedBox(height: 8),
        ],
        OutlinedButton.icon(
          icon: const Icon(Icons.lan_rounded),
          label: const Text('По IP-адресу'),
          onPressed: c.connectByAddress,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.dialpad_rounded),
          label: const Text('Ввести код получателя'),
          onPressed: () async {
            final code = await askForCode(context);
            if (code != null) await c.connect(code: code, send: true);
          },
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.qr_code_rounded),
          label: const Text('Создать QR и 6-значный код'),
          onPressed: () {
            final content = c.draft.toOutgoing();
            if (content == null) {
              c.toast('Сначала выберите файлы или введите текст');
            } else {
              showShareCode(context, c, content);
            }
          },
        ),
        const SizedBox(height: 8),
        OutboxList(c),
      ],
    );
  }
}
