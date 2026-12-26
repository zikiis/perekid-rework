import 'package:flutter/material.dart';

import '../core/engine.dart';
import 'app.dart';
import 'contacts_view.dart';
import 'dialogs.dart';
import 'history_view.dart';
import 'theme.dart';
import 'widgets.dart';

class HomeView extends StatelessWidget {
  const HomeView(this.c, {super.key});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.engine]),
      builder: (context, _) {
        final wide = c.desktop;
        final history = c.engine.history.entries;
        final running = c.engine.active
            .where((t) => !c.engine.pending.contains(t))
            .toList();
        final send = _ActionCard(
          icon: Icons.upload_rounded,
          title: 'Отправить',
          subtitle: 'Файл или текст на другое устройство',
          primary: true,
          onTap: () => c.open(Section.send),
        );
        final receive = _ActionCard(
          icon: Icons.download_rounded,
          title: 'Получить',
          subtitle: 'Показать QR-код или 6-значный код',
          onTap: () => c.open(Section.receive),
        );
        return ListView(
          padding: EdgeInsets.all(wide ? 28 : 16),
          children: [
            if (!wide) _Header(c),
            if (c.vpnActive &&
                !c.vpnDismissed &&
                c.engine.searchSettled &&
                !c.engine.lanAlive)
              _VpnWarning(c.dismissVpn),
            const SizedBox(height: 14),
            if (wide)
              Row(children: [
                Expanded(child: send),
                const SizedBox(width: 16),
                Expanded(child: receive),
              ])
            else ...[send, const SizedBox(height: 12), receive],
            for (final transfer in running)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _Running(c, transfer),
              ),
            if (c.engine.contacts.favorites.isNotEmpty) ...[
              const SizedBox(height: 16),
              const SectionTitle('Избранное'),
              for (final contact in c.engine.contacts.favorites)
                ContactTile(c, contact),
            ],
            if (c.engine.outbox.items.isNotEmpty) ...[
              const SizedBox(height: 8),
              OutboxList(c),
            ],
            const SizedBox(height: 16),
            SectionTitle(
              'История перекидов · ${history.length}',
              trailing: TextButton.icon(
                icon: const Icon(Icons.tag_rounded, size: 18),
                label: const Text('Ввести код'),
                onPressed: () async {
                  final code = await askForCode(context);
                  if (code != null) await c.connect(code: code, send: false);
                },
              ),
            ),
            if (history.isEmpty)
              const EmptyState(
                icon: Icons.inbox_rounded,
                title: 'Пока нет перекидов',
                message:
                    'Нажмите «Отправить» или «Получить», чтобы передать первый файл или текст.',
              )
            else ...[
              for (final entry in history.take(8))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: HistoryTile(c, entry),
                ),
              if (history.length > 8)
                TextButton(
                  onPressed: () => c.open(Section.history),
                  child: const Text('Показать всю историю'),
                ),
            ],
            const SizedBox(height: 20),
            Text(
              'Файлы передаются напрямую и только после подтверждения получателя',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.palette.muted, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.c);
  final AppController c;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              const Logo(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Pereкид',
                        style: TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w800)),
                    StatusLine(c.engine),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Настройки',
                icon: const Icon(Icons.settings_rounded),
                onPressed: () => c.open(Section.settings),
              ),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () => renameDevice(context, c),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.smartphone_rounded, size: 18),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(c.engine.settings.deviceName,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.edit_rounded, size: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VpnWarning extends StatelessWidget {
  const _VpnWarning(this.onClose);
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Panel(
          borderColor: Palette.amber,
          padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
          child: Row(
            children: [
              const Icon(Icons.vpn_key_rounded, color: Palette.amber),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                    'Устройств не видно, а VPN включён. Если не подключается, '
                    'разрешите в нём локальную сеть.'),
              ),
              IconButton(
                tooltip: 'Скрыть',
                icon: const Icon(Icons.close_rounded),
                onPressed: onClose,
              ),
            ],
          ),
        ),
      );
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final muted = primary ? Colors.white70 : context.palette.muted;
    final strong = primary ? Colors.white : context.palette.text;
    return Panel(
      color: primary ? Palette.blue : null,
      borderColor: primary ? Palette.blue : null,
      padding: const EdgeInsets.all(20),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: primary ? Colors.white24 : context.palette.surfaceHigh,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, color: strong, size: 30),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: strong)),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(color: muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Идущая передача: по нажатию возвращает на экран прогресса.
class _Running extends StatelessWidget {
  const _Running(this.c, this.transfer);
  final AppController c;
  final Transfer transfer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: transfer,
        builder: (context, _) => Panel(
          borderColor: Palette.blue,
          onTap: () => c.showTransfer(transfer),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${transfer.title} · ${transfer.peer.name}',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: transfer.status == TransferStatus.transferring
                    ? transfer.progress
                    : null,
                minHeight: 6,
                borderRadius: BorderRadius.circular(6),
              ),
            ],
          ),
        ),
      );
}
