import 'dart:io';

import 'gokapi_client.dart';
import 'models.dart';
import 'pairing.dart';

class PreviewStore {
  PreviewStore({
    required this.dir,
    required this.client,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const _noneTtl = Duration(hours: 24);

  final Directory dir;
  final GokapiClient client;
  final DateTime Function() _now;
  final Map<String, Future<FilePreview?>> _inFlight = {};

  static String _safeId(String id) {
    final sb = StringBuffer();
    for (var i = 0; i < id.length && sb.length < 64; i++) {
      final c = id.codeUnitAt(i);
      final ok = (c >= 97 && c <= 122) ||
          (c >= 65 && c <= 90) ||
          (c >= 48 && c <= 57) ||
          c == 45 ||
          c == 95;
      if (ok) sb.writeCharCode(c);
    }
    return sb.toString();
  }

  String _basePath(String id, PreviewSize size) =>
      '${dir.path}${Platform.pathSeparator}${_safeId(id)}-${size.code}';

  FilePreview? cached(String id, PreviewSize size) {
    final base = _basePath(id, size);
    final webp = File('$base.webp');
    if (webp.existsSync()) {
      try {
        return FilePreview(
          kind: PreviewKind.image,
          bytes: webp.readAsBytesSync(),
        );
      } catch (_) {}
    }
    final txt = File('$base.txt');
    if (txt.existsSync()) {
      try {
        return FilePreview(
          kind: PreviewKind.text,
          text: txt.readAsStringSync(),
        );
      } catch (_) {}
    }
    final none = File('$base.none');
    if (none.existsSync()) {
      try {
        final age = _now().difference(none.lastModifiedSync());
        if (age < _noneTtl) return const FilePreview.none();
        none.deleteSync();
      } catch (_) {}
    }
    return null;
  }

  Future<void> _write(String id, PreviewSize size, FilePreview preview) async {
    await dir.create(recursive: true);
    final base = _basePath(id, size);
    late final String target;
    late final List<int> data;
    switch (preview.kind) {
      case PreviewKind.image:
        target = '$base.webp';
        data = preview.bytes ?? const [];
      case PreviewKind.text:
        target = '$base.txt';
        data = preview.text.codeUnits;
      case PreviewKind.none:
        target = '$base.none';
        data = const [];
    }
    final part = File('$target.part');
    try {
      await part.writeAsBytes(data, flush: true);
      final dest = File(target);
      if (await dest.exists()) await dest.delete();
      await part.rename(target);
    } catch (_) {
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
    }
  }

  Future<FilePreview?> load(
    ServerCredentials creds,
    GokapiFile file,
    PreviewSize size,
  ) {
    final hit = cached(file.id, size);
    if (hit != null) return Future.value(hit);
    final key = '${file.id}-${size.code}';
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final fut = () async {
      try {
        final fetched = await client.preview(
          creds: creds,
          file: file,
          size: size,
        );
        if (fetched != null) {
          await _write(file.id, size, fetched);
        }
        return fetched;
      } finally {
        _inFlight.remove(key);
      }
    }();
    _inFlight[key] = fut;
    return fut;
  }

  Future<void> retain(Set<String> ids) async {
    if (!await dir.exists()) return;
    final keep = ids.map(_safeId).toSet();
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      var name = entity.uri.pathSegments.last;
      final dot = name.lastIndexOf('.');
      if (dot > 0) name = name.substring(0, dot);
      final dash = name.lastIndexOf('-');
      if (dash > 0) name = name.substring(0, dash);
      if (!keep.contains(name)) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }
}
