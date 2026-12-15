import 'package:flutter/material.dart';

import '../data/settings_store.dart';

const Color kDefaultSeedColor = Color(0xFF00838F); // Cyan 800

const List<String> kSeedSwatchesHex = [
  '#00838F', '#00695C', '#0277BD', '#1565C0', '#283593', '#4527A0',
  '#6A1B9A', '#AD1457', '#C62828', '#D84315', '#EF6C00', '#F9A825',
  '#9E9D24', '#558B2F', '#2E7D32', '#00897B', '#00ACC1', '#039BE5',
  '#1E88E5', '#3949AB', '#5E35B1', '#8E24AA', '#D81B60', '#E53935',
  '#F4511E', '#FB8C00', '#5D4037', '#455A64', '#37474F', '#546E7A',
];

Color parseHexColor(String hex, {Color fallback = kDefaultSeedColor}) {
  final cleaned = hex.trim().replaceFirst('#', '');
  if (cleaned.length == 6) {
    final v = int.tryParse('FF$cleaned', radix: 16);
    if (v != null) return Color(v);
  }
  if (cleaned.length == 8) {
    final v = int.tryParse(cleaned, radix: 16);
    if (v != null) return Color(v);
  }
  return fallback;
}

ThemeMode toFlutterThemeMode(AppThemeMode mode) {
  switch (mode) {
    case AppThemeMode.light:
      return ThemeMode.light;
    case AppThemeMode.dark:
      return ThemeMode.dark;
    case AppThemeMode.system:
      return ThemeMode.system;
  }
}

ThemeData buildAppTheme(AppSettings settings, Brightness brightness) {
  final seed = settings.colorSource == AppColorSource.custom
      ? parseHexColor(settings.userSeedHex)
      : kDefaultSeedColor;
  return ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    ),
  );
}
