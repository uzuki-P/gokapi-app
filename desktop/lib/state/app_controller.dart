import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../data/gokapi_client.dart';
import '../data/models.dart';
import '../data/notifier.dart';
import '../data/pairing.dart';
import '../data/preview_store.dart';
import '../data/settings_store.dart';

class TransferProgress {
  const TransferProgress({
    required this.label,
    required this.doneBytes,
    required this.totalBytes,
  });

  final String label;
  final int doneBytes;
  final int totalBytes;

  double? get fraction =>
      totalBytes > 0 ? (doneBytes / totalBytes).clamp(0.0, 1.0) : null;
}

class AppController extends ChangeNotifier {
  AppController({
    GokapiClient? client,
  }) : client = client ?? GokapiClient();

  final GokapiClient client;

  late SettingsStore _store;
  late PreviewStore _previews;
  late DesktopNotifier _notifier;
  Directory? _downloadsDir;

  bool initialized = false;
  AppSettings settings = const AppSettings();
  ServerCredentials? credentials;

  List<GokapiFile> files = const [];
  bool loading = false;
  String? errorMessage;

  String searchQuery = '';
  FileCategory selectedCategory = FileCategory.all;
  String? selectedFileId;
  final Set<String> multiSelectedIds = {};

  final Map<String, FilePreview> _smallPreviews = {};
  final Map<String, FilePreview> _largePreviews = {};
  final Map<String, TransferProgress> activeDownloads = {};
  TransferProgress? activeUpload;

  Future<void> init() async {
    if (initialized) return;
    final cfgDir = await _resolveConfigDir();
    final cacheDir = await _resolveCacheDir();
    _downloadsDir = await _resolveDownloadsDir();

    _store = SettingsStore(cfgDir);
    _previews = PreviewStore(
      dir: Directory('${cacheDir.path}${Platform.pathSeparator}previews'),
      client: client,
    );
    _notifier = DesktopNotifier(
      client: client,
      store: _store,
      onNewFiles: (_) => unawaited(refreshFiles(silent: true)),
    );

    settings = await _store.loadSettings();
    credentials = await _store.loadCredentials();
    initialized = true;
    notifyListeners();

    await _reconfigureNotifier();
    if (credentials != null) {
      unawaited(refreshFiles());
    }
  }

