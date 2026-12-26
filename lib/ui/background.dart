import 'dart:io';

import 'package:flutter/material.dart';

import '../core/engine.dart';
import 'theme.dart';

/// Готовые фоны: три цветовых пятна поверх основного цвета темы.
const Map<String, (String, List<Color>)> backgrounds = {
  'aurora': (
    'Аврора',
    [Color(0xFF2F6BFF), Color(0xFF8B5CF6), Color(0xFF14B8A6)]
  ),
  'ocean': (
    'Океан',
    [Color(0xFF0EA5E9), Color(0xFF2563EB), Color(0xFF06B6D4)]
  ),
  'sunset': (
    'Закат',
    [Color(0xFFF97316), Color(0xFFEC4899), Color(0xFF7C3AED)]
  ),
  'graphite': ('Графит', []),
};

class AppBackground extends StatelessWidget {
  const AppBackground(this.engine, {super.key, required this.child});
  final Engine engine;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: engine,
        child: child,
        builder: (context, child) {
          final base = context.palette.background;
          final dark = Theme.of(context).brightness == Brightness.dark;
          final value = engine.settings.background;
          final photo =
              value.startsWith('photo:') ? value.substring(6) : null;
          final colors =
              photo != null ? const <Color>[] : backgrounds[value]?.$2 ?? [];
          const centers = [
            Alignment(-1, -1),
            Alignment(1.2, -0.2),
            Alignment(-0.6, 1.1),
          ];
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: base),
              if (photo != null) ...[
                Image.file(File(photo),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                // Затемнение, чтобы текст читался на любом снимке.
                ColoredBox(color: base.withValues(alpha: 0.55)),
              ],
              for (var i = 0; i < colors.length; i++)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: centers[i],
                      radius: 1.2,
                      colors: [
                        colors[i].withValues(alpha: dark ? 0.42 : 0.30),
                        colors[i].withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              child!,
            ],
          );
        },
      );
}
