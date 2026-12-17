import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gokapi_desktop/data/gokapi_client.dart';
import 'package:gokapi_desktop/data/models.dart';
import 'package:gokapi_desktop/data/pairing.dart';
import 'package:gokapi_desktop/data/preview_store.dart';
import 'package:gokapi_desktop/data/settings_store.dart';
import 'package:gokapi_desktop/data/single_instance.dart';

void main() {
  test(
    'large downloads bound progress updates and report final bytes',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const size = 16 * 1024 * 1024;
      server.listen((req) async {
        req.response.contentLength = size;
        final block = Uint8List(65536);
        for (var i = 0; i < size; i += block.length) {
          req.response.add(block);
          await req.response.flush();
        }
        await req.response.close();
      });
      final tmp = await Directory.systemTemp.createTemp('gokapi_progress_');
      addTearDown(() => tmp.delete(recursive: true));
      final client = GokapiClient();
      addTearDown(client.close);
      final updates = <int>[];
      final timer = Stopwatch()..start();
      await client.download(
        creds: ServerCredentials(
          serverUrl: 'http://127.0.0.1:${server.port}',
          apiKey: 'test-key',
        ),
        file: GokapiFile.fromJson({
          'Id': 'f1',
          'Name': 'large.bin',
          'SizeBytes': size,
        }),
        targetPath: '${tmp.path}/large.bin',
        onProgress: (copied, total) => updates.add(copied),
      );
      expect(updates.last, size);
      expect(
        updates.length,
        lessThanOrEqualTo(timer.elapsedMilliseconds ~/ 100 + 1),
      );
    },
  );

  test('normalizeServerUrl and thumbsUrl', () {
    expect(
      normalizeServerUrl('https://files.ts.example.com/'),
      'https://files.ts.example.com',
    );
    expect(
      thumbsUrl('https://files.ts.example.com'),
      'https://files-thumbs.ts.example.com',
    );
    expect(
      () => normalizeServerUrl('http://files.ts.example.com'),
      throwsA(isA<GokapiException>()),
    );
  });

  test('parsePairingLink validates payload and host match', () {
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({
          'v': 1,
          'name': 'pixel',
          'url': 'https://files.example.ts.net',
          'key': 'secret-api-key',
          'relay': 'https://relay.example.workers.dev',
          'relayId': 'dev-1',
          'relaySecret': 'rel-sec',
        })))
        .replaceAll('=', '');

    final parsed =
        parsePairingLink('https://files.example.ts.net/pair#$payload');
    expect(parsed.device, 'pixel');
    expect(parsed.credentials.serverUrl, 'https://files.example.ts.net');
    expect(parsed.credentials.apiKey, 'secret-api-key');
    expect(parsed.credentials.relay?.id, 'dev-1');
  });

  test('parseFilesJson sorts newest first and classifies extensions', () {
    final files = parseFilesJson(jsonEncode([
      {
        'Id': 'a1',
        'Name': 'app-release.apk',
        'SizeBytes': 1024,
        'ContentType': 'application/octet-stream',
        'UploadDate': 100,
        'UnlimitedTime': true,
        'UnlimitedDownloads': true,
      },
      {
        'Id': 'b2',
        'Name': 'installer.exe',
        'SizeBytes': 2048,
        'ContentType': 'application/octet-stream',
        'UploadDate': 200,
        'UnlimitedTime': true,
        'UnlimitedDownloads': true,
      },
    ]));
    expect(files.length, 2);
    expect(files.first.id, 'b2');
    expect(files.first.category, FileCategory.windows);
    expect(files.last.category, FileCategory.apk);
  });

  test('GokapiClient list, download, upload and PreviewStore cache/retain',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final chunks = <int>[];
    server.listen((req) async {
      if (req.uri.path == '/api/files/list') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode([
          {
            'Id': 'f1',
            'Name': 'photo.png',
            'SizeBytes': 5,
            'ContentType': 'image/png',
            'UploadDate': 1700000000,
            'UnlimitedTime': true,
            'UnlimitedDownloads': true,
          }
        ]));
      } else if (req.uri.path == '/api/files/download/f1') {
        req.response.add(utf8.encode('hello'));
      } else if (req.uri.path == '/api/info/config') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'MaxFilesize': 100, 'MaxChunksize': 10}));
      } else if (req.uri.path == '/api/chunk/add') {
        await for (final data in req) {
          chunks.addAll(data);
        }
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'Result': 'OK'}));
      } else if (req.uri.path == '/api/chunk/complete') {
        await req.drain<void>();
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'Result': 'OK',
          'FileInfo': {
            'Id': 'f2',
            'Name': 'note.txt',
            'SizeBytes': 4,
            'ContentType': 'text/plain',
            'UploadDate': 1700000001,
            'UnlimitedTime': true,
            'UnlimitedDownloads': true,
          },
        }));
      } else if (req.uri.path == '/api/thumbnail/f1') {
        req.response.headers.contentType = ContentType('image', 'webp');
        req.response.add(Uint8List.fromList([1, 2, 3, 4]));
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });

    final tmp = await Directory.systemTemp.createTemp('gokapi_fl_test_');
    final baseUrl = 'http://127.0.0.1:${server.port}';
    final creds = ServerCredentials(serverUrl: baseUrl, apiKey: 'test-key');
    final client = GokapiClient(thumbsBase: (_) => baseUrl);

    try {
      final list = await client.list(creds);
      expect(list.length, 1);
      expect(list.first.name, 'photo.png');

      final dlPath = '${tmp.path}/photo.png';
      await client.download(creds: creds, file: list.first, targetPath: dlPath);
      expect(await File(dlPath).readAsString(), 'hello');

      final upFile = File('${tmp.path}/note.txt');
      await upFile.writeAsString('test');
      final limits = await client.uploadLimits(creds);
      final uploaded = await client.upload(
        creds: creds,
        sourceFile: upFile,
        name: 'note.txt',
        options: const UploadOptions(),
        limits: limits,
      );
      expect(uploaded.id, 'f2');
      expect(chunks.isNotEmpty, isTrue);

      final store = PreviewStore(
        dir: Directory('${tmp.path}/previews'),
        client: client,
      );
      final p = await store.load(creds, list.first, PreviewSize.small);
      expect(p?.kind, PreviewKind.image);
      expect(store.cached('f1', PreviewSize.small)?.bytes, [1, 2, 3, 4]);
      await store.retain({});
      expect(store.cached('f1', PreviewSize.small), isNull);
    } finally {
      client.close();
      await server.close(force: true);
      await tmp.delete(recursive: true);
    }
  });

  test('SingleInstanceServer forwards file paths to primary instance', () async {
    final tmp = await Directory.systemTemp.createTemp('gokapi_si_test_');
    final received = Completer<List<String>>();
    final server = await SingleInstanceServer.start(
      configDir: tmp,
      onActivation: (paths) {
        if (!received.isCompleted) received.complete(paths);
      },
    );
    expect(server, isNotNull);
    try {
      final forwarded = await SingleInstanceServer.tryForwardToPrimary(
        configDir: tmp,
        filePaths: ['/tmp/example.txt'],
      );
      expect(forwarded, isTrue);
      expect(await received.future.timeout(const Duration(seconds: 2)), [
        '/tmp/example.txt',
      ]);
    } finally {
      await server?.close();
      await tmp.delete(recursive: true);
    }
  });

  test('SettingsStore imports legacy KMP .properties and ignores missing files',
      () async {
    final tmp = await Directory.systemTemp.createTemp('gokapi_kmp_compat_');
    try {
      final store = SettingsStore(tmp);
      // Missing files should silently return defaults / null.
      expect(await store.loadCredentials(), isNull);
      expect((await store.loadSettings()).themeMode, AppThemeMode.system);

      await File('${tmp.path}/settings.properties').writeAsString(
        '# KMP settings\n'
        'theme_mode=DARK\n'
        'color_source=USER\n'
        'user_seed=#1565C0\n'
        'upload_expiry=30\n'
        'upload_downloads=5\n'
        'notifications=INSTANT\n',
      );
      await File('${tmp.path}/credentials.properties').writeAsString(
        'server_url=https\\://files.example.ts.net\n'
        'api_key=my-key-123\n'
        'relay_url=https\\://relay.example.workers.dev\n'
        'relay_id=dev-1\n'
        'relay_secret=sec-1\n',
      );

      final settings = await store.loadSettings();
      expect(settings.themeMode, AppThemeMode.dark);
      expect(settings.colorSource, AppColorSource.custom);
      expect(settings.userSeedHex, '#1565C0');
      expect(settings.uploadExpiryDays, 30);
      expect(settings.uploadDownloads, 5);
      expect(settings.notifyMode, NotifyMode.instantNtfy);

      final creds = await store.loadCredentials();
      expect(creds, isNotNull);
      expect(creds!.serverUrl, 'https://files.example.ts.net');
      expect(creds.apiKey, 'my-key-123');
      expect(creds.relay?.url, 'https://relay.example.workers.dev');
      expect(creds.relay?.id, 'dev-1');
      expect(creds.relay?.secret, 'sec-1');
    } finally {
      await tmp.delete(recursive: true);
    }
  });
}
