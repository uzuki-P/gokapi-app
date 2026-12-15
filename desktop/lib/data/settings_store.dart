import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'dpapi.dart';
import 'pairing.dart';

enum AppThemeMode { system, light, dark }

enum AppColorSource { defaultSeed, custom }

enum NotifyMode { off, poll5Min, instantNtfy }

class AppSettings {
  const AppSettings({
    this.themeMode = AppThemeMode.system,
    this.colorSource = AppColorSource.defaultSeed,
    this.userSeedHex = '#00838F',
    this.uploadExpiryDays = 7,
    this.uploadDownloads = 0,
    this.autoCopyLink = false,
    this.hapticsEnabled = true,
    this.notifyMode = NotifyMode.poll5Min,
    this.ntfyUrl = '',
  });

  final AppThemeMode themeMode;
  final AppColorSource colorSource;
  final String userSeedHex;
  final int uploadExpiryDays;
  final int uploadDownloads;
  final bool autoCopyLink;
  final bool hapticsEnabled;
  final NotifyMode notifyMode;
  final String ntfyUrl;

  AppSettings copyWith({
    AppThemeMode? themeMode,
    AppColorSource? colorSource,
    String? userSeedHex,
    int? uploadExpiryDays,
    int? uploadDownloads,
    bool? autoCopyLink,
    bool? hapticsEnabled,
    NotifyMode? notifyMode,
    String? ntfyUrl,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        colorSource: colorSource ?? this.colorSource,
        userSeedHex: userSeedHex ?? this.userSeedHex,
        uploadExpiryDays: uploadExpiryDays ?? this.uploadExpiryDays,
        uploadDownloads: uploadDownloads ?? this.uploadDownloads,
        autoCopyLink: autoCopyLink ?? this.autoCopyLink,
        hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
        notifyMode: notifyMode ?? this.notifyMode,
        ntfyUrl: ntfyUrl ?? this.ntfyUrl,
      );

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode.name,
        'colorSource': colorSource.name,
        'userSeedHex': userSeedHex,
        'uploadExpiryDays': uploadExpiryDays,
        'uploadDownloads': uploadDownloads,
        'autoCopyLink': autoCopyLink,
        'hapticsEnabled': hapticsEnabled,
        'notifyMode': notifyMode.name,
        'ntfyUrl': ntfyUrl,
      };

  static AppSettings fromJson(Map<String, dynamic> map) {
    AppThemeMode parseTheme(dynamic v) => AppThemeMode.values.firstWhere(
          (e) => e.name == v,
          orElse: () => AppThemeMode.system,
        );
    AppColorSource parseColor(dynamic v) => AppColorSource.values.firstWhere(
          (e) => e.name == v,
          orElse: () => AppColorSource.defaultSeed,
        );
    NotifyMode parseNotify(dynamic v) => NotifyMode.values.firstWhere(
          (e) => e.name == v,
          orElse: () => NotifyMode.poll5Min,
        );
    final seed = (map['userSeedHex'] ?? '#00838F').toString();
    final expiry = (map['uploadExpiryDays'] as num?)?.toInt() ?? 7;
    final downloads = (map['uploadDownloads'] as num?)?.toInt() ?? 0;
    return AppSettings(
      themeMode: parseTheme(map['themeMode']),
      colorSource: parseColor(map['colorSource']),
      userSeedHex: seed.isEmpty ? '#00838F' : seed,
      uploadExpiryDays: expiry < 0 ? 7 : expiry,
      uploadDownloads: downloads < 0 ? 0 : downloads,
      autoCopyLink: map['autoCopyLink'] == true,
      hapticsEnabled: map['hapticsEnabled'] != false,
      notifyMode: parseNotify(map['notifyMode']),
      ntfyUrl: (map['ntfyUrl'] ?? '').toString().trim(),
    );
  }
}

class SettingsStore {
  SettingsStore(this.dir);

  final Directory dir;

