import 'package:flutter/material.dart';

import '../core/engine.dart';
import 'app.dart';
import 'dialogs.dart';
import 'history_view.dart';
import 'theme.dart';
import 'widgets.dart';

class ContactTile extends StatelessWidget {
  const ContactTile(this.c, this.contact, {super.key, this.onTap});
  final AppController c;
  final Contact contact;

  /// По умолчанию открывает карточку устройства.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final online = c.engine.onlinePeer(contact) != null;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        onTap: onTap ?? () => showContact(context, c, contact),
        child: Row(
          children: [
            Icon(deviceIcon(contact.os), color: Palette.blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(contact.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    '${online ? 'В сети' : 'Не видно в поиске'}'
                    '${contact.linked ? ' · привязано' : ''}',
                    style: TextStyle(
                        fontSize: 12,
                        color: online ? Palette.green : p.muted),
                  ),
                ],
              ),
            ),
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
            ),
            IconButton(
              tooltip: contact.linked ? 'Привязано' : 'Привязать',
              icon: Icon(
                  contact.linked
                      ? Icons.verified_user_rounded
                      : Icons.add_link_rounded,
                  color: contact.linked ? Palette.green : null),
              onPressed: () => contact.linked
                  ? showContact(context, c, contact)
                  : c.linkDevice(contact),
            ),
            IconButton(
              tooltip: 'Карточка устройства',
              icon: const Icon(Icons.more_vert_rounded),
              onPressed: () => showContact(context, c, contact),
            ),
          ],
        ),
      ),
    );
  }
}

/// Отложенные отправки.
class OutboxList extends StatelessWidget {
  const OutboxList(this.c, {super.key});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final items = c.engine.outbox.items;
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Ждут отправки'),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Panel(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              child: Row(
                children: [
                  const Icon(Icons.schedule_send_rounded,
                      color: Palette.amber),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text(
                          '${c.engine.contacts.byId(item.contactId)?.name ?? 'Устройство'}'
                          ' · ${item.sending ? 'отправляется' : item.note ?? 'ждём появления в сети'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12, color: context.palette.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Убрать из очереди',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: item.sending
                        ? null
                        : () => c.engine.outbox.remove(item),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

Future<void> showContact(
    BuildContext context, AppController c, Contact contact) {
  return showDialog<void>(
    context: context,
    builder: (dialog) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: ListenableBuilder(
          listenable: c.engine,
          builder: (context, _) {
            final p = context.palette;
            final history = [
              for (final entry in c.engine.history.entries)
                if (entry.peerId == contact.id) entry
            ];
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [
                Icon(deviceIcon(contact.os), size: 40, color: Palette.blue),
                const SizedBox(height: 8),
                Text(contact.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w800)),
                Text(
                  '${contact.addresses.isEmpty ? '' : '${contact.addresses.first}:${contact.port}\n'}'
                  'Отпечаток ${shortFingerprint(contact.fingerprint)}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  icon: const Icon(Icons.send_rounded),
                  label: const Text('Отправить сюда'),
                  onPressed: () {
                    Navigator.of(dialog).pop();
                    c.sendToContact(contact);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('В избранном'),
                  value: contact.favorite,
                  onChanged: (value) {
                    contact.favorite = value;
                    c.engine.contacts.save();
                  },
                ),
                if (contact.linked) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Принимать без вопроса'),
                    subtitle: const Text(
                        'Только то, что подписано ключом этого устройства'),
                    value: contact.autoAccept,
                    onChanged: (value) {
                      contact.autoAccept = value;
                      c.engine.contacts.save();
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.link_off_rounded),
                    label: const Text('Отозвать привязку'),
                    onPressed: () async {
                      if (await confirm(
                          context,
                          'Отозвать привязку?',
                          'Ключ будет удалён, автоприём выключится.',
                          'Отозвать')) {
                        await c.engine.revoke(contact);
                        c.toast('Привязка отозвана');
                      }
                    },
                  ),
                ] else
                  OutlinedButton.icon(
                    icon: const Icon(Icons.link_rounded),
                    label: const Text('Привязать устройство'),
                    onPressed: () {
                      Navigator.of(dialog).pop();
                      c.linkDevice(contact);
                    },
                  ),
                TextButton(
                  onPressed: () async {
                    Navigator.of(dialog).pop();
                    await c.engine.revoke(contact);
                    c.engine.contacts.remove(contact);
                  },
                  child: const Text('Забыть устройство'),
                ),
                const SizedBox(height: 8),
                SectionTitle('Общая история · ${history.length}'),
                if (history.isEmpty)
                  Text('С этим устройством ещё ничего не передавали.',
                      style: TextStyle(color: p.muted)),
                for (final entry in history.take(30))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: HistoryTile(c, entry),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(dialog).pop(),
                  child: const Text('Закрыть'),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// Экран рисков. null — отмена, иначе нужен ли автоприём.
Future<bool?> showRisks(BuildContext context, String name) {
  var autoAccept = false;
  return showDialog<bool>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text('Привязать «$name»?'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                    'Устройства обменяются секретным ключом и будут узнавать друг друга.\n\n'
                    '• Привязывайте только свои устройства.\n'
                    '• При автоприёме файлы сохраняются без вопроса. Кто получит то устройство, сможет присылать их вам.\n'
                    '• Не открывайте неожиданные программы и архивы.\n'
                    '• Сверьте код на обоих экранах. Если коды разные, отклоните.\n'
                    '• Потеряли устройство — отзовите привязку.'),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Принимать от него без вопроса'),
                  value: autoAccept,
                  onChanged: (v) => setState(() => autoAccept = v ?? false),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.of(dialog).pop(autoAccept),
              child: const Text('Продолжить')),
        ],
      ),
    ),
  );
}

/// Получатель просьбы о привязке решает здесь.
Future<void> showLinkRequest(
    BuildContext context, AppController c, LinkRequest request) {
  var autoAccept = false;
  var closed = false;
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) {
      final route = ModalRoute.of(dialog);
      request.decision.future.then((_) {
        if (!closed && route != null && route.isActive) {
          closed = true;
          route.navigator?.removeRoute(route);
        }
      });
      return StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('«${request.device.name}» просит привязку'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                      'Принимайте, только если это ваше устройство и там показан тот же код:'),
                  const SizedBox(height: 10),
                  Text(request.code,
                      style: const TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 4)),
                  if (c.engine.contacts.byId(request.device.id) != null)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                          'Это устройство уже есть в списке: запись будет заменена.',
                          style: TextStyle(color: Palette.amber)),
                    ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('Принимать от него без вопроса'),
                    subtitle: const Text(
                        'Файлы будут сохраняться без подтверждения'),
                    value: autoAccept,
                    onChanged: (v) => setState(() => autoAccept = v ?? false),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => c.engine.answerLink(request, accept: false),
                child: const Text('Отклонить')),
            FilledButton(
                onPressed: () => c.engine.answerLink(request,
                    accept: true, autoAccept: autoAccept),
                child: const Text('Коды совпадают, принять')),
          ],
        ),
      );
    },
  );
}

