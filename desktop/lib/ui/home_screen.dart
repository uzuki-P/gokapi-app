import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/pairing.dart';
import '../state/app_controller.dart';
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
  bool _uploadSheetOpen = false;

  @override
  void initState() {
    super.initState();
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
  }

  Future<void> _checkIncomingUploads() async {
    if (!mounted || _uploadSheetOpen) return;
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
    _uploadSheetOpen = true;
    try {
      await showUploadSheet(context, widget.controller, initialFiles: files);
    } finally {
      _uploadSheetOpen = false;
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
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Links copied')),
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
          value: 'download',
          enabled: !file.encrypted,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.download, size: 18),
            title: Text(file.isApk ? 'Download APK' : 'Download'),
          ),
        ),
        PopupMenuItem(
          value: 'folder',
          enabled: !file.encrypted,
          child: const ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.folder_open, size: 18),
            title: Text('Show in folder'),
          ),
        ),
        const PopupMenuItem(
          value: 'copy',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.link, size: 18),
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
      case 'download':
        try {
          final saved = await ctrl.downloadFile(file);
          if (!mounted) return;
          ScaffoldMessenger.of(this.context).showSnackBar(
            SnackBar(
              content: Text('Saved to ${saved.path}'),
              action: SnackBarAction(
                label: 'Open',
                onPressed: () => ctrl.openFile(saved),
              ),
            ),
          );
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(this.context)
                .showSnackBar(SnackBar(content: Text(e.toString())));
          }
        }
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
      case 'delete':
        await _deleteFilesWithConfirm({file.id}, file.name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 840;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          _searchFocusNode.requestFocus();
          _searchController.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _searchController.text.length,
          );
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
          if (widget.controller.credentials != null && !_uploadSheetOpen) {
            unawaited(showUploadSheet(context, widget.controller));
          }
        },
        const SingleActivator(LogicalKeyboardKey.delete): () {
          if (!_searchFocusNode.hasFocus) {
            unawaited(_handleDeleteShortcut());
          }
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (widget.controller.multiSelectedIds.isNotEmpty) {
            widget.controller.clearMultiSelect();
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
            final selectedFile = ctrl.selectedFile;

            final listPane = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    onChanged: ctrl.setSearchQuery,
                    decoration: InputDecoration(
                      hintText: 'Search files (Ctrl+F)',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: ctrl.searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                _searchController.clear();
                                ctrl.setSearchQuery('');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: cs.surfaceContainerHigh,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: FileCategory.values.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final cat = FileCategory.values[index];
                      final selected = cat == ctrl.selectedCategory;
                      final count = counts[cat] ?? 0;
                      return FilterChip(
                        selected: selected,
                        onSelected: (_) => ctrl.setCategory(cat),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(cat.label),
                            const SizedBox(width: 6),
                            Text(
                              '$count',
                              style: TextStyle(
                                fontSize: 12,
                                color: selected
                                    ? cs.onSecondaryContainer
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (ctrl.loading) const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: _buildBody(
                    context: context,
                    ctrl: ctrl,
                    filtered: filtered,
                    isWide: isWide,
                  ),
                ),
              ],
            );

            final detailsPane = Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerLowest,
                border: Border(left: BorderSide(color: cs.outlineVariant)),
              ),
              child: selectedFile == null
                  ? Center(
                      child: Text(
                        'Select a file to inspect details\nDrop files anywhere to upload',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    )
                  : FileDetailsPane(
                      controller: ctrl,
                      file: selectedFile,
                    ),
            );

            return Scaffold(
              appBar: multi.isNotEmpty
                  ? AppBar(
                      leading: IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: ctrl.clearMultiSelect,
                      ),
                      title: Text('${multi.length} selected'),
                      actions: [
                        IconButton(
                          tooltip: 'Copy links',
                          icon: const Icon(Icons.link),
                          onPressed: _copySelectedLinks,
                        ),
                        IconButton(
                          tooltip: 'Delete selected (Del)',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _deleteFilesWithConfirm(
                            Set<String>.of(multi),
                            '${multi.length} files',
                          ),
                        ),
                      ],
                    )
                  : AppBar(
                      title: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Gokapi'),
                          Text(
                            creds == null
                                ? 'Not connected'
                                : hostOf(creds.serverUrl),
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                      actions: [
                        IconButton(
                          tooltip: 'Refresh (F5)',
                          onPressed:
                              creds == null ? null : () => ctrl.refreshFiles(),
                          icon: const Icon(Icons.refresh),
                        ),
                        IconButton(
                          tooltip: 'Settings',
                          onPressed: widget.onOpenSettings,
                          icon: const Icon(Icons.settings_outlined),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
              body: isWide
                  ? Row(
                      children: [
                        Expanded(flex: 3, child: listPane),
                        Expanded(flex: 2, child: detailsPane),
                      ],
                    )
                  : listPane,
              floatingActionButton: FloatingActionButton.extended(
                onPressed: creds == null
                    ? widget.onOpenSettings
                    : () => showUploadSheet(context, ctrl),
                icon: const Icon(Icons.upload_file),
                label: const Text('Upload'),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required AppController ctrl,
    required List<GokapiFile> filtered,
    required bool isWide,
  }) {
    final cs = Theme.of(context).colorScheme;
    if (ctrl.credentials == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Card(
            elevation: 0,
            color: cs.surfaceContainerLow,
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
      );
    }

    if (ctrl.errorMessage != null && ctrl.files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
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
      );
    }

    if (filtered.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => ctrl.refreshFiles(),
        child: ListView(
          children: [
            const SizedBox(height: 120),
            Center(
              child: Text(
                ctrl.files.isEmpty
                    ? 'No files on server yet. Drop files here to upload.'
                    : 'No files match this filter.',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => ctrl.refreshFiles(),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        itemCount: filtered.length,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final file = filtered[index];
          unawaited(ctrl.loadPreview(file, PreviewSize.small));
          final preview = ctrl.previewOf(file.id, PreviewSize.small);
          final isSelected = isWide && ctrl.selectedFileId == file.id;
          final isMulti = ctrl.multiSelectedIds.contains(file.id);

          return _FileRowCard(
            file: file,
            preview: preview,
            selected: isSelected || isMulti,
            multiChecked: isMulti,
            onTap: () {
              if (ctrl.multiSelectedIds.isNotEmpty) {
                ctrl.toggleMultiSelect(file.id);
                return;
              }
              ctrl.selectFile(file);
              if (!isWide) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FileDetailsPage(
                      controller: ctrl,
                      fileId: file.id,
                    ),
                  ),
                );
              }
            },
            onLongPress: () => ctrl.toggleMultiSelect(file.id),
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
    );
  }
}

class _FileRowCard extends StatefulWidget {
  const _FileRowCard({
    required this.file,
    required this.preview,
    required this.selected,
    required this.multiChecked,
    required this.onTap,
    required this.onLongPress,
    required this.onSecondaryTap,
    required this.onDragOut,
  });

  final GokapiFile file;
  final FilePreview? preview;
  final bool selected;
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
    final accent = Color(widget.file.category.accentValue);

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
        color: widget.selected ? cs.secondaryContainer : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                _ThumbBox(
                  file: widget.file,
                  preview: widget.preview,
                  accent: accent,
                  checked: widget.multiChecked,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.file.size}  •  ${widget.file.age()}  •  ${widget.file.expiry()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                if (widget.file.extensionLabel.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      widget.file.extensionLabel,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w600,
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

class _ThumbBox extends StatelessWidget {
  const _ThumbBox({
    required this.file,
    required this.preview,
    required this.accent,
    required this.checked,
  });

  final GokapiFile file;
  final FilePreview? preview;
  final Color accent;
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (checked) {
      return Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: cs.primary,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(Icons.check, color: cs.onPrimary),
      );
    }
    if (preview != null &&
        preview!.kind == PreviewKind.image &&
        preview!.bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.memory(
          preview!.bytes!,
          width: 44,
          height: 44,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _iconBox(cs),
        ),
      );
    }
    return _iconBox(cs);
  }

  Widget _iconBox(ColorScheme cs) => Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(iconForCategory(file.category), color: accent),
      );
}
