import 'dart:convert';
import 'dart:typed_data';

enum FileCategory {
  all('All', 0xFF00838F),
  apk('APK', 0xFF2E7D32),
  windows('Windows', 0xFF1565C0),
  linux('Linux', 0xFFEF6C00),
  images('Images', 0xFFAD1457),
  media('Media', 0xFF6A1B9A),
  archives('Archives', 0xFF4E342E),
  documents('Documents', 0xFF37474F);

  const FileCategory(this.label, this.accentValue);
  final String label;
  final int accentValue;
}

class GokapiFile {
  const GokapiFile({
    required this.id,
    required this.name,
    required this.sizeBytes,
    required this.size,
    required this.contentType,
    required this.uploadDate,
    required this.expireAt,
    required this.unlimitedTime,
    required this.downloadsRemaining,
    required this.unlimitedDownloads,
    required this.hotlinkId,
    required this.encrypted,
  });

  final String id;
  final String name;
  final int sizeBytes;
  final String size;
  final String contentType;
  final int uploadDate;
  final int expireAt;
  final bool unlimitedTime;
  final int downloadsRemaining;
  final bool unlimitedDownloads;
  final String hotlinkId;
  final bool encrypted;

  static const _imageExts = {
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'avif',
  };
  static const _videoExts = {
    'mp4', 'm4v', 'mov', 'mkv', 'webm', 'avi', '3gp',
  };
  static const _audioExts = {
    'mp3', 'm4a', 'aac', 'flac', 'ogg', 'opus', 'wav',
  };
  static const _windowsExts = {'exe', 'msi', 'msix'};
  static const _linuxExts = {'appimage', 'deb', 'rpm', 'flatpak', 'sh'};
  static const _archiveExts = {
    'zip', '7z', 'rar', 'tar', 'gz', 'tgz', 'xz', 'zst', 'bz2',
  };

  String get extension {
    final idx = name.lastIndexOf('.');
    if (idx < 0 || idx == name.length - 1) return '';
    return name.substring(idx + 1).toLowerCase();
  }

  String get extensionLabel {
    var ext = extension;
    if (ext.isEmpty || ext.length > 8 || ext.contains('/')) return '';
    if (ext == 'appimage') return 'AppImg';
    if (ext.length > 4) ext = ext.substring(0, 4);
    return ext.toUpperCase();
  }

  bool get isApk =>
      extension == 'apk' ||
      contentType == 'application/vnd.android.package-archive';

  bool get isImage =>
      contentType.startsWith('image/') || _imageExts.contains(extension);

  bool get isVideo =>
      contentType.startsWith('video/') || _videoExts.contains(extension);

  bool get isAudio =>
      contentType.startsWith('audio/') || _audioExts.contains(extension);

  bool get isWindows => _windowsExts.contains(extension);

  bool get isLinux => _linuxExts.contains(extension);

  bool get isArchive =>
      contentType == 'application/zip' || _archiveExts.contains(extension);

  FileCategory get category {
    if (isApk) return FileCategory.apk;
    if (isWindows) return FileCategory.windows;
    if (isLinux) return FileCategory.linux;
    if (isImage) return FileCategory.images;
    if (isVideo || isAudio) return FileCategory.media;
    if (isArchive) return FileCategory.archives;
    return FileCategory.documents;
  }

  String expiry([DateTime? now]) {
    if (unlimitedTime) return 'Unlimited time';
    final sec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    if (expireAt <= sec) return 'Expired';
    final diff = expireAt - sec;
    if (diff < 86400) {
      final h = (diff / 3600).ceil();
      return 'Expires in $h h';
    }
    final d = (diff / 86400).ceil();
    return 'Expires in $d d';
  }

  String age([DateTime? now]) {
    final sec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    var diff = sec - uploadDate;
    if (diff < 0) diff = 0;
    if (diff < 60) return 'Just now';
    if (diff < 3600) return '${diff ~/ 60} min ago';
    if (diff < 86400) return '${diff ~/ 3600} h ago';
    return '${diff ~/ 86400} d ago';
  }

  String get downloadsLabel {
    if (unlimitedDownloads) return 'Unlimited downloads';
    if (downloadsRemaining == 1) return '1 download left';
    return '$downloadsRemaining downloads left';
  }

