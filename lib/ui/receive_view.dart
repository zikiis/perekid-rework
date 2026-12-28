import 'dart:io';

import 'package:flutter/material.dart';

import '../core/engine.dart';
import 'app.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

class ReceiveView extends StatelessWidget {
  const ReceiveView(this.c, {super.key});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    // На невысоких экранах уменьшаем QR, чтобы низ не уезжал за край.
    final qr =
        (MediaQuery.sizeOf(context).height * 0.20).clamp(130.0, 230.0);
    // Системные отступы (жесты/навигация) плюс запас, чтобы на некоторых
    // устройствах низ карточки не обрезался системной панелью.
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final code = Panel(
      padding: const EdgeInsets.all(14),
      child: PairingCard(
          controller: c, mode: PairingMode.receive, qrSize: qr),
    );
    final other = Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Код другого устройства',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Если отправитель показывает свой код, введите его здесь.',
              style: TextStyle(color: context.palette.muted)),
          const SizedBox(height: 12),
          CodeField(onSubmit: (value) => c.connect(code: value)),
          if (Platform.isAndroid || Platform.isIOS) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('Сканировать QR'),
              onPressed: () => c.scanQr(),
            ),
          ],
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: c.desktop
            ? const EdgeInsets.all(28)
            : EdgeInsets.fromLTRB(16, 12, 16, 56 + bottomInset),
        child: constraints.maxWidth > 700
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: code),
                  const SizedBox(width: 16),
                  Expanded(child: other),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [code, const SizedBox(height: 14), other],
              ),
      ),
    );
  }
}
