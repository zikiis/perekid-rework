import 'package:flutter/material.dart';

import '../core/engine.dart';
import 'app.dart';
import 'contacts_view.dart';
import 'dialogs.dart';
import 'history_view.dart';
import 'shell.dart';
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
        final running = c.engine.active
            .where((t) => !c.engine.pending.contains(t))
            .toList();
        Widget row(Widget main, Widget side) => IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 3, child: main),
                  const SizedBox(width: 12),
                  Expanded(flex: 2, child: side),
                ],
              ),
            );
        return ListView(
          padding: EdgeInsets.all(wide ? 28 : 16),
          children: [
            if (!wide) ...[_Header(c), const SizedBox(height: 16)],
            row(
              _Tile(
                icon: Icons.upload_rounded,
                title: 'Отправить',
                subtitle: 'Файл или текст на другое устройство',
                primary: true,
                onTap: () => c.open(Section.send),
              ),
              _Tile(
                icon: Icons.star_rounded,
                title: 'Избранное',
                onTap: () => openFavorites(c),
              ),
            ),
            const SizedBox(height: 12),
            row(
              _Tile(
                icon: Icons.download_rounded,
                title: 'Получить',
                subtitle: 'Показать QR-код или 6-значный код',
                onTap: () => c.open(Section.receive),
              ),
              _Tile(
                icon: Icons.history_rounded,
                title: 'История',
                onTap: () => c.open(Section.history),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.tag_rounded, size: 18),
                label: const Text('Ввести код'),
                onPressed: () async {
                  final code = await askForCode(context);
                  if (code != null) await c.connect(code: code, send: false);
                },
              ),
            ),
            for (final transfer in running)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _Running(c, transfer),
              ),
            if (c.engine.outbox.items.isNotEmpty) OutboxList(c),
            Divider(height: 24, color: context.palette.outline),
            _HistoryBlock(c),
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

/// Кнопка меню, статус сети с IP и имя, под которым нас видят.
class _Header extends StatelessWidget {
  const _Header(this.c);
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final engine = c.engine;
    final p = context.palette;
    final (color, status, detail) = engine.startError != null
        ? (Palette.red, 'Ошибка сети', engine.startError!)
        : !engine.ready
            ? (Palette.amber, 'Запуск', 'Подготовка защиты…')
            : engine.addresses.isEmpty
                ? (Palette.red, 'Нет сети', 'Включите Wi-Fi')
                : (Palette.green, 'В сети', engine.addresses.first);
    return Row(
      children: [
        IconButton.outlined(
          tooltip: 'Меню',
          iconSize: 28,
          icon: const Icon(Icons.menu_rounded),
          onPressed: () => Scaffold.of(context).openDrawer(),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            onTap: () => renameDevice(context, c),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(Icons.circle, size: 8, color: color),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(status,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700)),
                        ),
                      ]),
                      Text(detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 12)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.smartphone_rounded, size: 22),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('отображается как:',
                          style: TextStyle(color: p.muted, fontSize: 11)),
                      Text(engine.settings.deviceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.primary = false,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final color = primary ? Colors.white : context.palette.text;
    return Panel(
      color: primary ? Palette.blue : null,
      borderColor: primary ? Palette.blue : null,
      padding: const EdgeInsets.all(16),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: primary ? Colors.white24 : context.palette.surfaceHigh,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, size: 30, color: color),
          ),
          const SizedBox(height: 14),
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w800, color: color)),
          if (subtitle != null)
            Text(subtitle!,
                style: TextStyle(
                    fontSize: 12,
                    color:
                        primary ? Colors.white70 : context.palette.muted)),
        ],
      ),
    );
  }
}

enum _Period {
  today('сегодня', 'Сегодня активности не обнаружено ;('),
  yesterday('вчера', 'Вчера активности не было'),
  week('7 дней', 'За 7 дней активности не было'),
  all('всё время', 'Пока нет перекидов');

  const _Period(this.label, this.empty);
  final String label;
  final String empty;

  bool includes(DateTime time) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return switch (this) {
      _Period.today => !time.isBefore(today),
      _Period.yesterday => time.isBefore(today) &&
          !time.isBefore(DateTime(now.year, now.month, now.day - 1)),
      _Period.week =>
        !time.isBefore(DateTime(now.year, now.month, now.day - 6)),
      _Period.all => true,
    };
  }
}

class _HistoryBlock extends StatefulWidget {
  const _HistoryBlock(this.c);
  final AppController c;

  @override
  State<_HistoryBlock> createState() => _HistoryBlockState();
}

class _HistoryBlockState extends State<_HistoryBlock> {
  _Period _period = _Period.today;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final entries = [
      for (final entry in c.engine.history.entries)
        if (_period.includes(entry.time)) entry
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text('История за',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(width: 10),
            PopupMenuButton<_Period>(
              tooltip: 'Выбрать период',
              initialValue: _period,
              onSelected: (value) => setState(() => _period = value),
              itemBuilder: (_) => [
                for (final period in _Period.values)
                  PopupMenuItem(value: period, child: Text(period.label)),
              ],
              child: Chip(label: Text(_period.label)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (entries.isEmpty)
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
            child: Text(_period.empty,
                textAlign: TextAlign.center,
                style:
                    TextStyle(fontSize: 16, color: context.palette.muted)),
          )
        else ...[
          for (final entry in entries.take(8))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: HistoryTile(c, entry),
            ),
          if (entries.length > 8)
            TextButton(
              onPressed: () => c.open(Section.history),
              child: const Text('Показать всю историю'),
            ),
        ],
      ],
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