  static Future<Directory> _resolveConfigDir() async {
    if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_CONFIG_HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        return Directory('$xdg/gokapi-flutter');
      }
    }
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}gokapi');
  }

  static Future<Directory> _resolveCacheDir() async {
    if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_CACHE_HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        return Directory('$xdg/gokapi-flutter');
      }
    }
    return getTemporaryDirectory();
  }

  static Future<Directory> _resolveDownloadsDir() async {
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        return Directory('${dl.path}${Platform.pathSeparator}Gokapi');
      }
    } catch (_) {}
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}Downloads');
  }

  Future<void> _reconfigureNotifier() async {
    await _notifier.configure(
      creds: credentials,
      mode: settings.notifyMode,
      ntfyUrl: settings.ntfyUrl,
    );
  }

  List<GokapiFile> get filteredFiles {
    final q = searchQuery.trim().toLowerCase();
    return files.where((f) {
      if (selectedCategory != FileCategory.all &&
          f.category != selectedCategory) {
        return false;
      }
      if (q.isNotEmpty && !f.name.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();
  }

  Map<FileCategory, int> get categoryCounts {
    final counts = <FileCategory, int>{
      for (final c in FileCategory.values) c: 0,
    };
    counts[FileCategory.all] = files.length;
    for (final f in files) {
      counts[f.category] = (counts[f.category] ?? 0) + 1;
    }
    return counts;
  }

  GokapiFile? get selectedFile {
    if (selectedFileId == null) return null;
    for (final f in files) {
      if (f.id == selectedFileId) return f;
    }
    return null;
  }

  void setSearchQuery(String value) {
    searchQuery = value;
    notifyListeners();
  }

  void setCategory(FileCategory category) {
    selectedCategory = category;
    notifyListeners();
  }

  void selectFile(GokapiFile? file) {
    selectedFileId = file?.id;
    notifyListeners();
    if (file != null) {
      unawaited(loadPreview(file, PreviewSize.large));
    }
  }

  void toggleMultiSelect(String id) {
    if (!multiSelectedIds.remove(id)) {
      multiSelectedIds.add(id);
    }
    notifyListeners();
  }

  void clearMultiSelect() {
    if (multiSelectedIds.isEmpty) return;
    multiSelectedIds.clear();
    notifyListeners();
  }

  FilePreview? previewOf(String id, PreviewSize size) =>
      size == PreviewSize.small ? _smallPreviews[id] : _largePreviews[id];

  Future<void> loadPreview(GokapiFile file, PreviewSize size) async {
    final creds = credentials;
    if (creds == null || !initialized) return;
    final map = size == PreviewSize.small ? _smallPreviews : _largePreviews;
    if (map.containsKey(file.id)) return;
    final cached = _previews.cached(file.id, size);
    if (cached != null) {
      map[file.id] = cached;
      notifyListeners();
      return;
    }
    final loaded = await _previews.load(creds, file, size);
    if (loaded != null) {
      map[file.id] = loaded;
      notifyListeners();
    }
  }

  Future<void> refreshFiles({bool silent = false}) async {
    final creds = credentials;
    if (creds == null) {
      files = const [];
      errorMessage = null;
      notifyListeners();
      return;
    }
    if (!silent) {
      loading = true;
      errorMessage = null;
      notifyListeners();
    }
    try {
      final fetched = await client.list(creds);
      files = fetched;
      errorMessage = null;
      if (selectedFileId != null &&
          !fetched.any((f) => f.id == selectedFileId)) {
        selectedFileId = null;
      }
      unawaited(_previews.retain(fetched.map((f) => f.id).toSet()));
    } catch (e) {
      errorMessage = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> updateSettings(AppSettings updated) async {
    settings = updated;
    notifyListeners();
    await _store.saveSettings(updated);
    await _reconfigureNotifier();
  }

  Future<void> saveCredentials(ServerCredentials creds) async {
    credentials = creds;
    errorMessage = null;
    notifyListeners();
    await _store.saveCredentials(creds);
    await _reconfigureNotifier();
    await refreshFiles();
  }

  Future<void> disconnect() async {
    credentials = null;
    files = const [];
    selectedFileId = null;
    multiSelectedIds.clear();
    errorMessage = null;
    notifyListeners();
    await _store.clearCredentials();
    await _reconfigureNotifier();
  }

  Future<ConnectionReport> testConnection(ServerCredentials creds) =>
      client.testConnection(creds);

  Future<File?> findExistingLocalCopy(GokapiFile file) async {
    final dir = _downloadsDir;
    if (dir == null) return null;
    final candidate =
        File('${dir.path}${Platform.pathSeparator}${safeFilename(file.name)}');
    if (await candidate.exists()) {
      final len = await candidate.length();
      if (len == file.sizeBytes) return candidate;
    }
    return null;
  }

  Future<File> downloadFile(GokapiFile file) async {
    final creds = credentials;
    if (creds == null) {
      throw const GokapiException('Connect a Gokapi server first.');
    }
    final existing = await findExistingLocalCopy(file);
    if (existing != null) return existing;

    final dir = _downloadsDir ?? await _resolveDownloadsDir();
    final targetPath =
        '${dir.path}${Platform.pathSeparator}${safeFilename(file.name)}';
    activeDownloads[file.id] = TransferProgress(
      label: file.name,
      doneBytes: 0,
      totalBytes: file.sizeBytes,
    );
    notifyListeners();

    try {
      await client.download(
        creds: creds,
        file: file,
        targetPath: targetPath,
        onProgress: (copied, total) {
          activeDownloads[file.id] = TransferProgress(
            label: file.name,
            doneBytes: copied,
            totalBytes: total,
          );
          notifyListeners();
        },
      );
      return File(targetPath);
    } finally {
      activeDownloads.remove(file.id);
      notifyListeners();
    }
  }

  Future<void> openFile(File localFile) async {
    if (Platform.isLinux) {
      await Process.start('xdg-open', [localFile.path],
          mode: ProcessStartMode.detached);
    } else if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', localFile.path],
          mode: ProcessStartMode.detached);
    }
  }

  Future<void> showInFolder(File localFile) async {
    if (Platform.isLinux) {
      await Process.start('xdg-open', [localFile.parent.path],
          mode: ProcessStartMode.detached);
    } else if (Platform.isWindows) {
      await Process.start('explorer', ['/select,', localFile.path],
          mode: ProcessStartMode.detached);
    }
  }

  Future<void> deleteFiles(Iterable<String> ids) async {
    final creds = credentials;
    if (creds == null) return;
    final idList = ids.toList();
    for (final id in idList) {
      await client.delete(creds, id);
      multiSelectedIds.remove(id);
      if (selectedFileId == id) selectedFileId = null;
    }
    await refreshFiles(silent: true);
  }

  Future<List<GokapiFile>> uploadFiles({
    required List<File> localFiles,
    required UploadOptions options,
  }) async {
    final creds = credentials;
    if (creds == null) {
      throw const GokapiException('Connect a Gokapi server first.');
    }
    final limits = await client.uploadLimits(creds);
    final uploaded = <GokapiFile>[];
    try {
      for (final f in localFiles) {
        final name = f.uri.pathSegments.last;
        final size = await f.length();
        activeUpload = TransferProgress(
          label: name,
          doneBytes: 0,
          totalBytes: size,
        );
        notifyListeners();
        final result = await client.upload(
          creds: creds,
          sourceFile: f,
          name: name,
          options: options,
          limits: limits,
          onProgress: (sent, total) {
            activeUpload = TransferProgress(
              label: name,
              doneBytes: sent,
              totalBytes: total,
            );
            notifyListeners();
          },
        );
        _notifier.markSeen(result.id);
        uploaded.add(result);
      }
      await refreshFiles(silent: true);
      return uploaded;
    } finally {
      activeUpload = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _notifier.stop();
    client.close();
    super.dispose();
  }
}
