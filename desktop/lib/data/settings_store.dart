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
    this.hapticsEnabled = true,
    this.notifyMode = NotifyMode.poll5Min,
    this.ntfyUrl = '',
  });

  final AppThemeMode themeMode;
  final AppColorSource colorSource;
  final String userSeedHex;
  final int uploadExpiryDays;
  final int uploadDownloads;
  final bool hapticsEnabled;
  final NotifyMode notifyMode;
  final String ntfyUrl;

  AppSettings copyWith({
    AppThemeMode? themeMode,
    AppColorSource? colorSource,
    String? userSeedHex,
    int? uploadExpiryDays,
    int? uploadDownloads,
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
  File get _credsFile =>
      File('${dir.path}${Platform.pathSeparator}credentials.json');
  File get _dpapiCredsFile =>
      File('${dir.path}${Platform.pathSeparator}credentials.dpapi');
  File get _seenFile =>
      File('${dir.path}${Platform.pathSeparator}seen_files.json');

  Future<AppSettings> loadSettings() async {
    try {
      if (!await _settingsFile.exists()) return const AppSettings();
      final decoded = jsonDecode(await _settingsFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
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
      if (!await _credsFile.exists()) return null;
      final decoded = jsonDecode(await _credsFile.readAsString());
      final creds = ServerCredentials.fromJson(decoded);
      if (creds != null && Platform.isWindows) {
        await saveCredentials(creds);
      }
      return creds;
    } catch (_) {
      return null;
    }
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
}