  File get _settingsFile =>
      File('${dir.path}${Platform.pathSeparator}settings.json');
  File get _legacySettingsFile =>
      File('${dir.path}${Platform.pathSeparator}settings.properties');
  File get _credsFile =>
      File('${dir.path}${Platform.pathSeparator}credentials.json');
  File get _dpapiCredsFile =>
      File('${dir.path}${Platform.pathSeparator}credentials.dpapi');
  File get _legacyCredsFile =>
      File('${dir.path}${Platform.pathSeparator}credentials.properties');
  File get _seenFile =>
      File('${dir.path}${Platform.pathSeparator}seen_files.json');

  Future<AppSettings> loadSettings() async {
    try {
      if (await _settingsFile.exists()) {
        final decoded = jsonDecode(await _settingsFile.readAsString());
        if (decoded is Map<String, dynamic>) {
          return AppSettings.fromJson(decoded);
        }
      }
    } catch (_) {}
    try {
      if (await _legacySettingsFile.exists()) {
        final props = parseJavaProperties(await _legacySettingsFile.readAsString());
        final imported = _settingsFromLegacyProps(props);
        await saveSettings(imported);
        return imported;
      }
    } catch (_) {}
    return const AppSettings();
  }

  Future<void> saveSettings(AppSettings settings) async {
    await dir.create(recursive: true);
    await _writeAtomic(
      _settingsFile,
      const JsonEncoder.withIndent('  ').convert(settings.toJson()),
    );
  }

