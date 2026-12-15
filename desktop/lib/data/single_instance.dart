import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Single-instance loopback IPC so secondary launches (including Windows Explorer
/// right-click "Upload to Gokapi") forward file paths to the running app.
class SingleInstanceServer {
  SingleInstanceServer._(this._server, this._lockFile, this._token);

  final ServerSocket _server;
  final File _lockFile;
  final String _token;

  static File _lockFileFor(Directory configDir) =>
      File('${configDir.path}${Platform.pathSeparator}instance.lock');

  /// Extracts non-flag file paths passed on the CLI.
  static List<String> extractFileArgs(List<String> args) {
    final paths = <String>[];
    for (final a in args) {
      if (a.startsWith('--') || a.trim().isEmpty) continue;
      if (File(a).existsSync()) {
        paths.add(File(a).absolute.path);
      }
    }
    return paths;
  }

  /// Tries to hand off [filePaths] and a show-window request to an already running instance.
  /// Returns true if an existing primary instance acknowledged the message.
  static Future<bool> tryForwardToPrimary({
    required Directory configDir,
    required List<String> filePaths,
  }) async {
    final lockFile = _lockFileFor(configDir);
    if (!await lockFile.exists()) return false;
    try {
      final raw = jsonDecode(await lockFile.readAsString());
      if (raw is! Map<String, dynamic>) return false;
      final port = raw['port'] as int?;
      final token = raw['token'] as String?;
      if (port == null || token == null || port <= 0) return false;

      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 600),
      );
      try {
        final payload = jsonEncode({
          'token': token,
          'paths': filePaths,
        });
        socket.writeln(payload);
        await socket.flush();
        final reply = await utf8.decoder
            .bind(socket)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(milliseconds: 800));
        return reply.trim() == 'OK';
      } finally {
        socket.destroy();
      }
    } catch (_) {
      return false;
    }
  }

  /// Starts the primary instance loopback server and writes `instance.lock`.
  static Future<SingleInstanceServer?> start({
    required Directory configDir,
    required void Function(List<String> filePaths) onActivation,
  }) async {
    try {
      await configDir.create(recursive: true);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final token = _randomToken();
      final lockFile = _lockFileFor(configDir);
      await lockFile.writeAsString(
        jsonEncode({'port': server.port, 'token': token}),
        flush: true,
      );
      if (Platform.isLinux) {
        try {
          await Process.run('chmod', ['600', lockFile.path]);
        } catch (_) {}
      }

      final instance = SingleInstanceServer._(server, lockFile, token);
      server.listen((socket) {
        unawaited(instance._handleClient(socket, onActivation));
      });
      return instance;
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleClient(
    Socket socket,
    void Function(List<String> filePaths) onActivation,
  ) async {
    try {
      final line = await utf8.decoder
          .bind(socket)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 2));
      final decoded = jsonDecode(line);
      if (decoded is Map<String, dynamic> && decoded['token'] == _token) {
        final paths = (decoded['paths'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .where((p) => p.isNotEmpty)
            .toList();
        socket.writeln('OK');
        await socket.flush();
        onActivation(paths);
      }
    } catch (_) {
    } finally {
      socket.destroy();
    }
  }

  Future<void> close() async {
    await _server.close();
    try {
      if (await _lockFile.exists()) {
        await _lockFile.delete();
      }
    } catch (_) {}
  }

  static String _randomToken() {
    final rng = Random.secure();
    return List.generate(
      24,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}
