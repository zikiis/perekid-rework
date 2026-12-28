import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../core/engine.dart';
import '../core/update_check.dart';
import '../core/util.dart';
import '../platform/bridge.dart';
import 'background.dart';
import 'contacts_view.dart';
import 'dialogs.dart';
import 'shell.dart';
import 'theme.dart';
import 'transfer_view.dart';

enum Section { home, send, receive, favorites, history, settings }

/// Что пользователь собрался отправить. Живёт, пока открыто приложение.
class SendDraft extends ChangeNotifier {
  bool textMode = false;
  final List<SourceFile> files = [];
  final TextEditingController text = TextEditingController();
  PeerTarget? target;

  /// Получатель из избранного или Direct Share.
  String? contactId;

  void setContact(String? id) {
    contactId = id;
    notifyListeners();
  }

  bool get hasContent =>
      textMode ? text.text.trim().isNotEmpty : files.isNotEmpty;

  Outgoing? toOutgoing() {
    if (!hasContent) return null;
    return textMode
        ? Outgoing.text(text.text)
        : Outgoing.files(List.of(files));
  }

  void setTextMode(bool value) {
    textMode = value;
    notifyListeners();
  }

  void addFiles(Iterable<SourceFile> added) {
    textMode = false;
    files.addAll(added);
    notifyListeners();
  }

  void removeFile(SourceFile file) {
    files.remove(file);
    notifyListeners();
  }

  void setText(String value) {
    textMode = true;
    text.text = value;
    notifyListeners();
  }

  void setTarget(PeerTarget? value) {
    target = value;
    notifyListeners();
  }

  void clear() {
    files.clear();
    text.clear();
    notifyListeners();
  }

  void touch() => notifyListeners();
}

class AppController extends ChangeNotifier {
  AppController(this.engine, this.bridge)
      : themeMode = ValueNotifier(_mode(engine.settings.theme));

  final Engine engine;
  final NativeBridge bridge;
  final SendDraft draft = SendDraft();
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  final ValueNotifier<ThemeMode> themeMode;

  Section section = Section.home;
  bool desktop = false;
  bool vpnActive = false;
  bool vpnDismissed = false;
  String _shareTargets = '';
  bool foreground = true;
  final List<Transfer> _incoming = [];
  bool _asking = false;

  static ThemeMode _mode(String name) => switch (name) {
        'light' => ThemeMode.light,
        'system' => ThemeMode.system,
        _ => ThemeMode.dark,
      };

  Future<void> start() async {
    engine.events.listen(_onEvent);
    bridge.onLaunchData = () => unawaited(_consumeLaunchData());
    bridge.onFilesDropped = (files) {
      if (files.isEmpty) return;
      draft.addFiles(files);
      if (section != Section.send) open(Section.send);
    };
    await refreshNetwork();
    engine.contacts.addListener(_publishShareTargets);
    _publishShareTargets();
    await engine.start();
    await _consumeLaunchData();
    unawaited(_checkUpdate());
  }

