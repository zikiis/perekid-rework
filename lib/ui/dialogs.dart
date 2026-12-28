import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/engine.dart';
import '../core/update_check.dart';
import '../core/util.dart';
import 'app.dart';
import 'theme.dart';
import 'widgets.dart';

class BusyDialog extends StatelessWidget {
  const BusyDialog(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 18),
              Text(message),
            ],
          ),
        ),
      );
}

/// Запрос на приём: кто, что и какого размера.
Future<bool?> showIncomingDialog(BuildContext context, Transfer transfer) =>
    showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => IncomingDialog(transfer),
    );

class IncomingDialog extends StatefulWidget {
  const IncomingDialog(this.transfer, {super.key});
  final Transfer transfer;

  @override
  State<IncomingDialog> createState() => _IncomingDialogState();
}

class _IncomingDialogState extends State<IncomingDialog> {
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.transfer.addListener(_watch);
    WidgetsBinding.instance.addPostFrameCallback((_) => _watch());
  }

  @override
  void dispose() {
    widget.transfer.removeListener(_watch);
    super.dispose();
  }

  /// Отправитель отменил или время вышло — окно закрывается само.
  void _watch() {
    if (_closed || !mounted || !widget.transfer.status.isFinished) return;
    _closed = true;
    final route = ModalRoute.of(context);
    if (route != null) Navigator.of(context).removeRoute(route);
  }

  void _answer(bool accept) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(accept);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.transfer;
    final p = context.palette;
    return PopScope(
      canPop: false,
      child: Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 600),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 30,
                  backgroundColor: Palette.blue.withValues(alpha: 0.18),
                  child: Icon(deviceIcon(t.peer.os),
                      color: Palette.blue, size: 30),
                ),
                const SizedBox(height: 14),
                Text(t.peer.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 21, fontWeight: FontWeight.w800)),
                Text(
                    t.isText
                        ? 'хочет отправить вам текст'
                        : 'хочет отправить вам файлы',
                    style: TextStyle(color: p.muted)),
                const SizedBox(height: 10),
                if (t.verified)
                  const Text('✓ Привязанное устройство',
                      style: TextStyle(color: Palette.green)),
                if (t.warning != null)
                  Text(t.warning!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Palette.amber)),
                Text('Тип: ${t.isText ? 'текст' : 'файлы'} · ${t.summary}',
                    textAlign: TextAlign.center),
                const SizedBox(height: 12),
                if (!t.isText)
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: t.items.length,
                      itemBuilder: (context, i) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(fileIcon(t.items[i].name)),
                        title: Text(t.items[i].name,
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(formatBytes(t.items[i].size)),
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _answer(false),
                        child: const Text('Отклонить'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => _answer(true),
                        child: const Text('Принять'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<String?> askForCode(BuildContext context) => showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Введите код'),
        content: SizedBox(
          width: 340,
          child: CodeField(
            hint: '6 цифр',
            autofocus: true,
            onSubmit: (code) => Navigator.of(context).pop(code),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Отмена')),
        ],
      ),
    );

Future<bool> confirm(
    BuildContext context, String title, String message, String action) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Отмена')),
        FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action)),
      ],
    ),
  );
  return result ?? false;
}

/// Что выбрал пользователь в диалоге обновления. null — просто закрыл.
enum UpdateAction { openGithub, downloadApk, skip }

/// «Обнаружено новое обновление»: версия, заметки релиза и три действия.
Future<UpdateAction?> showUpdateDialog(BuildContext context, UpdateInfo info) =>
    showDialog<UpdateAction>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Доступна версия ${info.version}'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('У вас установлена $appVersion.'),
                if (info.notes.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    info.notes.trim(),
                    maxLines: 8,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.palette.muted, fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(UpdateAction.skip),
            child: const Text('Пропустить версию'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(dialog).pop(UpdateAction.openGithub),
            child: const Text('Открыть на GitHub'),
          ),
          if (info.apkUrl != null)
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialog).pop(UpdateAction.downloadApk),
              child: const Text('Скачать APK'),
            ),
        ],
      ),
    );

class RenameDialog extends StatefulWidget {
  const RenameDialog(this.initial, {super.key});
  final String initial;

  @override
  State<RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<RenameDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop(_text.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Название устройства'),
        content: TextField(
          controller: _text,
          autofocus: true,
          maxLength: 40,
          onSubmitted: (_) => _save(),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Отмена')),
          FilledButton(onPressed: _save, child: const Text('Сохранить')),
        ],
      );
}

Future<void> renameDevice(BuildContext context, AppController c) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => RenameDialog(c.engine.settings.deviceName),
  );
  if (name != null && name.trim().isNotEmpty) {
    await c.engine.updateSettings((s) => s.deviceName = cleanName(name));
  }
}