  String link(String serverUrl, {bool imageHotlink = false}) {
    final base = serverUrl.replaceFirst(RegExp(r'/+$'), '');
    if (imageHotlink && isImage && hotlinkId.trim().isNotEmpty) {
      return '$base/h/${Uri.encodeComponent(hotlinkId)}';
    }
    return '$base/d?id=${Uri.encodeComponent(id)}';
  }

  static final _validIdRe = RegExp(r'^[A-Za-z0-9_-]+$');

  static GokapiFile fromJson(Map<String, dynamic> map) {
    final id = (map['Id'] ?? '').toString();
    if (!_validIdRe.hasMatch(id)) {
      throw const FormatException('The server returned an invalid file ID.');
    }
    final rawName = (map['Name'] ?? '').toString();
    final name = rawName.isEmpty ? 'file' : rawName;
    final sizeBytes = _asInt(map['SizeBytes']);
    final rawSize = (map['Size'] ?? '').toString();
    final size = rawSize.isEmpty ? formatBytes(sizeBytes) : rawSize;
    final rawCt = (map['ContentType'] ?? '').toString().trim();
    final ct = rawCt.isEmpty ? 'application/octet-stream' : rawCt;
    return GokapiFile(
      id: id,
      name: name,
      sizeBytes: sizeBytes,
      size: size,
      contentType: ct,
      uploadDate: _asInt(map['UploadDate']),
      expireAt: _asInt(map['ExpireAt']),
      unlimitedTime: map['UnlimitedTime'] == true,
      downloadsRemaining: _asInt(map['DownloadsRemaining']),
      unlimitedDownloads: map['UnlimitedDownloads'] == true,
      hotlinkId: (map['HotlinkId'] ?? '').toString(),
      encrypted: map['RequiresClientSideDecryption'] == true ||
          map['IsEndToEndEncrypted'] == true,
    );
  }

  static int _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }
}

GokapiFile parseFileJson(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Unexpected file response.');
  }
  return GokapiFile.fromJson(decoded);
}

List<GokapiFile> parseFilesJson(String body) {
  final trimmed = body.trim();
  if (trimmed.isEmpty || trimmed == 'null') return const [];
  final decoded = jsonDecode(trimmed);
  if (decoded is! List) {
    throw const FormatException('Unexpected file list response.');
  }
  final out = <GokapiFile>[];
  for (final item in decoded) {
    if (item is Map<String, dynamic>) {
      out.add(GokapiFile.fromJson(item));
    }
  }
  out.sort((a, b) => b.uploadDate.compareTo(a.uploadDate));
  return out;
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024.0).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024.0 * 1024.0)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024.0 * 1024.0 * 1024.0)).toStringAsFixed(1)} GB';
}

String safeFilename(String name) {
  var cleaned = name
      .trim()
      .replaceAll('/', '_')
      .replaceAll('\\', '_')
      .replaceAll('\x00', '');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'file';
  }
  return cleaned;
}

enum RouteKind { auto, direct, relay }

class ConnectionReport {
  const ConnectionReport({
    required this.version,
    required this.canViewFiles,
    required this.canUpload,
    required this.route,
    this.relayError = '',
  });

  final String version;
  final bool canViewFiles;
  final bool canUpload;
  final RouteKind route;
  final String relayError;
}

class PermissionException implements Exception {
  const PermissionException(this.permission);
  final String permission;

  @override
  String toString() =>
      'Access denied. Check the API key and its $permission permission.';
}

class GokapiException implements Exception {
  const GokapiException(this.message);
  final String message;

  @override
  String toString() => message;
}

class UploadOptions {
  const UploadOptions({
    this.expiryDays = 7,
    this.downloads = 0,
    this.password = '',
  });

  final int expiryDays;
  final int downloads;
  final String password;
}

class UploadLimits {
  const UploadLimits({
    this.maxFileBytes = 0,
    this.maxChunkBytes = 0,
  });

  final int maxFileBytes;
  final int maxChunkBytes;
}

enum PreviewSize {
  small('s'),
  large('l');

  const PreviewSize(this.code);
  final String code;
}

enum PreviewKind { none, image, text }

class FilePreview {
  const FilePreview({
    required this.kind,
    this.bytes,
    this.text = '',
  });

  const FilePreview.none()
      : kind = PreviewKind.none,
        bytes = null,
        text = '';

  final PreviewKind kind;
  final Uint8List? bytes;
  final String text;
}
