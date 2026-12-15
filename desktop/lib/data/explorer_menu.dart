import 'dart:io';

/// Manages the Windows Explorer classic right-click menu entry
/// `HKCU\Software\Classes\*\shell\GokapiUpload` without requiring admin rights.
class ExplorerMenu {
  static const _regKey = r'HKCU\Software\Classes\*\shell\GokapiUpload';
  static const _cmdKey = r'HKCU\Software\Classes\*\shell\GokapiUpload\command';

  static Future<bool> isEnabled() async {
    if (!Platform.isWindows) return false;
    try {
      final res = await Process.run('reg', ['query', _regKey]);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setEnabled(bool enabled) async {
    if (!Platform.isWindows) return;
    if (!enabled) {
      await Process.run('reg', ['delete', _regKey, '/f']);
      return;
    }
    final exe = Platform.resolvedExecutable;
    final r1 = await Process.run('reg', [
      'add',
      _regKey,
      '/ve',
      '/t',
      'REG_SZ',
      '/d',
      'Upload to Gokapi',
      '/f',
    ]);
    if (r1.exitCode != 0) {
      throw ProcessException('reg', [], r1.stderr.toString(), r1.exitCode);
    }
    await Process.run('reg', [
      'add',
      _regKey,
      '/v',
      'Icon',
      '/t',
      'REG_SZ',
      '/d',
      '"$exe",0',
      '/f',
    ]);
    final r2 = await Process.run('reg', [
      'add',
      _cmdKey,
      '/ve',
      '/t',
      'REG_SZ',
      '/d',
      '"$exe" "%1"',
      '/f',
    ]);
    if (r2.exitCode != 0) {
      throw ProcessException('reg', [], r2.stderr.toString(), r2.exitCode);
    }
  }
}