/// QR и 6-значный код. Сам обновляется, когда код истёк или заблокирован.
class PairingCard extends StatefulWidget {
  const PairingCard({
    super.key,
    required this.controller,
    required this.mode,
    this.content,
    this.onConsumed,
    this.qrSize = 230,
  });

  final double qrSize;

  final AppController controller;
  final PairingMode mode;
  final Outgoing? content;
  final VoidCallback? onConsumed;

  @override
  State<PairingCard> createState() => _PairingCardState();
}

class _PairingCardState extends State<PairingCard> {
  PairingSlot? _slot;
  Timer? _timer;
  bool _opening = false;
  bool _done = false;

  Engine get engine => widget.controller.engine;

  @override
  void initState() {
    super.initState();
    engine.addListener(_sync);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _sync());
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    _timer?.cancel();
    engine.removeListener(_sync);
    final slot = _slot;
    final target = engine;
    // Нельзя уведомлять слушателей во время разборки дерева.
    if (slot != null) scheduleMicrotask(() => target.closeSlot(slot));
    super.dispose();
  }

  void _sync() {
    if (!mounted || _opening || _done) return;
    final slot = _slot;
    if (slot != null && slot.consumed && widget.onConsumed != null) {
      _done = true;
      widget.onConsumed!();
      return;
    }
    if (engine.ready &&
        (slot == null ||
            slot.consumed ||
            slot.expired ||
            engine.pairing.current == null)) {
      _opening = true;
      _slot = engine.openSlot(widget.mode, content: widget.content);
      _opening = false;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final slot = _slot;
    final p = context.palette;
    if (slot == null || engine.addresses.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              engine.startError ??
                  (!engine.ready
                      ? 'Готовим защищённое соединение…'
                      : 'Нет сети — подключитесь к Wi-Fi'),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    final left = slot.remaining;
    final seconds = (left.inSeconds % 60).toString().padLeft(2, '0');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.mode == PairingMode.send
              ? 'Отсканируйте QR на получателе или введите там этот код'
              : 'Отсканируйте QR на другом устройстве или введите там этот код',
          textAlign: TextAlign.center,
          style: TextStyle(color: p.muted),
        ),
        const SizedBox(height: 14),
        QrView(engine.qrLink(slot), size: widget.qrSize),
        const SizedBox(height: 14),
        Text('6-ЗНАЧНЫЙ КОД',
            style: TextStyle(
                color: p.muted, fontSize: 12, letterSpacing: 1.4)),
        const SizedBox(height: 6),
        CodeDisplay(slot.code,
            onCopied: () => widget.controller.toast('Код скопирован')),
        const SizedBox(height: 6),
        Text('Одноразовый, действует ещё ${left.inMinutes}:$seconds',
            style: TextStyle(color: p.muted, fontSize: 12.5)),
        const SizedBox(height: 12),
        Pulse(
          label: widget.mode == PairingMode.send
              ? 'Ждём, пока получатель подключится…'
              : 'Ожидание подключения другого устройства…',
        ),
      ],
    );
  }
}

/// Окно «показать QR и код» для отправителя.
Future<void> showShareCode(
    BuildContext context, AppController c, Outgoing content) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('Отправить по коду',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                  ),
                ],
              ),
              PairingCard(
                controller: c,
                mode: PairingMode.send,
                content: content,
                onConsumed: () {
                  final route = ModalRoute.of(dialogContext);
                  if (route != null && route.isActive) {
                    Navigator.of(dialogContext).removeRoute(route);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class AddressDialog extends StatefulWidget {
  const AddressDialog({super.key});

  @override
  State<AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<AddressDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_text.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Подключение по адресу'),
        content: TextField(
          controller: _text,
          autofocus: true,
          keyboardType: TextInputType.url,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            hintText: '192.168.1.5:47817',
            helperText: 'Адрес указан в настройках другого устройства',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Отмена')),
          FilledButton(onPressed: _submit, child: const Text('Подключить')),
        ],
      );
}

/// Код сверки на стороне того, кто просит привязку.
class LinkCodeDialog extends StatelessWidget {
  const LinkCodeDialog(this.code, {super.key});
  final ValueListenable<String?> code;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Привязка'),
        content: ValueListenableBuilder<String?>(
          valueListenable: code,
          builder: (context, value, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value == null
                  ? 'Подключаемся…'
                  : 'Подтвердите на другом устройстве, если там тот же код:'),
              const SizedBox(height: 12),
              if (value != null)
                Text(value,
                    style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4)),
              const SizedBox(height: 12),
              const CircularProgressIndicator(),
            ],
          ),
        ),
      );
}
