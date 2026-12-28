import 'dart:io';

import 'package:flutter/material.dart';

import '../core/update_check.dart';
import 'app.dart';
import 'background.dart';
import 'contacts_view.dart';
import 'dialogs.dart';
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
            drawer: AppDrawer(c),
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
  const _Sidebar(this.c, {this.selected, this.beforeAction});
  final AppController c;

  /// Подсвеченный пункт; без него берётся текущий раздел (ПК).
  final Section? selected;

  /// В телефонном меню сначала закрывает его.
  final VoidCallback? beforeAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final current = selected ?? c.section;
    void act(VoidCallback action) {
      beforeAction?.call();
      action();
    }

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
                color: current == entry.key
                    ? Palette.blue.withValues(alpha: 0.18)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: ListTile(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  leading: Icon(entry.value.$2,
                      color: current == entry.key ? Palette.blue : p.muted),
                  title: Text(entry.value.$1),
                  onTap: () => act(() => c.open(entry.key)),
                ),
              ),
            ),
          const Spacer(),
          TextButton.icon(
            icon: const Icon(Icons.system_update_rounded),
            label: const Text('Проверить обновления'),
            onPressed: () => act(() => checkUpdatesManually(c)),
          ),
          const SizedBox(height: 8),
          Panel(
            color: p.surfaceHigh,
            padding: const EdgeInsets.all(14),
            onTap: () => act(() => c.open(Section.settings)),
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

/// Боковое меню на телефоне: та же панель, что и на ПК.
class AppDrawer extends StatelessWidget {
  const AppDrawer(this.c, {super.key, this.selected = Section.home});
  final AppController c;
  final Section selected;

  @override
  Widget build(BuildContext context) => Drawer(
        width: 260,
        backgroundColor: context.palette.surface,
        shape: const RoundedRectangleBorder(),
        child: SafeArea(
          child: ListenableBuilder(
            listenable: Listenable.merge([c, c.engine]),
            // Прокрутка нужна для низких экранов и альбомной ориентации.
            builder: (context, _) => LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: _Sidebar(
                      c,
                      selected: selected,
                      beforeAction: () => Navigator.of(context).pop(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

void openFavorites(AppController c) {
  c.navigatorKey.currentState
      ?.push(MaterialPageRoute<void>(builder: (_) => FavoritesPage(c)));
}

/// Избранные и привязанные устройства.
class FavoritesPage extends StatefulWidget {
  const FavoritesPage(this.c, {super.key});
  final AppController c;

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  late final Section _opened;
  ModalRoute<void>? _route;

  @override
  void initState() {
    super.initState();
    _opened = widget.c.section;
    widget.c.addListener(_leave);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    widget.c.removeListener(_leave);
    super.dispose();
  }

  /// На широком окне open() не снимает экраны, поэтому уходим сами.
  void _leave() {
    final route = _route;
    if (widget.c.section != _opened && route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    return Scaffold(
      body: AppBackground(
        c.engine,
        child: SafeArea(
          child: ListenableBuilder(
            listenable: c.engine,
            builder: (context, _) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Row(children: [
                  BackButton(),
                  Text('Избранное',
                      style: TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w800)),
                ]),
                FavoritesSection(c),
                const SizedBox(height: 8),
                LinkedSection(c),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool _checkingUpdate = false;

/// Ручная проверка из меню. Использует те же функции и диалог, что и
/// автопроверка; контроллер и update_check не меняются.
Future<void> checkUpdatesManually(AppController c) async {
  final navigator = c.navigatorKey.currentState;
  if (navigator == null || _checkingUpdate) return;
  _checkingUpdate = true;
  try {
    final route = DialogRoute<void>(
      context: navigator.overlay!.context,
      barrierDismissible: false,
      builder: (_) => const BusyDialog('Проверяем обновления…'),
    );
    navigator.push(route);
    final info = await checkForUpdate();
    if (route.isActive) navigator.removeRoute(route);
    if (info == null) {
      c.toast('Новых версий не найдено. Если ждёте обновление, проверьте интернет.');
      return;
    }
    final context = navigator.overlay?.context;
    if (context == null || !context.mounted) return;
    switch (await showUpdateDialog(context, info)) {
      case UpdateAction.skip:
        c.engine.settings.skippedVersion = info.version;
        await c.engine.settings.save();
      case UpdateAction.openGithub:
        await c.bridge.open(info.htmlUrl);
      case UpdateAction.downloadApk:
        if (info.apkUrl != null) await c.bridge.open(info.apkUrl!);
      case null:
        break;
    }
  } finally {
    _checkingUpdate = false;
  }
}

/// Отдельный экран раздела на телефоне.
class MobilePage extends StatelessWidget {
  const MobilePage(
      {super.key, required this.controller, required this.section});
  final AppController controller;
  final Section section;

  @override
  Widget build(BuildContext context) {
    final menu = section == Section.settings;
    return Scaffold(
      drawer: menu ? AppDrawer(controller, selected: section) : null,
      body: AppBackground(
        controller.engine,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 12, 0),
                child: Row(
                  children: [
                    if (menu)
                      Builder(
                        builder: (context) => IconButton(
                          tooltip: 'Меню',
                          icon: const Icon(Icons.menu_rounded),
                          onPressed: () => Scaffold.of(context).openDrawer(),
                        ),
                      )
                    else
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
        ),
      ),
    );
  }
}
