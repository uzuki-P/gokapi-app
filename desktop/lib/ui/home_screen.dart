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

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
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

  Future<void> _deleteSelected() async {
    final ids = Set<String>.of(widget.controller.multiSelectedIds);
    if (ids.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${ids.length} files?'),
        content: const Text('This permanently removes the selected files.'),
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 840;

    return AnimatedBuilder(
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
                onChanged: ctrl.setSearchQuery,
                decoration: InputDecoration(
                  hintText: 'Search files',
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
                    'Select a file to inspect details',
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
                      tooltip: 'Delete selected',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _deleteSelected,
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
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Refresh',
                      onPressed: creds == null ? null : () => ctrl.refreshFiles(),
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
                    ? 'No files on server yet.'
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
          );
        },
      ),
    );
  }
}

class _FileRowCard extends StatelessWidget {
  const _FileRowCard({
    required this.file,
    required this.preview,
    required this.selected,
    required this.multiChecked,
    required this.onTap,
    required this.onLongPress,
  });

  final GokapiFile file;
  final FilePreview? preview;
  final bool selected;
  final bool multiChecked;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = Color(file.category.accentValue);

    return Material(
      color: selected ? cs.secondaryContainer : cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              _ThumbBox(
                file: file,
                preview: preview,
                accent: accent,
                checked: multiChecked,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${file.size}  •  ${file.age()}  •  ${file.expiry()}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              if (file.extensionLabel.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    file.extensionLabel,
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
