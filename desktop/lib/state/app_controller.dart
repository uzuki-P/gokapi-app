import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../data/desktop_bridge.dart';
import '../data/explorer_menu.dart';
import '../data/gokapi_client.dart';
import '../data/models.dart';
import '../data/notifier.dart';
import '../data/pairing.dart';
import '../data/preview_store.dart';
import '../data/settings_store.dart';
import '../data/single_instance.dart';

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
  Directory? _cacheDir;
  SingleInstanceServer? _singleInstance;

  bool initialized = false;
  AppSettings settings = const AppSettings();
  ServerCredentials? credentials;
  bool explorerMenuEnabled = false;
  bool draggingOut = false;

  final List<File> _incomingUploadQueue = [];
  int incomingUploadRevision = 0;

  List<GokapiFile> files = const [];
  bool loading = false;
  String? errorMessage;

  String searchQuery = '';
  FileCategory selectedCategory = FileCategory.all;
  String? selectedFileId;
  final Set<String> multiSelectedIds = {};

  final Map<String, FilePreview> _smallPreviews = {};
  final Map<String, FilePreview> _largePreviews = {};
  final Map<String, ValueNotifier<TransferProgress>> activeDownloads = {};
  final List<TransferProgress> activeUploads = [];
  String? lastNotice;
  int noticeRevision = 0;

  Future<void> init({List<String> initialFilePaths = const []}) async {
    if (initialized) return;
    final cfgDir = await resolveConfigDir();
    final cacheDir = await _resolveCacheDir();
    _cacheDir = cacheDir;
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
    if (Platform.isWindows) {
      explorerMenuEnabled = await ExplorerMenu.isEnabled();
    }

    DesktopBridge.init(onFilesDropped: (paths) {
      if (draggingOut) return;
      enqueueIncomingUploadFiles(paths);
    });

    _singleInstance = await SingleInstanceServer.start(
      configDir: cfgDir,
      onActivation: (paths) {
        unawaited(DesktopBridge.showWindow());
        if (paths.isNotEmpty) {
          enqueueIncomingUploadFiles(paths);
        }
      },
    );

    if (initialFilePaths.isNotEmpty) {
      enqueueIncomingUploadFiles(initialFilePaths);
    }

    initialized = true;
    notifyListeners();

    await _reconfigureNotifier();
    if (credentials != null) {
      unawaited(refreshFiles());
    }
  }

  static Future<Directory> resolveConfigDir() async {
    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA'];
      if (localAppData != null && localAppData.isNotEmpty) {
        return Directory('$localAppData\\GokapiDesktop\\config');
      }
      final home = Platform.environment['USERPROFILE'];
      if (home != null && home.isNotEmpty) {
        return Directory('$home\\AppData\\Local\\GokapiDesktop\\config');
      }
    }
    if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_CONFIG_HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        return Directory('$xdg/gokapi-desktop');
      }
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory('$home/.config/gokapi-desktop');
      }
    }
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}gokapi');
  }

  static Future<Directory> _resolveCacheDir() async {
    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA'];
      if (localAppData != null && localAppData.isNotEmpty) {
        return Directory('$localAppData\\GokapiDesktop\\cache');
      }
      final home = Platform.environment['USERPROFILE'];
      if (home != null && home.isNotEmpty) {
        return Directory('$home\\AppData\\Local\\GokapiDesktop\\cache');
      }
    }
    if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_CACHE_HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        return Directory('$xdg/gokapi-desktop');
      }
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        return Directory('$home/.cache/gokapi-desktop');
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
    final q = searchQuery.trim().toLowerCase();
    final matching = q.isEmpty
        ? files
        : files.where((f) => f.name.toLowerCase().contains(q));
    final counts = <FileCategory, int>{
      for (final c in FileCategory.values) c: 0,
    };
    var total = 0;
    for (final f in matching) {
      total++;
      counts[f.category] = (counts[f.category] ?? 0) + 1;
    }
    counts[FileCategory.all] = total;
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

  void selectAllVisible() {
    final visible = filteredFiles;
    if (visible.isEmpty) return;
    multiSelectedIds
      ..clear()
      ..addAll(visible.map((f) => f.id));
    notifyListeners();
  }

  void postNotice(String message) {
    lastNotice = message;
    noticeRevision++;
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
    final progress = ValueNotifier(TransferProgress(
      label: file.name,
      doneBytes: 0,
      totalBytes: file.sizeBytes,
    ));
    activeDownloads[file.id] = progress;
    notifyListeners();

    try {
      await client.download(
        creds: creds,
        file: file,
        targetPath: targetPath,
        onProgress: (copied, total) {
          progress.value = TransferProgress(
            label: file.name,
            doneBytes: copied,
            totalBytes: total,
          );
        },
      );
      return File(targetPath);
    } finally {
      if (activeDownloads[file.id] == progress) {
        activeDownloads.remove(file.id);
        notifyListeners();
      }
      progress.dispose();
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
    for (final f in localFiles) {
      final name = f.uri.pathSegments.last;
      final size = await f.length();
      var entry = TransferProgress(
        label: name,
        doneBytes: 0,
        totalBytes: size,
      );
      activeUploads.add(entry);
      notifyListeners();
      try {
        final result = await client.upload(
          creds: creds,
          sourceFile: f,
          name: name,
          options: options,
          limits: limits,
          onProgress: (sent, total) {
            final idx = activeUploads.indexOf(entry);
            if (idx >= 0) {
              entry = TransferProgress(
                label: name,
                doneBytes: sent,
                totalBytes: total,
              );
              activeUploads[idx] = entry;
              notifyListeners();
            }
          },
        );
        _notifier.markSeen(result.id);
        uploaded.add(result);
      } finally {
        activeUploads.remove(entry);
        notifyListeners();
      }
    }
    await refreshFiles(silent: true);
    return uploaded;
  }

  void enqueueIncomingUploadFiles(List<String> paths) {
    var added = false;
    for (final p in paths) {
      final f = File(p);
      if (f.existsSync() && !_incomingUploadQueue.any((e) => e.path == f.path)) {
        _incomingUploadQueue.add(f);
        added = true;
      }
    }
    if (added) {
      incomingUploadRevision++;
      notifyListeners();
    }
  }

  List<File> takeIncomingUploadFiles() {
    if (_incomingUploadQueue.isEmpty) return const [];
    final out = List<File>.of(_incomingUploadQueue);
    _incomingUploadQueue.clear();
    return out;
  }

  Future<void> setExplorerMenuEnabled(bool enabled) async {
    if (!Platform.isWindows) return;
    await ExplorerMenu.setEnabled(enabled);
    explorerMenuEnabled = await ExplorerMenu.isEnabled();
    notifyListeners();
  }

  static const _maxDragBytes = 32 * 1024 * 1024;

  Future<void> startDragOut(List<GokapiFile> items) async {
    final creds = credentials;
    if (creds == null || items.isEmpty || draggingOut) return;
    draggingOut = true;
    try {
      final links = items
          .map((f) => f.link(creds.serverUrl, imageHotlink: f.isImage))
          .join('\n');
      final totalBytes = items.fold<int>(0, (sum, f) => sum + f.sizeBytes);
      final anyEncrypted = items.any((f) => f.encrypted);

      if (anyEncrypted || totalBytes > _maxDragBytes) {
        await DesktopBridge.startDragOut(textFallback: links);
        return;
      }

      final cacheBase = _cacheDir ?? await _resolveCacheDir();
      final dragDir =
          Directory('${cacheBase.path}${Platform.pathSeparator}drag');
      await dragDir.create(recursive: true);

      final localPaths = <String>[];
      for (final f in items) {
        final existing = await findExistingLocalCopy(f);
        if (existing != null) {
          localPaths.add(existing.path);
          continue;
        }
        final cached = File(
          '${dragDir.path}${Platform.pathSeparator}${f.id}_${safeFilename(f.name)}',
        );
        if (!await cached.exists() || await cached.length() != f.sizeBytes) {
          await client.download(
            creds: creds,
            file: f,
            targetPath: cached.path,
          );
        }
        localPaths.add(cached.path);
      }

      await DesktopBridge.startDragOut(
        filePaths: localPaths,
        textFallback: links,
      );
    } catch (_) {
      // Best-effort drag out.
    } finally {
      draggingOut = false;
    }
  }

  @override
  void dispose() {
    unawaited(_singleInstance?.close());
    _notifier.stop();
    client.close();
    super.dispose();
  }
}