  /// Тихо спрашивает GitHub Releases при входе. Офлайн или таймаут — просто
  /// ничего не показываем, никаких ошибок пользователю.
  Future<void> _checkUpdate() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    final info = await checkForUpdate();
    if (info == null || info.version == engine.settings.skippedVersion) return;
    final context = _overlay;
    if (context == null || !context.mounted) return;
    final action = await showUpdateDialog(context, info);
    switch (action) {
      case UpdateAction.skip:
        engine.settings.skippedVersion = info.version;
        await engine.settings.save();
      case UpdateAction.openGithub:
        await bridge.open(info.htmlUrl);
      case UpdateAction.downloadApk:
        if (info.apkUrl != null) await bridge.open(info.apkUrl!);
      case null:
        break;
    }
  }

  void _publishShareTargets() {
    final targets = [
      for (final contact in engine.contacts.favorites.take(4))
        {'id': contact.id, 'name': contact.name}
    ];
    if ('$targets' == _shareTargets) return;
    _shareTargets = '$targets';
    unawaited(bridge.setShareTargets(targets));
  }

  void dismissVpn() {
    vpnDismissed = true;
    notifyListeners();
  }

  BuildContext? get _overlay => navigatorKey.currentState?.overlay?.context;

  /// Показывает «подождите» на время работы и сообщает об ошибке.
  Future<T?> _busy<T>(String message, Future<T> Function() work) async {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return null;
    final route = DialogRoute<void>(
      context: navigator.overlay!.context,
      barrierDismissible: false,
      builder: (_) => BusyDialog(message),
    );
    unawaited(navigator.push(route));
    String? error;
    T? result;
    try {
      await engine.whenStarted.timeout(Timeouts.search);
      result = await work();
    } on ConnectException catch (e) {
      error = e.message;
    } catch (e) {
      error = describeError(e);
    } finally {
      if (route.isActive) navigator.removeRoute(route);
    }
    if (error != null) toast(error);
    return result;
  }

  Future<void> sendToContact(Contact contact) async {
    final content = draft.toOutgoing();
    if (content == null) {
      draft.setContact(contact.id);
      open(Section.send);
      toast('Выберите, что отправить для «${contact.name}»');
      return;
    }
    final target = engine.targetFor(contact);
    final reachable = await _busy(
        'Проверяем «${contact.name}»…', () => engine.isReachable(target));
    final context = _overlay;
    if (reachable == null || context == null || !context.mounted) return;
    if (reachable) {
      target.device = contact.device;
      sendDraft(target);
      return;
    }
    if (await confirm(
        context,
        '«${contact.name}» не в сети',
        'Отправить, когда устройство появится? Приложение должно оставаться запущенным, получатель сможет принять или отклонить.',
        'Отложить')) {
      try {
        await engine.enqueue(contact, content);
        draft.clear();
        draft.setContact(null);
        toast('Добавлено в очередь');
      } catch (_) {
        toast('Не удалось сохранить файлы для отправки');
      }
    }
  }

  /// Спрашивает IP:порт и отпечаток. null — отменено или не вышло.
  Future<PeerTarget?> askAddress() async {
    var context = _overlay;
    if (context == null) return null;
    final input = await showDialog<String>(
        context: context, builder: (_) => const AddressDialog());
    if (input == null) return null;
    final target =
        await _busy('Подключаемся…', () => engine.probe(input));
    context = _overlay;
    if (target == null || context == null || !context.mounted) return null;
    final same = await confirm(
        context,
        'Это «${target.device?.name}»?',
        'Отпечаток: ${shortFingerprint(target.fingerprint)}\n\nСверьте его с настройками того устройства.',
        'Совпадает');
    return same ? target : null;
  }

  Future<void> connectByAddress() async {
    final target = await askAddress();
    if (target == null) return;
    draft.setTarget(target);
    open(Section.send);
  }

  /// Копирует выбранную картинку в приложение и делает её фоном.
  Future<void> pickBackground() async {
    try {
      final files = await bridge.pickFiles();
      if (files.isEmpty) return;
      final file = files.first;
      final ext = file.name.split('.').last.toLowerCase();
      if (!const ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'].contains(ext)) {
        toast('Выберите картинку: JPG, PNG или WEBP');
        return;
      }
      final path = joinPath(engine.dataDirectory,
          'background-${DateTime.now().millisecondsSinceEpoch}.$ext');
      final sink = File(path).openWrite();
      try {
        await sink.addStream(file.openRead());
      } finally {
        await sink.close();
      }
      await setBackground('photo:$path');
    } catch (_) {
      toast('Не удалось поставить этот фон');
    }
  }

  Future<void> setBackground(String value) async {
    final old = engine.settings.background;
    await engine.updateSettings((s) => s.background = value);
    if (old.startsWith('photo:') && old != value) {
      try {
        await File(old.substring(6)).delete();
      } on FileSystemException {
        // Уже удалён.
      }
    }
  }

  Future<void> linkDevice(Contact contact) async {
    var context = _overlay;
    final navigator = navigatorKey.currentState;
    if (context == null || navigator == null) return;
    final autoAccept = await showRisks(context, contact.name);
    if (autoAccept == null || !navigator.mounted) return;
    final code = ValueNotifier<String?>(null);
    final route = DialogRoute<void>(
      context: navigator.overlay!.context,
      barrierDismissible: false,
      builder: (_) => LinkCodeDialog(code),
    );
    unawaited(navigator.push(route));
    String? error;
    try {
      await engine.link(engine.targetFor(contact),
          autoAccept: autoAccept, onCode: (value) => code.value = value);
    } on ConnectException catch (e) {
      error = e.message;
    } catch (e) {
      error = describeError(e);
    } finally {
      if (route.isActive) navigator.removeRoute(route);
    }
    toast(error ?? 'Устройства привязаны');
  }

  Future<void> refreshNetwork() async {
    final vpn = await bridge.prepareNetwork();
    if (vpn != vpnActive) {
      vpnActive = vpn;
      notifyListeners();
    }
  }

  void setTheme(String name) {
    themeMode.value = _mode(name);
    unawaited(engine.updateSettings((s) => s.theme = name));
  }

  void open(Section target) {
    section = target;
    notifyListeners();
    if (desktop) return;
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;
    navigator.popUntil((route) => route.isFirst);
    if (target != Section.home) {
      navigator.push(MaterialPageRoute<void>(
          builder: (_) => MobilePage(controller: this, section: target)));
    }
  }

  void toast(String message) {
    messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _onEvent(EngineEvent event) {
    switch (event) {
      case IncomingRequestEvent(:final transfer):
        _incoming.add(transfer);
        if (!foreground) {
          bridge.notify('Входящая передача',
              '${transfer.peer.name}: ${transfer.summary}');
        }
        unawaited(_askNext());
      case OutgoingStartedEvent(:final transfer):
        showTransfer(transfer);
      case PeerPairedEvent(:final device):
        toast('${device.name} подключился — ждём файлы');
      case LinkRequestEvent(:final request):
        final context = _overlay;
        if (context != null) showLinkRequest(context, this, request);
      case AutoAcceptedEvent(:final transfer):
        toast('Принимаем от ${transfer.peer.name}: ${transfer.summary}');
    }
  }

  /// Запросы на приём показываются по одному.
  Future<void> _askNext() async {
    if (_asking) return;
    _asking = true;
    while (_incoming.isNotEmpty) {
      final context = navigatorKey.currentState?.overlay?.context;
      if (context == null) break;
      final transfer = _incoming.removeAt(0);
      if (transfer.status.isFinished) continue;
      final accepted = await showIncomingDialog(context, transfer);
      if (accepted == true) {
        engine.accept(transfer);
        showTransfer(transfer);
      } else if (accepted == false) {
        engine.reject(transfer);
      }
    }
    _asking = false;
  }

  void showTransfer(Transfer transfer) {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;
    if (desktop) {
      showDialog<void>(
        context: navigator.overlay!.context,
        builder: (_) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
            child: TransferView(controller: this, transfer: transfer),
          ),
        ),
      );
    } else {
      navigator.push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: AppBackground(engine,
              child: SafeArea(
                  child: TransferView(controller: this, transfer: transfer))),
        ),
      ));
    }
  }

  /// Подключение по QR-ссылке или 6-значному коду.
  Future<void> connect({String? link, String? code, bool send = false}) async {
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;
    final route = DialogRoute<void>(
      context: navigator.overlay!.context,
      barrierDismissible: false,
      builder: (_) => const BusyDialog('Ищем устройство…'),
    );
    unawaited(navigator.push(route));
    ConnectResult? result;
    String? error;
    try {
      await engine.whenStarted;
      result = link != null
          ? await engine.connectByLink(link)
          : await engine.connectByCode(code!);
    } on ConnectException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Не удалось подключиться';
    } finally {
      if (route.isActive) navigator.removeRoute(route);
    }
    if (error != null) {
      toast(error);
      return;
    }
    final target = result?.target;
    if (target == null) return;
    draft.setTarget(target);
    if (send && draft.hasContent) {
      sendDraft(target);
    } else {
      open(Section.send);
      toast('Подключено: ${target.device?.name}. Выберите, что отправить.');
    }
  }

  void sendDraft(PeerTarget target) {
    final content = draft.toOutgoing();
    if (content == null) {
      toast('Сначала выберите файлы или введите текст');
      return;
    }
    if (!engine.ready) {
      toast(engine.startError ?? 'Сеть ещё запускается');
      return;
    }
    final transfer = engine.send(target, content);
    draft.setTarget(null);
    draft.setContact(null);
    void clearWhenDone() {
      if (!transfer.status.isFinished) return;
      transfer.removeListener(clearWhenDone);
      if (transfer.status == TransferStatus.done) draft.clear();
    }

    transfer.addListener(clearWhenDone);
    showTransfer(transfer);
  }

  Future<void> scanQr({bool send = false}) async {
    try {
      final link = await bridge.scanQr();
      if (link != null) await connect(link: link, send: send);
    } catch (_) {
      toast('Сканер недоступен. Введите 6-значный код.');
    }
  }

  Future<void> _consumeLaunchData() async {
    final data = await bridge.takeLaunchData();
    if (data == null) return;
    if (data.target != null) {
      // Только выбираем получателя: отправляет пользователь сам.
      draft.setContact(data.target);
    }
    if (data.link != null) {
      await connect(link: data.link);
    } else if (data.files.isNotEmpty) {
      draft.addFiles(data.files);
      open(Section.send);
    } else if (data.text != null) {
      draft.setText(data.text!);
      open(Section.send);
    } else if (data.target != null) {
      open(Section.send);
    }
  }
}

class PerekidApp extends StatelessWidget {
  const PerekidApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: controller.themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Pereкид',
        debugShowCheckedModeBanner: false,
        navigatorKey: controller.navigatorKey,
        scaffoldMessengerKey: controller.messengerKey,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: mode,
        locale: const Locale('ru'),
        supportedLocales: const [Locale('ru')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Shell(controller: controller),
      ),
    );
  }
}
