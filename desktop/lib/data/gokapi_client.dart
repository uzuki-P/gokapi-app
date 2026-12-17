import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'models.dart';
import 'pairing.dart';

class GokapiClient {
  GokapiClient({
    DateTime Function()? now,
    String Function(String serverUrl)? thumbsBase,
  })  : _now = now ?? DateTime.now,
        _thumbsBase = thumbsBase ?? thumbsUrl,
        _http = HttpClient()..connectionTimeout = const Duration(seconds: 15),
        _directHttp = HttpClient()
          ..connectionTimeout = const Duration(seconds: 4);

  static const _relayHoldDuration = Duration(minutes: 2);
  static const _maxPreviewBytes = 4 * 1024 * 1024;
  static const _minChunkBytes = 5 * 1024 * 1024;

  final HttpClient _http;
  final HttpClient _directHttp;
  final DateTime Function() _now;
  final String Function(String serverUrl) _thumbsBase;
  final Map<String, DateTime> _relayUntil = {};

  void close() {
    _http.close(force: true);
    _directHttp.close(force: true);
  }

  bool _useRelay(String serverUrl) {
    final until = _relayUntil[serverUrl];
    return until != null && _now().isBefore(until);
  }

  void _holdRelay(String serverUrl) {
    _relayUntil[serverUrl] = _now().add(_relayHoldDuration);
  }

  Future<HttpClientResponse> _doRequest({
    required ServerCredentials creds,
    required String method,
    required String apiPath,
    Map<String, String>? headers,
    List<int>? bodyBytes,
    String? contentType,
    required String permission,
    RouteKind route = RouteKind.auto,
    Duration? timeout,
  }) async {
    final base = creds.serverUrl.replaceFirst(RegExp(r'/+$'), '');

    Future<HttpClientResponse> send(
      HttpClient client,
      String targetBase,
      RelayRoute? relay,
    ) async {
      final uri = Uri.parse('$targetBase/api/$apiPath');
      final req = await client.openUrl(method, uri);
      req.followRedirects = false;
      req.headers.set('apikey', creds.apiKey);
      if (contentType != null && contentType.isNotEmpty) {
        req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      }
      headers?.forEach((k, v) => req.headers.set(k, v));
      if (relay != null) {
        req.headers.set('X-Relay-Id', relay.id);
        req.headers.set('X-Relay-Secret', relay.secret);
      }
      if (bodyBytes != null) {
        req.contentLength = bodyBytes.length;
        req.add(bodyBytes);
      } else if (method == 'POST' || method == 'PUT') {
        req.contentLength = 0;
      }
      final fut = req.close();
      return timeout != null ? fut.timeout(timeout) : fut;
    }

    HttpClientResponse resp;
    var relayed = false;

    Future<HttpClientResponse> sendRelay() async {
      relayed = true;
      try {
        final relayBase = creds.relay!.url.replaceFirst(RegExp(r'/+$'), '');
        return await send(_http, relayBase, creds.relay);
      } catch (_) {
        throw const GokapiException(
          "Can't reach the files server or its relay. Check your internet connection.",
        );
      }
    }

    try {
      if (creds.relay == null || route == RouteKind.direct) {
        resp = await send(_http, base, null);
      } else if (route == RouteKind.relay ||
          (route == RouteKind.auto && _useRelay(base))) {
        resp = await sendRelay();
      } else {
        try {
          resp = await send(_directHttp, base, null);
        } catch (err) {
          if (_isUnreachable(err)) {
            _holdRelay(base);
            resp = await sendRelay();
          } else {
            rethrow;
          }
        }
      }
    } on GokapiException {
      rethrow;
    } catch (err) {
      throw _friendlyNetError(err);
    }

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final code = resp.statusCode;
      final relayErr =
          relayed ? (resp.headers.value('x-relay-error') ?? '') : '';
      await resp.drain<void>();
      switch (relayErr) {
        case 'unauthorized':
          throw const GokapiException(
            'The relay rejected this device. Pair it again on the server.',
          );
        case 'rate-limited':
          throw const GokapiException(
            'The relay is limiting requests from this device. Try again in a minute.',
          );
        case 'not-allowed':
          throw const GokapiException(
            "The relay doesn't allow this request. Update the relay on the server.",
          );
        case 'upstream-unreachable':
          throw const GokapiException(
            "The relay can't reach the files server. Check that the tunnel is running.",
          );
      }
      if (code == 401 || code == 403) {
        throw PermissionException(permission);
      }
      if (code == 404) {
        throw const GokapiException('The file was removed or expired.');
      }
      throw GokapiException('Server request failed with HTTP $code.');
    }

