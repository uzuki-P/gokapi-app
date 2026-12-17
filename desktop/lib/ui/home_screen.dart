import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/pairing.dart';
import '../state/app_controller.dart';
import 'expressive.dart';
import 'file_details.dart';
import 'upload_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  int _lastIncomingRev = 0;
  int _lastNoticeRev = 0;
  bool _uploadDialogOpen = false;
  bool _selectionMode = false;

  @override
  void initState() {
    super.initState();
    _lastNoticeRev = widget.controller.noticeRevision;
    widget.controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkIncomingUploads());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (widget.controller.incomingUploadRevision != _lastIncomingRev) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _checkIncomingUploads());
    }
    if (widget.controller.noticeRevision != _lastNoticeRev) {
      _lastNoticeRev = widget.controller.noticeRevision;
      final msg = widget.controller.lastNotice;
      if (msg != null && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg)),
          );
        });
      }
    }
  }

  Future<void> _checkIncomingUploads() async {
    if (!mounted || _uploadDialogOpen) return;
    _lastIncomingRev = widget.controller.incomingUploadRevision;
    final files = widget.controller.takeIncomingUploadFiles();
    if (files.isEmpty) return;
    if (widget.controller.credentials == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connect your Gokapi server in Settings to upload.'),
        ),
      );
      return;
    }
    _uploadDialogOpen = true;
    try {
      await showUploadDialog(context, widget.controller, initialFiles: files);
    } finally {
      _uploadDialogOpen = false;
    }
  }

  Future<void> _openUploadPicker() async {
    if (_uploadDialogOpen || widget.controller.credentials == null) return;
    _uploadDialogOpen = true;
    try {
      await pickAndUploadFiles(context, widget.controller);
    } finally {
      _uploadDialogOpen = false;
    }
  }

  Future<void> _downloadAndOfferOpen(GokapiFile file, {bool openImmediately = false}) async {
    final ctrl = widget.controller;
    try {
      final saved = await ctrl.downloadFile(file);
      if (openImmediately) {
        await ctrl.openFile(saved);
        return;
      }
      if (!mounted) return;
      await showDownloadedDialog(
        context: context,
        controller: ctrl,
        file: file,
        savedFile: saved,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _copySelectedLinks() async {
    final creds = widget.controller.credentials;
    if (creds == null) return;
    final ids = widget.controller.multiSelectedIds;
    final urls = widget.controller.files
        .where((f) => ids.contains(f.id))
        .map((f) => f.link(creds.serverUrl, imageHotlink: f.isImage))
        .join('\n');
    if (urls.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: urls));
    widget.controller.clearMultiSelect();
    setState(() => _selectionMode = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Links copied')),
      );
    }
  }

  Future<void> _saveSelectedFiles() async {
    final ctrl = widget.controller;
    final selected = ctrl.files
        .where((f) => ctrl.multiSelectedIds.contains(f.id) && !f.encrypted)
        .toList();
    if (selected.isEmpty) return;
    var ok = 0;
    for (final f in selected) {
      try {
        await ctrl.downloadFile(f);
        ok++;
      } catch (_) {}
    }
    ctrl.clearMultiSelect();
    setState(() => _selectionMode = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved $ok ${ok == 1 ? 'file' : 'files'} to Downloads/Gokapi',
          ),
        ),
      );
    }
  }

  Future<void> _deleteFilesWithConfirm(Set<String> ids, String label) async {
    if (ids.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ids.length == 1 ? 'Delete file?' : 'Delete ${ids.length} files?'),
        content: Text(
          ids.length == 1
              ? 'Delete "$label" from the server?'
              : 'This permanently removes the selected files.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.controller.deleteFiles(ids);
      setState(() => _selectionMode = false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  Future<void> _handleDeleteShortcut() async {
    final ctrl = widget.controller;
    if (ctrl.multiSelectedIds.isNotEmpty) {
      await _deleteFilesWithConfirm(
        Set<String>.of(ctrl.multiSelectedIds),
        '${ctrl.multiSelectedIds.length} files',
      );
    } else if (ctrl.selectedFile != null) {
      final f = ctrl.selectedFile!;
      await _deleteFilesWithConfirm({f.id}, f.name);
    }
  }

  Future<void> _showRowContextMenu(
    BuildContext context,
    Offset globalPos,
    GokapiFile file,
  ) async {
    final ctrl = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final isMulti = ctrl.multiSelectedIds.contains(file.id);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPos.dx,
        globalPos.dy,
        globalPos.dx,
        globalPos.dy,
      ),
      items: [
        PopupMenuItem(
          value: 'open',
          enabled: !file.encrypted,
          child: const ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.open_in_new_rounded, size: 18),
            title: Text('Open'),
          ),
        ),
        PopupMenuItem(
          value: 'download',
          enabled: !file.encrypted,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.download_rounded, size: 18),
            title: Text(file.isApk ? 'Download APK' : 'Download'),
          ),
        ),
        PopupMenuItem(
          value: 'folder',
          enabled: !file.encrypted,
          child: const ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.folder_open_outlined, size: 18),
            title: Text('Show in folder'),
          ),
        ),
        const PopupMenuItem(
          value: 'copy',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.link_rounded, size: 18),
            title: Text('Copy link'),
          ),
        ),
        PopupMenuItem(
          value: 'select',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              isMulti ? Icons.deselect : Icons.check_box_outlined,
              size: 18,
            ),
            title: Text(isMulti ? 'Deselect' : 'Select'),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_outline, size: 18, color: cs.error),
            title: Text('Delete', style: TextStyle(color: cs.error)),
          ),
        ),
      ],
    );
    if (!mounted || choice == null) return;

    switch (choice) {
      case 'open':
        await _downloadAndOfferOpen(file, openImmediately: true);
      case 'download':
        await _downloadAndOfferOpen(file);
      case 'folder':
        try {
          final saved = await ctrl.downloadFile(file);
          await ctrl.showInFolder(saved);
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(this.context)
                .showSnackBar(SnackBar(content: Text(e.toString())));
          }
        }
      case 'copy':
        final serverUrl = ctrl.credentials?.serverUrl ?? '';
        if (serverUrl.isNotEmpty) {
          final url = file.link(serverUrl, imageHotlink: file.isImage);
          await Clipboard.setData(ClipboardData(text: url));
          if (mounted) {
            ScaffoldMessenger.of(this.context).showSnackBar(
              const SnackBar(content: Text('Link copied')),
            );
          }
        }
      case 'select':
        ctrl.toggleMultiSelect(file.id);
        setState(() => _selectionMode = ctrl.multiSelectedIds.isNotEmpty);
      case 'delete':
        await _deleteFilesWithConfirm({file.id}, file.name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          _searchFocusNode.requestFocus();
          _searchController.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _searchController.text.length,
          );
        },
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () {
          if (!_searchFocusNode.hasFocus) {
            widget.controller.selectAllVisible();
            setState(() =>
                _selectionMode = widget.controller.multiSelectedIds.isNotEmpty);
          }
        },
        const SingleActivator(LogicalKeyboardKey.f5): () {
          if (widget.controller.credentials != null) {
            unawaited(widget.controller.refreshFiles());
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () {
          if (widget.controller.credentials != null) {
            unawaited(widget.controller.refreshFiles());
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyU, control: true): () {
          unawaited(_openUploadPicker());
        },
        const SingleActivator(LogicalKeyboardKey.delete): () {
          if (!_searchFocusNode.hasFocus) {
            unawaited(_handleDeleteShortcut());
          }
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (widget.controller.multiSelectedIds.isNotEmpty || _selectionMode) {
            widget.controller.clearMultiSelect();
            setState(() => _selectionMode = false);
          } else if (widget.controller.selectedFileId != null) {
            widget.controller.selectFile(null);
          } else if (widget.controller.searchQuery.isNotEmpty) {
            _searchController.clear();
            widget.controller.setSearchQuery('');
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) {
            final ctrl = widget.controller;
            final creds = ctrl.credentials;
            final counts = ctrl.categoryCounts;
            final filtered = ctrl.filteredFiles;
            final multi = ctrl.multiSelectedIds;
            final inSelect = _selectionMode || multi.isNotEmpty;
            final selectedFile = ctrl.selectedFile;

            final fileCountLabel =
                '${ctrl.files.length} ${ctrl.files.length == 1 ? 'file' : 'files'}';
            final subtitle = creds == null
                ? 'Not connected'
                : '$fileCountLabel · ${hostOf(creds.serverUrl)}';
            final unfiltered = ctrl.searchQuery.trim().isEmpty &&
                ctrl.selectedCategory == FileCategory.all;

            return Scaffold(
              body: LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 840;
                  final paneWidth =
                      (constraints.maxWidth * 0.4).clamp(360.0, 480.0);

                  final listItems = <Widget>[
                    // Expressive top header (scrolls with list, matching KMP LazyColumn)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 18, 0, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Gokapi',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(
                                        color: cs.primary,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.5,
                                        height: 1.1,
                                      ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: cs.onSurfaceVariant,
                                        fontSize: 13,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          ExpressiveHoverScale(
                            hoverScale: 0.94,
                            pressScale: 0.88,
                            child: IconButton.filledTonal(
                              tooltip: 'Refresh (F5)',
                              onPressed: creds == null
                                  ? null
                                  : () => ctrl.refreshFiles(),
                              icon: const Icon(Icons.refresh_rounded, size: 20),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ExpressiveHoverScale(
                            hoverScale: 0.94,
                            pressScale: 0.88,
                            child: IconButton.filledTonal(
                              tooltip: 'Settings',
                              onPressed: widget.onOpenSettings,
                              icon: const Icon(Icons.settings_outlined, size: 20),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Search pill
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Material(
                        color: cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(28),
                        child: SizedBox(
                          height: 46,
                          child: Row(
                            children: [
                              const SizedBox(width: 16),
                              Icon(
                                Icons.search_rounded,
                                size: 20,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: _searchController,
                                  focusNode: _searchFocusNode,
                                  onChanged: ctrl.setSearchQuery,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                  decoration: InputDecoration(
                                    hintText: 'Search files',
                                    hintStyle: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(color: cs.onSurfaceVariant),
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                              if (ctrl.searchQuery.isNotEmpty)
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  onPressed: () {
                                    _searchController.clear();
                                    ctrl.setSearchQuery('');
                                  },
                                )
                              else
                                const SizedBox(width: 12),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Wrapping color-coded category toggle chips
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: FileCategory.values.map((cat) {
                          final selected = cat == ctrl.selectedCategory;
                          final count = counts[cat] ?? 0;
                          final baseColor = Color(cat.accentValue);
                          final liftedAccent = groupAccent(context, baseColor);
                          final bg = selected
                              ? (cat == FileCategory.all
                                  ? cs.secondary
                                  : baseColor)
                              : cs.secondaryContainer;
                          final fg = selected
                              ? (cat == FileCategory.all
                                  ? cs.onSecondary
                                  : Colors.white)
                              : cs.onSecondaryContainer;
                          final iconColor = selected
                              ? fg
                              : (cat == FileCategory.all
                                  ? cs.onSecondaryContainer
                                  : liftedAccent);

                          return ExpressiveHoverScale(
                            hoverScale: 0.96,
                            pressScale: 0.92,
                            child: Material(
                              color: bg,
                              borderRadius: BorderRadius.circular(
                                selected ? 12 : 20,
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(
                                  selected ? 12 : 20,
                                ),
                                onTap: () => ctrl.setCategory(cat),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 7,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        iconForCategory(cat),
                                        size: 16,
                                        color: iconColor,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        cat.label,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: fg,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '$count',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w500,
                                          color: fg.withValues(alpha: 0.88),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    // Live non-blocking Uploading cards
                    if (ctrl.activeUploads.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                        child: Text(
                          'Uploading',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      for (var i = 0; i < ctrl.activeUploads.length; i++) ...[
                        if (i > 0) const SizedBox(height: kSegmentGap),
                        Material(
                          color: cs.surfaceContainerLow,
                          borderRadius:
                              segmentBorderRadius(i, ctrl.activeUploads.length),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.upload_rounded,
                                        size: 18, color: cs.primary),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        ctrl.activeUploads[i].label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      '${formatBytes(ctrl.activeUploads[i].doneBytes)} / ${formatBytes(ctrl.activeUploads[i].totalBytes)}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: cs.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                WavyLinearProgressIndicator(
                                  value: ctrl.activeUploads[i].fraction,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                    ],
                    if (ctrl.loading)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: WavyLinearProgressIndicator(),
                      ),
                    // Main content area
                    ..._buildContentSlivers(
                      context: context,
                      ctrl: ctrl,
                      filtered: filtered,
                      isWide: isWide,
                      inSelect: inSelect,
                      unfiltered: unfiltered,
                    ),
                  ];

                  final leftPane = Stack(
                    children: [
                      RefreshIndicator(
                        onRefresh: () => ctrl.refreshFiles(),
                        child: Scrollbar(
                          interactive: true,
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 120),
                            children: [
                              Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 880),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: listItems,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        right: 20,
                        bottom: 20,
                        child: inSelect && multi.isNotEmpty
                            ? Material(
                                elevation: 4,
                                color: cs.primaryContainer,
                                borderRadius: BorderRadius.circular(28),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Download selected',
                                        onPressed: _saveSelectedFiles,
                                        icon: Icon(
                                          Icons.download_rounded,
                                          color: cs.onPrimaryContainer,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Copy links',
                                        onPressed: _copySelectedLinks,
                                        icon: Icon(
                                          Icons.link_rounded,
                                          color: cs.onPrimaryContainer,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Delete selected',
                                        onPressed: () =>
                                            _deleteFilesWithConfirm(
                                          Set<String>.of(multi),
                                          '${multi.length} files',
                                        ),
                                        icon: Icon(
                                          Icons.delete_outline_rounded,
                                          color: cs.error,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : ExpressiveHoverScale(
                                hoverScale: 0.96,
                                pressScale: 0.92,
                                child: FloatingActionButton.extended(
                                  elevation: 3,
                                  backgroundColor: cs.primaryContainer,
                                  foregroundColor: cs.onPrimaryContainer,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  onPressed: creds == null
                                      ? widget.onOpenSettings
                                      : _openUploadPicker,
                                  icon: const Icon(Icons.upload_rounded),
                                  label: const Text(
                                    'Upload',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  );

                  final detailsPane = SizedBox(
                    width: paneWidth,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 16, 16, 16),
                      child: Material(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(28),
                        clipBehavior: Clip.antiAlias,
                        child: selectedFile == null
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ScallopedBadge(
                                        size: 76,
                                        color: cs.surfaceContainerHighest,
                                        child: Icon(
                                          Icons.description_outlined,
                                          size: 32,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'No file selected',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                                fontWeight: FontWeight.w600),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Select a file to see its details and actions here.\nDrop files anywhere to upload.',
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                                color: cs.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : FileDetailsPane(
                                controller: ctrl,
                                file: selectedFile,
                              ),
                      ),
                    ),
                  );

                  return isWide
                      ? Row(
                          children: [
                            Expanded(child: leftPane),
                            detailsPane,
                          ],
                        )
                      : leftPane;
                },
              ),
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildContentSlivers({
    required BuildContext context,
    required AppController ctrl,
    required List<GokapiFile> filtered,
    required bool isWide,
    required bool inSelect,
    required bool unfiltered,
  }) {
    final cs = Theme.of(context).colorScheme;
    if (ctrl.credentials == null) {
      return [
        const SizedBox(height: 48),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Card(
              elevation: 0,
              color: cs.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_rounded, size: 40, color: cs.primary),
                    const SizedBox(height: 12),
                    Text(
                      'Connect your Gokapi server in Settings to see and upload files.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      onPressed: widget.onOpenSettings,
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Open Settings'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ];
    }

    if (ctrl.errorMessage != null && ctrl.files.isEmpty) {
      return [
        const SizedBox(height: 48),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 36, color: cs.error),
              const SizedBox(height: 12),
              Text(ctrl.errorMessage!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: () => ctrl.refreshFiles(),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      ];
    }

    if (filtered.isEmpty) {
      return [
        const SizedBox(height: 64),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                unfiltered ? Icons.cloud_upload_outlined : Icons.search_off_rounded,
                size: 40,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                unfiltered ? 'No files yet' : 'No matching files',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                unfiltered
                    ? 'Upload a file or drop one on this window.'
                    : 'Try another name or file type.',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ];
    }

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 0, 8),
        child: Row(
          children: [
            Text(
              unfiltered ? 'Recent files' : 'Results',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            Text(
              inSelect
                  ? '${ctrl.multiSelectedIds.length} selected'
                  : '${filtered.length} ${filtered.length == 1 ? 'file' : 'files'}',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: inSelect ? 'Exit selection (Esc)' : 'Select all (Ctrl+A)',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                if (inSelect) {
                  ctrl.clearMultiSelect();
                  setState(() => _selectionMode = false);
                } else {
                  ctrl.selectAllVisible();
                  setState(() => _selectionMode = true);
                }
              },
              icon: Icon(
                inSelect
                    ? Icons.close_rounded
                    : Icons.library_add_check_outlined,
                size: 20,
                color: inSelect ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      for (var i = 0; i < filtered.length; i++) ...[
        if (i > 0) const SizedBox(height: kSegmentGap),
        Builder(
          builder: (context) {
            final file = filtered[i];
            unawaited(ctrl.loadPreview(file, PreviewSize.small));
            final preview = ctrl.previewOf(file.id, PreviewSize.small);
            final isFocused = isWide && ctrl.selectedFileId == file.id;
            final isMulti = ctrl.multiSelectedIds.contains(file.id);
            final isHighlighted = isFocused || isMulti;
            final download = ctrl.activeDownloads[file.id];

            return _FileRowCard(
              file: file,
              preview: preview,
              download: download,
              borderRadius: segmentBorderRadius(
                i,
                filtered.length,
                isolated: isHighlighted,
              ),
              highlighted: isHighlighted,
              multiChecked: isMulti,
              onTap: () {
                final ctrlPressed = HardwareKeyboard.instance.isControlPressed;
                if (inSelect || ctrlPressed) {
                  ctrl.toggleMultiSelect(file.id);
                  setState(
                      () => _selectionMode = ctrl.multiSelectedIds.isNotEmpty);
                  return;
                }
                if (isWide) {
                  ctrl.selectFile(file);
                } else {
                  unawaited(_downloadAndOfferOpen(file));
                }
              },
              onLongPress: () {
                ctrl.toggleMultiSelect(file.id);
                setState(() => _selectionMode = ctrl.multiSelectedIds.isNotEmpty);
              },
              onSecondaryTap: (pos) => _showRowContextMenu(context, pos, file),
              onDragOut: () {
                final items = (isMulti && ctrl.multiSelectedIds.isNotEmpty)
                    ? ctrl.files
                        .where((f) => ctrl.multiSelectedIds.contains(f.id))
                        .toList()
                    : [file];
                unawaited(ctrl.startDragOut(items));
              },
            );
          },
        ),
      ],
    ];
  }
}

class _FileRowCard extends StatefulWidget {
  const _FileRowCard({
    required this.file,
    required this.preview,
    required this.download,
    required this.borderRadius,
    required this.highlighted,
    required this.multiChecked,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    required this.onDragOut,
  });

  final GokapiFile file;
  final FilePreview? preview;
  final ValueNotifier<TransferProgress>? download;
  final BorderRadius borderRadius;
  final bool highlighted;
  final bool multiChecked;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final void Function(Offset globalPosition) onSecondaryTap;
  final VoidCallback onDragOut;

  @override
  State<_FileRowCard> createState() => _FileRowCardState();
}

class _FileRowCardState extends State<_FileRowCard> {
  Offset? _dragStart;
  bool _dragTriggered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = widget.file;
    final expiryLine = f.unlimitedDownloads
        ? f.expiry()
        : '${f.expiry()} · ${f.downloadsLabel}';

    final subtitleColor = widget.highlighted
        ? cs.onSecondaryContainer.withValues(alpha: 0.9)
        : cs.onSurfaceVariant;
    final titleColor =
        widget.highlighted ? cs.onSecondaryContainer : cs.onSurface;

    return GestureDetector(
      onSecondaryTapDown: (d) => widget.onSecondaryTap(d.globalPosition),
      onPanStart: (d) {
        _dragStart = d.globalPosition;
        _dragTriggered = false;
      },
      onPanUpdate: (d) {
        if (_dragTriggered || _dragStart == null) return;
        if ((d.globalPosition - _dragStart!).distance >= 12.0) {
          _dragTriggered = true;
          widget.onDragOut();
        }
      },
      onPanEnd: (_) {
        _dragStart = null;
        _dragTriggered = false;
      },
      child: Material(
        color: widget.highlighted
            ? cs.secondaryContainer.withValues(alpha: 0.72)
            : cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: widget.borderRadius,
          side: widget.highlighted
              ? BorderSide(color: cs.primary, width: 1.5)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: widget.borderRadius,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 6, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ExpressiveFileThumb(
                      file: f,
                      preview: widget.preview,
                      checked: widget.multiChecked,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                Theme.of(context).textTheme.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14.5,
                                      color: titleColor,
                                    ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${f.size} · ${f.age()}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: subtitleColor,
                                      fontSize: 12.5,
                                    ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(
                                f.unlimitedTime
                                    ? Icons.all_inclusive
                                    : Icons.hourglass_bottom_rounded,
                                size: 13,
                                color: subtitleColor,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  expiryLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: subtitleColor,
                                        fontSize: 11.5,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Builder(
                      builder: (btnCtx) => IconButton(
                        tooltip: 'More actions',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 19,
                          color: subtitleColor,
                        ),
                        onPressed: () {
                          final box = btnCtx.findRenderObject() as RenderBox?;
                          final pos = box != null
                              ? box.localToGlobal(
                                  Offset(box.size.width, box.size.height),
                                )
                              : Offset.zero;
                          widget.onSecondaryTap(pos);
                        },
                      ),
                    ),
                  ],
                ),
                if (widget.download != null) ...[
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ValueListenableBuilder(
                      valueListenable: widget.download!,
                      builder: (_, progress, _) => WavyLinearProgressIndicator(
                        value: progress.fraction,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
