import 'dart:io';

import 'package:flutter/material.dart';

import 'app.dart';
import 'background.dart';
import 'history_view.dart';
import 'home_view.dart';
import 'receive_view.dart';
import 'send_view.dart';
import 'settings_view.dart';
import 'theme.dart';
import 'widgets.dart';

const Map<Section, (String, IconData)> sections = {
  Section.home: ('Главная', Icons.home_rounded),
  Section.send: ('Отправить', Icons.upload_rounded),
  Section.receive: ('Получить', Icons.download_rounded),
  Section.history: ('История', Icons.history_rounded),
  Section.settings: ('Настройки', Icons.settings_rounded),
};

Widget sectionView(AppController c, Section section) => switch (section) {
      Section.home => HomeView(c),
      Section.send => SendView(c),
      Section.receive => ReceiveView(c),
      Section.history => HistoryView(c),
      Section.settings => SettingsView(c),
    };

/// Широкое окно — боковое меню (Windows), узкое — мобильные экраны.
class Shell extends StatefulWidget {
  const Shell({super.key, required this.controller});
  final AppController controller;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  bool _wasPaused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.controller.foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused) _wasPaused = true;
    if (state == AppLifecycleState.resumed) {
      if (_wasPaused && Platform.isIOS) widget.controller.engine.restartServer();
      _wasPaused = false;
      widget.controller.refreshNetwork();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return LayoutBuilder(builder: (context, constraints) {
      c.desktop = constraints.maxWidth >= 840;
      if (!c.desktop) {
        return Scaffold(
            body: AppBackground(c.engine, child: SafeArea(child: HomeView(c))));
      }
      return Scaffold(
        body: AppBackground(c.engine,
            child: ListenableBuilder(
          listenable: Listenable.merge([c, c.engine]),
          builder: (context, _) => Row(
            children: [
              _Sidebar(c),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1080),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: KeyedSubtree(
                        key: ValueKey(c.section),
                        child: sectionView(c, c.section),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        )),
      );
    });
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar(this.c);
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: 240,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(right: BorderSide(color: p.outline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(6, 8, 6, 20),
            child: Row(
              children: [
                Logo(size: 40),
                SizedBox(width: 12),
                Text('Pereкид',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          for (final entry in sections.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: c.section == entry.key
                    ? Palette.blue.withValues(alpha: 0.18)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  leading: Icon(entry.value.$2,
                      color: c.section == entry.key ? Palette.blue : p.muted),
                  title: Text(entry.value.$1),
                  onTap: () => c.open(entry.key),
                ),
              ),
            ),
          const Spacer(),
          Panel(
            color: p.surfaceHigh,
            padding: const EdgeInsets.all(14),
            onTap: () => c.open(Section.settings),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.engine.settings.deviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                StatusLine(c.engine),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Отдельный экран раздела на телефоне.
class MobilePage extends StatelessWidget {
  const MobilePage(
      {super.key, required this.controller, required this.section});
  final AppController controller;
  final Section section;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: AppBackground(
          controller.engine,
          child: SafeArea(
            child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 12, 0),
                child: Row(
                  children: [
                    const BackButton(),
                    Expanded(
                      child: Text(sections[section]!.$1,
                          style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              ),
              Expanded(child: sectionView(controller, section)),
            ],
          ),
        )),
      );
}
