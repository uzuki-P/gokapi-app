import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'gokapi_client.dart';
import 'models.dart';
import 'pairing.dart';
import 'settings_store.dart';

/// Desktop background new-file notifier supporting 5-min polling and Instant ntfy JSON streams.
class DesktopNotifier {
  DesktopNotifier({
    required this.client,
    required this.store,
    this.onNewFiles,
  });

  final GokapiClient client;
  final SettingsStore store;
  final void Function(List<GokapiFile> fresh)? onNewFiles;

  Timer? _pollTimer;
  HttpClient? _ntfyClient;
  bool _running = false;
  bool _baselineRecorded = false;
  final Set<String> _seen = {};

  ServerCredentials? _creds;
  NotifyMode _mode = NotifyMode.off;
  String _ntfyUrl = '';

  Future<void> configure({
    required ServerCredentials? creds,
    required NotifyMode mode,
    required String ntfyUrl,
  }) async {
    stop();
    if (!(Platform.isLinux || Platform.isWindows)) return;
    if (creds == null || mode == NotifyMode.off) return;

    _creds = creds;
    _mode = mode;
    _ntfyUrl = ntfyUrl.trim();
    _running = true;

    final loaded = await store.loadSeenFiles();
    _seen
      ..clear()
      ..addAll(loaded);
    _baselineRecorded = _seen.isNotEmpty;

    final interval = mode == NotifyMode.instantNtfy
        ? const Duration(minutes: 15)
        : const Duration(minutes: 5);
    _pollTimer = Timer.periodic(interval, (_) => checkNow());
    unawaited(checkNow());

    if (mode == NotifyMode.instantNtfy && _ntfyUrl.isNotEmpty) {
      unawaited(_listenNtfy());
    }
  }

  void markSeen(String fileId) {
    if (_seen.add(fileId)) {
      unawaited(store.saveSeenFiles(_seen));
    }
  }

  Future<void> checkNow() async {
    final creds = _creds;
    if (!_running || creds == null) return;
    try {
      final files = await client.list(creds);
      final currentIds = files.map((f) => f.id).toSet();
      if (!_baselineRecorded) {
        _seen
          ..clear()
          ..addAll(currentIds);
        _baselineRecorded = true;
        await store.saveSeenFiles(_seen);
        return;
      }
      final fresh = files.where((f) => !_seen.contains(f.id)).toList();
      _seen
        ..clear()
        ..addAll(currentIds);
      await store.saveSeenFiles(_seen);

      if (fresh.isNotEmpty) {
        onNewFiles?.call(fresh);
        await _sendDesktopNotification(fresh);
      }
    } catch (_) {
      // Transient offline / tailnet error; next poll retries.
    }
  }

  Future<void> _listenNtfy() async {
    while (_running && _mode == NotifyMode.instantNtfy && _ntfyUrl.isNotEmpty) {
      HttpClient? http;
      try {
        final base = _ntfyUrl.replaceFirst(RegExp(r'/+$'), '');
        final uri = Uri.parse(base.endsWith('/json') ? base : '$base/json');
        http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
        _ntfyClient = http;
        final req = await http.getUrl(uri);
        final resp = await req.close();
        if (resp.statusCode == 200) {
          await for (final line
              in resp.transform(utf8.decoder).transform(const LineSplitter())) {
            if (!_running) break;
            if (line.trim().isEmpty) continue;
            try {
              final obj = jsonDecode(line);
              if (obj is Map && obj['event'] == 'message') {
                unawaited(checkNow());
              }
            } catch (_) {}
          }
        }
      } catch (_) {
        // Reconnect after backoff.
      } finally {
        http?.close(force: true);
        if (_ntfyClient == http) _ntfyClient = null;
      }
      if (!_running) break;
      await Future<void>.delayed(const Duration(seconds: 15));
    }
  }

  Future<void> _sendDesktopNotification(List<GokapiFile> fresh) async {
    final title = fresh.length == 1
        ? 'New file on Gokapi'
        : '${fresh.length} new files on Gokapi';
    final body = fresh.length == 1
        ? '${fresh.first.name} (${fresh.first.size})'
        : fresh.take(3).map((f) => f.name).join(', ');
    try {
      if (Platform.isLinux) {
        await Process.run('notify-send', ['-a', 'Gokapi', title, body]);
      } else if (Platform.isWindows) {
        final safeTitle = title.replaceAll("'", "''");
        final safeBody = body.replaceAll("'", "''");
        await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          "[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > \$null;"
              "\$t = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02);"
              "\$n = \$t.GetElementsByTagName('text');"
              "\$n.Item(0).AppendChild(\$t.CreateTextNode('$safeTitle')) > \$null;"
              "\$n.Item(1).AppendChild(\$t.CreateTextNode('$safeBody')) > \$null;"
              "[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('Gokapi').Show([Windows.UI.Notifications.ToastNotification]::new(\$t))",
        ]);
      }
    } catch (_) {}
  }

  void stop() {
    _running = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    _ntfyClient?.close(force: true);
    _ntfyClient = null;
  }
}
