import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gokapi_desktop/data/models.dart';
import 'package:gokapi_desktop/data/pairing.dart';
import 'package:gokapi_desktop/data/settings_store.dart';
import 'package:gokapi_desktop/state/app_controller.dart';
import 'package:gokapi_desktop/ui/expressive.dart';
import 'package:gokapi_desktop/ui/home_screen.dart';
import 'package:gokapi_desktop/ui/settings_screen.dart';
import 'package:gokapi_desktop/ui/theme.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final light = l1 > l2 ? l1 : l2;
  final dark = l1 > l2 ? l2 : l1;
  return (light + 0.05) / (dark + 0.05);
}

void main() {
  testWidgets('HomeScreen and SettingsScreen render cleanly at desktop size',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = AppController();
    ctrl.credentials = const ServerCredentials(
      serverUrl: 'https://files.example.ts.net',
      apiKey: 'key',
    );
    ctrl.files = [
      const GokapiFile(
        id: 'f1',
        name: 'gokapi-desktop-0.3.42.exe',
        sizeBytes: 11000000,
        size: '10.5 MB',
        contentType: 'application/octet-stream',
        uploadDate: 1797340000,
        expireAt: 1797940000,
        unlimitedTime: false,
        downloadsRemaining: 0,
        unlimitedDownloads: true,
        hotlinkId: '',
        encrypted: false,
      ),
    ];
    ctrl.selectedFileId = 'f1';

    var openedSettings = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(const AppSettings(), Brightness.dark),
        home: HomeScreen(
          controller: ctrl,
          onOpenSettings: () => openedSettings = true,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Gokapi'), findsOneWidget);
    expect(find.text('Search files'), findsOneWidget);
    expect(find.text('Recent files'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('gokapi-desktop-0.3.42.exe'), findsNWidgets(2));

    final searchRect = tester.getRect(find.byType(TextField));
    expect(searchRect.width, greaterThan(200));
    expect(searchRect.height, greaterThan(14));

    await tester.tap(find.byTooltip('Settings'));
    await tester.pump();
    expect(openedSettings, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(const AppSettings(), Brightness.dark),
        home: SettingsScreen(controller: ctrl, onBack: () {}),
      ),
    );
    await tester.pump();

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Theme color'), findsOneWidget);
    expect(find.text('Uploads'), findsOneWidget);
    expect(find.text('Copy upload link automatically'), findsOneWidget);
  });

  testWidgets('ExpressiveFileThumb renders image preview at 48x48 and WCAG AA badge contrast',
      (tester) async {
    // 1x1 valid PNG
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==',
    );
    const file = GokapiFile(
      id: 'f1',
      name: 'gokapi-desktop.exe',
      sizeBytes: 1024,
      size: '1.0 KB',
      contentType: 'application/octet-stream',
      uploadDate: 1797340000,
      expireAt: 1797940000,
      unlimitedTime: true,
      downloadsRemaining: 0,
      unlimitedDownloads: true,
      hotlinkId: '',
      encrypted: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(const AppSettings(), Brightness.dark),
        home: Scaffold(
          body: ExpressiveFileThumb(
            file: file,
            preview: FilePreview(kind: PreviewKind.image, bytes: pngBytes),
          ),
        ),
      ),
    );
    await tester.pump();

    final imgRect = tester.getRect(find.byType(Image));
    expect(imgRect.width, 48.0);
    expect(imgRect.height, 48.0);
    expect(find.text('EXE'), findsOneWidget);

    // Every category badge fill must meet WCAG AA (>= 4.5:1) against white text.
    for (final cat in FileCategory.values) {
      final ratio = _contrastRatio(Color(cat.accentValue), Colors.white);
      expect(
        ratio,
        greaterThanOrEqualTo(4.5),
        reason: '${cat.label} badge contrast $ratio < 4.5:1',
      );
    }
  });
}