  Future<ServerCredentials?> loadCredentials() async {
    if (Platform.isWindows && await _dpapiCredsFile.exists()) {
      try {
        final encrypted = await _dpapiCredsFile.readAsBytes();
        final plain = WindowsDpapi.unprotect(encrypted);
        if (plain != null) {
          final decoded = jsonDecode(utf8.decode(plain));
          return ServerCredentials.fromJson(decoded);
        }
      } catch (_) {}
    }
    try {
      if (await _credsFile.exists()) {
        final decoded = jsonDecode(await _credsFile.readAsString());
        final creds = ServerCredentials.fromJson(decoded);
        if (creds != null && Platform.isWindows) {
          await saveCredentials(creds);
        }
        return creds;
      }
    } catch (_) {}
    try {
      if (await _legacyCredsFile.exists()) {
        final props = parseJavaProperties(await _legacyCredsFile.readAsString());
        final creds = _credsFromLegacyProps(props);
        if (creds != null) {
          await saveCredentials(creds);
          return creds;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> saveCredentials(ServerCredentials creds) async {
    await dir.create(recursive: true);
    final payload = jsonEncode(creds.toJson());
    if (Platform.isWindows) {
      final encrypted = WindowsDpapi.protect(
        Uint8List.fromList(utf8.encode(payload)),
      );
      if (encrypted != null) {
        await _writeAtomicBytes(_dpapiCredsFile, encrypted);
        if (await _credsFile.exists()) {
          await _credsFile.delete();
        }
        return;
      }
    }
    await _writeAtomic(_credsFile, payload);
    if (Platform.isLinux) {
      try {
        await Process.run('chmod', ['600', _credsFile.path]);
      } catch (_) {}
    }
  }

  Future<void> clearCredentials() async {
    if (await _credsFile.exists()) {
      await _credsFile.delete();
    }
    if (await _dpapiCredsFile.exists()) {
      await _dpapiCredsFile.delete();
    }
  }

  Future<Set<String>> loadSeenFiles() async {
    try {
      if (!await _seenFile.exists()) return {};
      final decoded = jsonDecode(await _seenFile.readAsString());
      if (decoded is List) {
        return decoded.map((e) => e.toString()).toSet();
      }
    } catch (_) {}
    return {};
  }

  Future<void> saveSeenFiles(Set<String> ids) async {
    await dir.create(recursive: true);
    await _writeAtomic(_seenFile, jsonEncode(ids.toList()));
  }

  static Future<void> _writeAtomic(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
  }

  static Future<void> _writeAtomicBytes(File target, Uint8List bytes) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
  }

  static AppSettings _settingsFromLegacyProps(Map<String, String> props) {
    AppThemeMode theme = AppThemeMode.system;
    switch (props['theme_mode']?.toUpperCase()) {
      case 'LIGHT':
        theme = AppThemeMode.light;
      case 'DARK':
        theme = AppThemeMode.dark;
    }
    final colorSource = props['color_source']?.toUpperCase() == 'USER'
        ? AppColorSource.custom
        : AppColorSource.defaultSeed;
    final rawSeed = props['user_seed'] ?? '';
    final seed = RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(rawSeed)
        ? rawSeed
        : '#00838F';
    final expiry = int.tryParse(props['upload_expiry'] ?? '') ?? 7;
    final downloads = int.tryParse(props['upload_downloads'] ?? '') ?? 0;
    NotifyMode notify = NotifyMode.poll5Min;
    switch (props['notifications']?.toUpperCase()) {
      case 'OFF':
        notify = NotifyMode.off;
      case 'INSTANT':
        notify = NotifyMode.instantNtfy;
      case 'POLL':
        notify = NotifyMode.poll5Min;
    }
    return AppSettings(
      themeMode: theme,
      colorSource: colorSource,
      userSeedHex: seed,
      uploadExpiryDays: expiry < 0 ? 7 : expiry,
      uploadDownloads: downloads < 0 ? 0 : downloads,
      autoCopyLink: props['auto_copy_link']?.toLowerCase() == 'true',
      notifyMode: notify,
    );
  }

  static ServerCredentials? _credsFromLegacyProps(Map<String, String> props) {
    final serverUrl = (props['server_url'] ?? '').trim();
    final apiKey = _decryptLegacyValue(props['api_key'] ?? '').trim();
    if (serverUrl.isEmpty || apiKey.isEmpty) return null;

    RelayRoute? relay;
    final relayUrl = (props['relay_url'] ?? '').trim();
    if (relayUrl.isNotEmpty) {
      final relayId = _decryptLegacyValue(props['relay_id'] ?? '').trim();
      final relaySecret =
          _decryptLegacyValue(props['relay_secret'] ?? '').trim();
      if (relayId.isNotEmpty && relaySecret.isNotEmpty) {
        relay = RelayRoute(url: relayUrl, id: relayId, secret: relaySecret);
      }
    }
    return ServerCredentials(
      serverUrl: serverUrl,
      apiKey: apiKey,
      relay: relay,
    );
  }

  static String _decryptLegacyValue(String value) {
    if (!value.startsWith('dpapi:')) return value;
    if (!Platform.isWindows) return '';
    try {
      final raw = base64.decode(value.substring('dpapi:'.length));
      final plain = WindowsDpapi.unprotect(raw);
      return plain == null ? '' : utf8.decode(plain);
    } catch (_) {
      return '';
    }
  }
}

/// Parses a Java `.properties` file (handling escaped `\:`, `\=`, `\\`, `\uXXXX`).
Map<String, String> parseJavaProperties(String content) {
  final result = <String, String>{};
  for (final rawLine in const LineSplitter().convert(content)) {
    final line = rawLine.trimLeft();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!')) {
      continue;
    }
    var sep = -1;
    var escaped = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (ch == r'\') {
        escaped = true;
        continue;
      }
      if (ch == '=' || ch == ':') {
        sep = i;
        break;
      }
    }
    if (sep <= 0) continue;
    final key = _unescapeProperties(line.substring(0, sep).trim());
    final value = _unescapeProperties(line.substring(sep + 1).trimLeft());
    if (key.isNotEmpty) {
      result[key] = value;
    }
  }
  return result;
}

String _unescapeProperties(String input) {
  final sb = StringBuffer();
  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (ch == r'\' && i + 1 < input.length) {
      final next = input[++i];
      switch (next) {
        case 'n':
          sb.write('\n');
        case 'r':
          sb.write('\r');
        case 't':
          sb.write('\t');
        case 'u':
          if (i + 4 < input.length) {
            final code = int.tryParse(input.substring(i + 1, i + 5), radix: 16);
            if (code != null) {
              sb.writeCharCode(code);
              i += 4;
              continue;
            }
          }
          sb.write('u');
        default:
          sb.write(next);
      }
    } else {
      sb.write(ch);
    }
  }
  return sb.toString();
}
