import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/util.dart';
import 'app.dart';
import 'theme.dart';
import 'widgets.dart';

/// Прогресс и итог одной передачи.
class TransferView extends StatelessWidget {
  const TransferView(
      {super.key, required this.controller, required this.transfer});
  final AppController controller;
  final Transfer transfer;

  String _statusText(Transfer t) {
    final sending = t.direction == TransferDirection.send;
    return switch (t.status) {
      TransferStatus.connecting => 'Подключаемся…',
      TransferStatus.waiting => 'Ждём подтверждения получателя…',
      TransferStatus.transferring => t.isText
          ? 'Передаём текст…'
          : 'Файл ${t.currentIndex + 1} из ${t.items.length}',
      TransferStatus.done => sending ? 'Доставлено' : 'Получено',
      TransferStatus.rejected =>
        sending ? 'Получатель отклонил передачу' : 'Вы отклонили передачу',
      TransferStatus.cancelled => t.error ?? 'Передача отменена',
      TransferStatus.failed => t.error ?? 'Ошибка передачи',
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: transfer,
      builder: (context, _) {
        final t = transfer;
        final p = context.palette;
        final sending = t.direction == TransferDirection.send;
        final done = t.status == TransferStatus.done;
        final bad = t.status.isFinished && !done;
        final color = done
            ? Palette.green
            : bad
                ? Palette.red
                : Palette.blue;
        final eta = t.eta;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${sending ? 'Отправка на' : 'Получение от'} ${t.peer.name}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 19, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 22),
              Center(
                child: SizedBox(
                  width: 156,
                  height: 156,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: t.status == TransferStatus.waiting ||
                                t.status == TransferStatus.connecting
                            ? null
                            : bad
                                ? 1
                                : t.progress,
                        strokeWidth: 10,
                        strokeCap: StrokeCap.round,
                        color: color,
                        backgroundColor: p.surfaceHigh,
                      ),
                      Center(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          child: t.status.isFinished
                              ? Icon(
                                  done
                                      ? Icons.check_rounded
                                      : Icons.close_rounded,
                                  key: ValueKey(t.status),
                                  size: 70,
                                  color: color,
                                )
                              : Text(
                                  '${(t.progress * 100).floor()}%',
                                  style: const TextStyle(
                                      fontSize: 32,
                                      fontWeight: FontWeight.w800),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(_statusText(t),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 4),
              Text(
                t.status == TransferStatus.transferring
                    ? '${formatBytes(t.doneBytes)} из ${formatBytes(t.totalBytes)}'
                        ' · ${formatBytes(t.speed.round())}/с'
                        '${eta == null ? '' : ' · осталось ${eta.inMinutes > 0 ? '${eta.inMinutes} мин' : '${eta.inSeconds} с'}'}'
                    : t.summary,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted),
              ),
              const SizedBox(height: 18),
              if (t.isText && done && t.text != null)
                Panel(
                  color: p.surfaceHigh,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: SingleChildScrollView(
                        child: SelectableText(t.text!)),
                  ),
                ),
              if (!t.isText)
                for (var i = 0; i < t.items.length && i < 50; i++)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(fileIcon(t.items[i].name)),
                    title: Text(t.items[i].name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(formatBytes(t.items[i].size)),
                    trailing: t.received.contains(i) || done
                        ? const Icon(Icons.check_circle_rounded,
                            color: Palette.green)
                        : null,
                  ),
              const SizedBox(height: 14),
              ..._actions(context, t),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _actions(BuildContext context, Transfer t) {
    final c = controller;
    if (!t.status.isFinished) {
      return [
        OutlinedButton.icon(
          icon: const Icon(Icons.close_rounded),
          label: const Text('Отменить передачу'),
          onPressed: () => c.engine.cancel(t),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Свернуть'),
        ),
      ];
    }
    final received = t.status == TransferStatus.done &&
        t.direction == TransferDirection.receive;
    final location = received && !t.isText ? t.items.first.location : null;
    final content = c.engine.failedContent(t);
    final target = c.engine.failedTarget(t);
    return [
      if (c.engine.canRetry(t) && content != null && target != null) ...[
        FilledButton.icon(
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Повторить'),
          onPressed: () {
            Navigator.of(context).pop();
            c.showTransfer(c.engine.retry(t));
          },
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.schedule_send_rounded),
          label: const Text('Отправить, когда появится в сети'),
          onPressed: () async {
            final contact = c.engine.remember(target);
            if (contact == null) {
              c.toast('Это устройство нельзя добавить в очередь');
              return;
            }
            Navigator.of(context).pop();
            try {
              await c.engine.enqueue(contact, content);
              c.toast('Добавлено в очередь');
            } catch (_) {
              c.toast('Не удалось сохранить файлы для отправки');
            }
          },
        ),
        const SizedBox(height: 8),
      ],
      if (received && t.isText && t.text != null) ...[
        FilledButton.icon(
          icon: const Icon(Icons.copy_rounded),
          label: const Text('Копировать текст'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: t.text!));
            c.toast('Текст скопирован');
          },
        ),
        const SizedBox(height: 8),
      ],
      if (location != null) ...[
        FilledButton.icon(
          icon: const Icon(Icons.open_in_new_rounded),
          label: const Text('Открыть'),
          onPressed: () async {
            if (!await c.bridge.open(location)) {
              c.toast('Нет приложения для открытия этого файла');
            }
          },
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.folder_open_rounded),
          label: Text(Platform.isWindows
              ? 'Показать в папке'
              : Platform.isIOS
                  ? 'Открыть «Файлы»'
                  : 'Загрузки'),
          onPressed: () => Platform.isWindows
              ? c.bridge.reveal(location)
              : c.bridge.openDownloads(),
        ),
        const SizedBox(height: 8),
      ],
      OutlinedButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Готово'),
      ),
    ];
  }
}
