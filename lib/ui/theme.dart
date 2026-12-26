import 'dart:io';

import 'package:flutter/material.dart';

class Palette {
  const Palette._(this.background, this.surface, this.surfaceHigh, this.outline,
      this.text, this.muted);

  static const dark = Palette._(Color(0xFF101216), Color(0xFF181B20),
      Color(0xFF22262E), Color(0xFF2C313B), Color(0xFFEAEDF2), Color(0xFF9AA3B2));
  static const light = Palette._(Color(0xFFF3F5F9), Color(0xFFFFFFFF),
      Color(0xFFE9EDF4), Color(0xFFDCE1EA), Color(0xFF14171C), Color(0xFF5C6575));

  static const blue = Color(0xFF2F6BFF);
  static const green = Color(0xFF2BC48A);
  static const amber = Color(0xFFFFB547);
  static const red = Color(0xFFFF5C6C);

  final Color background;
  final Color surface;
  final Color surfaceHigh;
  final Color outline;
  final Color text;
  final Color muted;
}

extension PaletteContext on BuildContext {
  Palette get palette => Theme.of(this).brightness == Brightness.dark
      ? Palette.dark
      : Palette.light;
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: Palette.blue,
    brightness: brightness,
  ).copyWith(
    primary: Palette.blue,
    onPrimary: Colors.white,
    surface: p.surface,
    onSurface: p.text,
    onSurfaceVariant: p.muted,
    outline: p.outline,
    outlineVariant: p.outline,
    surfaceContainerLow: p.surface,
    surfaceContainer: p.surface,
    surfaceContainerHigh: p.surface,
    surfaceContainerHighest: p.surfaceHigh,
    secondaryContainer: Palette.blue.withValues(alpha: 0.2),
    onSecondaryContainer: p.text,
    error: Palette.red,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.background,
    fontFamily: Platform.isWindows ? 'Segoe UI' : null,
  );
  final shape =
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: p.text, displayColor: p.text),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48), shape: shape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: shape,
        side: BorderSide(color: p.outline),
        foregroundColor: p.text,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.surfaceHigh,
      contentTextStyle: TextStyle(color: p.text),
    ),
  );
}
