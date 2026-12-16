import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'data/desktop_bridge.dart';
import 'data/single_instance.dart';
import 'state/app_controller.dart';
import 'ui/home_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final fileArgs = SingleInstanceServer.extractFileArgs(args);
  final cfgDir = await AppController.resolveConfigDir();
  final forwarded = await SingleInstanceServer.tryForwardToPrimary(
    configDir: cfgDir,
    filePaths: fileArgs,
  );
  if (forwarded) {
    exit(0);
  }

  final controller = AppController();
  await controller.init(initialFilePaths: fileArgs);
  final startInSettings = args.contains('--settings');
  runApp(GokapiFlutterApp(
    controller: controller,
    initialSettings: startInSettings,
  ));
}

class GokapiFlutterApp extends StatefulWidget {
  const GokapiFlutterApp({
    super.key,
    required this.controller,
    this.initialSettings = false,
  });

  final AppController controller;
  final bool initialSettings;

  @override
  State<GokapiFlutterApp> createState() => _GokapiFlutterAppState();
}

class _GokapiFlutterAppState extends State<GokapiFlutterApp> {
  late bool _showSettings = widget.initialSettings;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final s = widget.controller.settings;
        return MaterialApp(
          title: 'Files - Gokapi',
          debugShowCheckedModeBanner: false,
          themeMode: toFlutterThemeMode(s.themeMode),
          theme: buildAppTheme(s, Brightness.light),
          darkTheme: buildAppTheme(s, Brightness.dark),
          home: Builder(
            builder: (ctx) {
              if (Platform.isWindows) {
                final isDark = Theme.of(ctx).brightness == Brightness.dark;
                unawaited(DesktopBridge.setDarkTitleBar(isDark));
              }
              return _showSettings
                  ? SettingsScreen(
                      controller: widget.controller,
                      onBack: () => setState(() => _showSettings = false),
                    )
                  : HomeScreen(
                      controller: widget.controller,
                      onOpenSettings: () =>
                          setState(() => _showSettings = true),
                    );
            },
          ),
        );
      },
    );
  }
}