/// Разделы видны всегда, даже пустые, чтобы функции не приходилось искать.
class FavoritesSection extends StatelessWidget {
  const FavoritesSection(this.c, {super.key, this.includeLinked = false});
  final AppController c;

  /// На экране «Избранное» показываем и привязанные устройства со звездой.
  final bool includeLinked;

  @override
  Widget build(BuildContext context) {
    // Привязанные устройства всегда и так избранные — у них своя секция
    // ниже, здесь их не повторяем, чтобы одна и та же карточка не была видна
    // дважды.
    final favorites = [
      for (final contact in c.engine.contacts.favorites)
        if (includeLinked || !contact.linked) contact
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Избранное'),
        for (final contact in favorites) ContactTile(c, contact),
        if (favorites.isEmpty)
          Panel(
            padding: const EdgeInsets.all(14),
            child: Text(
                'Нажмите ☆ у записи в истории или у найденного устройства.',
                style: TextStyle(color: context.palette.muted)),
          ),
      ],
    );
  }
}

class LinkedSection extends StatelessWidget {
  const LinkedSection(this.c, {super.key, this.hideFavorites = false});
  final AppController c;

  /// Не повторять устройства, уже показанные в избранном.
  final bool hideFavorites;

  @override
  Widget build(BuildContext context) {
    final linked = [
      for (final contact in c.engine.contacts.all)
        if (contact.linked && !(hideFavorites && contact.favorite)) contact
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Привязанные устройства'),
        for (final contact in linked) ContactTile(c, contact),
        FilledButton.tonalIcon(
          icon: const Icon(Icons.add_link_rounded),
          label: const Text('Привязать устройство'),
          onPressed: () => pickDeviceToLink(context, c),
        ),
      ],
    );
  }
}

Future<void> pickDeviceToLink(BuildContext context, AppController c) {
  return showDialog<void>(
    context: context,
    builder: (dialog) => ListenableBuilder(
      listenable: c.engine,
      builder: (context, _) {
        final known = [
          for (final contact in c.engine.contacts.all)
            if (!contact.linked) contact
        ];
        final nearby = [
          for (final peer in c.engine.peers)
            if (c.engine.contacts.byId(peer.device.id) == null) peer
        ];
        Future<void> choose(PeerTarget? target) async {
          if (target == null) return;
          final contact = c.engine.remember(target);
          if (contact == null) {
            c.toast('Не удалось запомнить это устройство');
          } else {
            await c.linkDevice(contact);
          }
        }

        return SimpleDialog(
          title: const Text('Какое устройство привязать?'),
          children: [
            for (final contact in known)
              SimpleDialogOption(
                onPressed: () {
                  Navigator.of(dialog).pop();
                  c.linkDevice(contact);
                },
                child: Text(contact.name),
              ),
            for (final peer in nearby)
              SimpleDialogOption(
                onPressed: () {
                  Navigator.of(dialog).pop();
                  choose(peer.target);
                },
                child: Text('${peer.device.name} · рядом'),
              ),
            if (known.isEmpty && nearby.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                    'Устройств пока не видно. Откройте Pereкид на втором и введите его адрес из настроек.'),
              ),
            SimpleDialogOption(
              onPressed: () async {
                Navigator.of(dialog).pop();
                await choose(await c.askAddress());
              },
              child: const Text('Ввести IP-адрес…',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        );
      },
    ),
  );
}
