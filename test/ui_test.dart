import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:perekid/core/engine.dart';
import 'package:perekid/platform/bridge.dart';
import 'package:perekid/ui/app.dart';

void main() {
  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('все разделы открываются при ${size.width.toInt()} px',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      late Directory root;
      late Engine engine;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('perekid_ui');
        engine = Engine(
            dataDirectory: root.path, os: 'windows', defaultName: 'Тест');
        await engine.load();
      });
      final controller = AppController(engine, NativeBridge());
      await tester.pumpWidget(PerekidApp(controller: controller));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.scrollUntilVisible(find.text('Сегодня активности не обнаружено ;('), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Сегодня активности не обнаружено ;('), findsOneWidget);

      for (final section in Section.values) {
        controller.open(section);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: section.name);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => root.delete(recursive: true));
    });
  }
}
