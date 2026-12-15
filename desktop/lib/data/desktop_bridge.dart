import 'package:flutter/services.dart';

/// Platform channel bridge to native Linux (GTK3) and Windows (Win32) runners
/// for bringing the window to front, drag-and-drop upload into the window,
/// and dragging files/links out to other applications.
class DesktopBridge {
  static const _channel = MethodChannel('gokapi/desktop');

  static void init({required void Function(List<String> paths) onFilesDropped}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onFilesDropped') {
        final raw = call.arguments;
        if (raw is List) {
          final paths = raw.map((e) => e.toString()).where((p) => p.isNotEmpty).toList();
          if (paths.isNotEmpty) {
            onFilesDropped(paths);
          }
        }
      }
      return null;
    });
  }

  static Future<void> showWindow() async {
    try {
      await _channel.invokeMethod<void>('showWindow');
    } catch (_) {}
  }

  static Future<void> setDarkTitleBar(bool dark) async {
    try {
      await _channel.invokeMethod<void>('setDarkTitleBar', dark);
    } catch (_) {}
  }

  static Future<void> startDragOut({
    List<String> filePaths = const [],
    String? textFallback,
  }) async {
    try {
      await _channel.invokeMethod<void>('startDragOut', {
        'paths': filePaths,
        if (textFallback != null) 'text': textFallback,
      });
    } catch (_) {}
  }
}