    return resp;
  }

  Future<String> _body({
    required ServerCredentials creds,
    required String method,
    required String apiPath,
    Map<String, String>? headers,
    List<int>? bodyBytes,
    String? contentType,
    required String permission,
    RouteKind route = RouteKind.auto,
  }) async {
    final resp = await _doRequest(
      creds: creds,
      method: method,
      apiPath: apiPath,
      headers: headers,
      bodyBytes: bodyBytes,
      contentType: contentType,
      permission: permission,
      route: route,
      timeout: const Duration(seconds: 60),
    );
    return resp.transform(utf8.decoder).join();
  }

  Future<String> _version(
    ServerCredentials creds, {
    RouteKind route = RouteKind.auto,
  }) async {
    final data = await _body(
      creds: creds,
      method: 'GET',
      apiPath: 'info/version',
      permission: 'VIEW',
      route: route,
    );
    final decoded = jsonDecode(data);
    if (decoded is Map<String, dynamic>) {
      final v = (decoded['Version'] ?? '').toString().trim();
      if (v.isNotEmpty) return v;
    } else if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
      final v = ((decoded.first as Map)['Version'] ?? '').toString().trim();
      if (v.isNotEmpty) return v;
    }
    throw const GokapiException('The server did not return a Gokapi version.');
  }

  Future<UploadLimits> uploadLimits(ServerCredentials creds) async {
    final data = await _body(
      creds: creds,
      method: 'GET',
      apiPath: 'info/config',
      permission: 'UPLOAD',
    );
    final decoded = jsonDecode(data);
    Map<String, dynamic>? info;
    if (decoded is Map<String, dynamic>) {
      info = decoded;
    } else if (decoded is List &&
        decoded.isNotEmpty &&
        decoded.first is Map<String, dynamic>) {
      info = decoded.first as Map<String, dynamic>;
    }
    if (info == null) {
      throw const GokapiException(
        'The server returned an unexpected config response.',
      );
    }
    final maxFileMb = (info['MaxFilesize'] as num?)?.toInt() ?? 0;
    final maxChunkMb = (info['MaxChunksize'] as num?)?.toInt() ?? 0;
    return UploadLimits(
      maxFileBytes: maxFileMb * 1024 * 1024,
      maxChunkBytes: maxChunkMb * 1024 * 1024,
    );
  }

  Future<ConnectionReport> testConnection(ServerCredentials creds) async {
    var canView = false;
    var canUpload = false;

    final viewFuture = () async {
      try {
        final data = await _body(
          creds: creds,
          method: 'GET',
          apiPath: 'files/list',
          permission: 'VIEW',
        );
        parseFilesJson(data);
        canView = true;
      } catch (_) {}
    }();

    final uploadFuture = () async {
      try {
        await uploadLimits(creds);
        canUpload = true;
      } catch (_) {}
    }();

    final ver = await _version(creds);
    await Future.wait([viewFuture, uploadFuture]);

    final base = creds.serverUrl.replaceFirst(RegExp(r'/+$'), '');
    final usedRoute = (creds.relay != null && _useRelay(base))
        ? RouteKind.relay
        : RouteKind.direct;

    var relayErr = '';
    if (creds.relay != null && usedRoute == RouteKind.direct) {
      try {
        await _version(creds, route: RouteKind.relay);
      } on PermissionException {
        relayErr = 'Gokapi rejected the API key on the relay.';
      } catch (e) {
        relayErr = e.toString();
      }
    }

    return ConnectionReport(
      version: ver,
      canViewFiles: canView,
      canUpload: canUpload,
      route: usedRoute,
      relayError: relayErr,
    );
  }

  Future<List<GokapiFile>> list(ServerCredentials creds) async {
    final data = await _body(
      creds: creds,
      method: 'GET',
      apiPath: 'files/list',
      permission: 'VIEW',
    );
    return parseFilesJson(data);
  }

  Future<void> delete(ServerCredentials creds, String id) async {
    final resp = await _doRequest(
      creds: creds,
      method: 'DELETE',
      apiPath: 'files/delete',
      headers: {'id': id},
      permission: 'DELETE',
      timeout: const Duration(seconds: 30),
    );
    await resp.drain<void>();
  }

  Future<void> download({
    required ServerCredentials creds,
    required GokapiFile file,
    required String targetPath,
    void Function(int copied, int total)? onProgress,
  }) async {
    if (file.encrypted) {
      throw const GokapiException(
        'This file needs client-side decryption. Open its link in a browser.',
      );
    }
    final target = File(targetPath);
    await target.parent.create(recursive: true);
    final partial = File('$targetPath.part');
    try {
      final resp = await _doRequest(
        creds: creds,
        method: 'GET',
        apiPath: 'files/download/${Uri.encodeComponent(file.id)}',
        permission: 'DOWNLOAD',
      );
      final total = resp.contentLength >= 0 ? resp.contentLength : file.sizeBytes;
      final sink = partial.openWrite();
      var copied = 0;
      final progressTimer = Stopwatch()..start();
      try {
        // Let disk writes apply backpressure to the network stream.
        await sink.addStream(resp.map((chunk) {
          copied += chunk.length;
          if (copied != total && progressTimer.elapsedMilliseconds >= 100) {
            progressTimer.reset();
            onProgress?.call(copied, total);
          }
          return chunk;
        }));
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (total >= 0 && copied != total) {
        throw const GokapiException('The download was incomplete. Try again.');
      }
      if (await target.exists()) {
        await target.delete();
      }
      await partial.rename(targetPath);
      onProgress?.call(copied, total);
    } finally {
      if (await partial.exists()) {
        try {
          await partial.delete();
        } catch (_) {}
      }
    }
  }

  Future<GokapiFile> upload({
    required ServerCredentials creds,
    required File sourceFile,
    required String name,
    String contentType = 'application/octet-stream',
    required UploadOptions options,
    required UploadLimits limits,
    void Function(int sent, int total)? onProgress,
  }) async {
    final size = await sourceFile.length();
    if (size < 0 || options.expiryDays < 0 || options.downloads < 0) {
      throw const GokapiException('Invalid upload options.');
    }
    if (limits.maxFileBytes > 0 && size > limits.maxFileBytes) {
      throw GokapiException('$name exceeds the server upload limit.');
    }
    if (limits.maxChunkBytes > 0 && limits.maxChunkBytes < _minChunkBytes) {
      throw const GokapiException(
        "The server chunk limit is below Gokapi's 5 MB minimum.",
      );
    }
    final ct = contentType.isEmpty ? 'application/octet-stream' : contentType;
    final uuid = _newUuid();

    final raf = await sourceFile.open();
    try {
      var offset = 0;
      while (true) {
        final remaining = size - offset;
        final chunkLen = remaining < _minChunkBytes ? remaining : _minChunkBytes;
        final buf = chunkLen > 0 ? await raf.read(chunkLen) : Uint8List(0);
        if (buf.length != chunkLen) {
          throw GokapiException('$name changed size while uploading.');
        }

        final boundary = '----GokapiFlutter${_newUuid().replaceAll('-', '')}';
        final multipart = _buildChunkMultipart(
          boundary: boundary,
          uuid: uuid,
          filesize: size,
          offset: offset,
          chunk: buf,
        );

        final respBody = await _body(
          creds: creds,
          method: 'POST',
          apiPath: 'chunk/add',
          bodyBytes: multipart,
          contentType: 'multipart/form-data; boundary=$boundary',
          permission: 'UPLOAD',
        );
        final decoded = jsonDecode(respBody);
        final ok = decoded is Map &&
            (decoded['result'] == 'OK' || decoded['Result'] == 'OK');
        if (!ok) {
          throw const GokapiException('The server rejected an upload chunk.');
        }

        offset += buf.length;
        onProgress?.call(offset, size);
        if (offset >= size) break;
      }
    } finally {
      await raf.close();
    }

    final completeBody = await _body(
      creds: creds,
      method: 'POST',
      apiPath: 'chunk/complete',
      headers: {
        'uuid': uuid,
        'filename': 'base64:${base64.encode(utf8.encode(name))}',
        'filesize': '$size',
        'contenttype': ct,
        'expiryDays': '${options.expiryDays}',
        'allowedDownloads': '${options.downloads}',
        'password': options.password,
        'nonblocking': 'false',
      },
      permission: 'UPLOAD',
    );
    final done = jsonDecode(completeBody);
    if (done is! Map<String, dynamic> ||
        done['Result'] != 'OK' ||
        done['FileInfo'] is! Map<String, dynamic>) {
      throw const GokapiException('The server could not finish the upload.');
    }
    return GokapiFile.fromJson(done['FileInfo'] as Map<String, dynamic>);
  }

  Future<FilePreview?> preview({
    required ServerCredentials creds,
    required GokapiFile file,
    required PreviewSize size,
  }) async {
    if (file.encrypted) return const FilePreview.none();
    final path =
        '/api/thumbnail/${Uri.encodeComponent(file.id)}?size=${size.code}';
    final base = _thumbsBase(creds.serverUrl);
    final serverBase = creds.serverUrl.replaceFirst(RegExp(r'/+$'), '');

    Future<HttpClientResponse> fetch(
      HttpClient client,
      String targetBase,
      RelayRoute? relay,
    ) async {
      final req = await client.getUrl(Uri.parse('$targetBase$path'));
      req.followRedirects = false;
      req.headers.set('apikey', creds.apiKey);
      if (relay != null) {
        req.headers.set('X-Relay-Id', relay.id);
        req.headers.set('X-Relay-Secret', relay.secret);
      }
      return req.close().timeout(const Duration(seconds: 20));
    }

    HttpClientResponse resp;
    try {
      if (creds.relay != null && (base.isEmpty || _useRelay(serverBase))) {
        final relayBase = creds.relay!.url.replaceFirst(RegExp(r'/+$'), '');
        resp = await fetch(_http, relayBase, creds.relay);
      } else if (base.isEmpty) {
        return null;
      } else {
        try {
          resp = await fetch(
            creds.relay != null ? _directHttp : _http,
            base,
            null,
          );
        } catch (err) {
          if (creds.relay != null && _isUnreachable(err)) {
            final relayBase = creds.relay!.url.replaceFirst(RegExp(r'/+$'), '');
            resp = await fetch(_http, relayBase, creds.relay);
          } else {
            return null;
          }
        }
      }
    } catch (_) {
      return null;
    }

    if (resp.statusCode == HttpStatus.noContent) {
      await resp.drain<void>();
      return const FilePreview.none();
    }
    if (resp.statusCode != HttpStatus.ok ||
        resp.contentLength > _maxPreviewBytes) {
      await resp.drain<void>();
      return null;
    }
    final ct = resp.headers.contentType?.mimeType ?? '';
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      builder.add(chunk);
      if (builder.length > _maxPreviewBytes) return null;
    }
    final bytes = builder.takeBytes();
    if (ct.startsWith('image/')) {
      return FilePreview(kind: PreviewKind.image, bytes: bytes);
    }
    if (ct.startsWith('text/')) {
      return FilePreview(
        kind: PreviewKind.text,
        text: utf8.decode(bytes, allowMalformed: true),
      );
    }
    return null;
  }

  static Uint8List _buildChunkMultipart({
    required String boundary,
    required String uuid,
    required int filesize,
    required int offset,
    required Uint8List chunk,
  }) {
    final bb = BytesBuilder(copy: false);
    void field(String name, String value) {
      bb.add(utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="$name"\r\n\r\n'
        '$value\r\n',
      ));
    }

    field('uuid', uuid);
    field('filesize', '$filesize');
    field('offset', '$offset');
    bb.add(utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; filename="chunk"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    ));
    bb.add(chunk);
    bb.add(utf8.encode('\r\n--$boundary--\r\n'));
    return bb.takeBytes();
  }

  static bool _isUnreachable(Object err) =>
      err is SocketException ||
      err is TimeoutException ||
      err is HandshakeException;

  static GokapiException _friendlyNetError(Object err) {
    if (err is TimeoutException) {
      return const GokapiException(
        'The server timed out. Check Tailscale and try again.',
      );
    }
    if (err is SocketException) {
      return const GokapiException(
        "Can't connect to the files host. Is Tailscale on and the server running?",
      );
    }
    return GokapiException(err.toString());
  }

  static final _rng = Random.secure();

  static String _newUuid() {
    final b = List<int>.generate(16, (_) => _rng.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String hex(int start, int end) => b
        .sublist(start, end)
        .map((v) => v.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }
}
