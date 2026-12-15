import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../state/app_controller.dart';

class FileDetailsPane extends StatelessWidget {
  const FileDetailsPane({
    super.key,
    required this.controller,
    required this.file,
    this.onDeleted,
  });

  final AppController controller;
  final GokapiFile file;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final preview = controller.previewOf(file.id, PreviewSize.large) ??
        controller.previewOf(file.id, PreviewSize.small);
    final download = controller.activeDownloads[file.id];
    final serverUrl = controller.credentials?.serverUrl ?? '';
    final isDesktop = Platform.isLinux || Platform.isWindows;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _DraggablePreview(
          onDragOut: () => unawaited(controller.startDragOut([file])),
          child: _PreviewBox(file: file, preview: preview),
        ),
        const SizedBox(height: 16),
        Text(
          file.name,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Chip(label: Text(file.category.label)),
            if (file.extensionLabel.isNotEmpty)
              Chip(label: Text(file.extensionLabel)),
            Chip(label: Text(file.size)),
            if (file.encrypted)
              Chip(
                avatar: Icon(Icons.lock_outline, size: 16, color: cs.error),
                label: const Text('Encrypted'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (download != null) ...[
          LinearProgressIndicator(value: download.fraction),
          const SizedBox(height: 6),
          Text(
            'Downloading ${formatBytes(download.doneBytes)} / ${formatBytes(download.totalBytes)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: download != null || file.encrypted
                  ? null
                  : () => _handleDownload(context, openAfter: false),
              icon: Icon(file.isApk ? Icons.install_mobile : Icons.download),
              label: Text(file.isApk ? 'Download APK' : 'Download'),
            ),
            if (isDesktop)
              FilledButton.tonalIcon(
                onPressed: download != null || file.encrypted
                    ? null
                    : () => _handleDownload(context, revealInFolder: true),
                icon: const Icon(Icons.folder_open),
                label: const Text('Show in folder'),
              ),
            OutlinedButton.icon(
              onPressed: serverUrl.isEmpty
                  ? null
                  : () async {
                      final url = file.link(serverUrl, imageHotlink: file.isImage);
                      await Clipboard.setData(ClipboardData(text: url));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Link copied')),
                        );
                      }
                    },
              icon: const Icon(Icons.link),
              label: const Text('Copy link'),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: cs.error),
              onPressed: () => _confirmDelete(context),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Card(
          elevation: 0,
          color: cs.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                _MetaRow(label: 'Uploaded', value: file.age()),
                _MetaRow(label: 'Expiry', value: file.expiry()),
                _MetaRow(label: 'Downloads', value: file.downloadsLabel),
                _MetaRow(label: 'Content type', value: file.contentType),
                _MetaRow(label: 'ID', value: file.id),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _handleDownload(
    BuildContext context, {
    bool openAfter = false,
    bool revealInFolder = false,
  }) async {
    try {
      final saved = await controller.downloadFile(file);
      if (revealInFolder) {
        await controller.showInFolder(saved);
        return;
      }
      if (openAfter) {
        await controller.openFile(saved);
        return;
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved to ${saved.path}'),
          action: (Platform.isLinux || Platform.isWindows)
              ? SnackBarAction(
                  label: 'Open',
                  onPressed: () => controller.openFile(saved),
                )
              : null,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete file?'),
        content: Text('Delete "${file.name}" from the server?'),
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
    if (confirmed != true) return;
    try {
      await controller.deleteFiles([file.id]);
      onDeleted?.call();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }
}

class _DraggablePreview extends StatefulWidget {
  const _DraggablePreview({required this.onDragOut, required this.child});

  final VoidCallback onDragOut;
  final Widget child;

  @override
  State<_DraggablePreview> createState() => _DraggablePreviewState();
}

class _DraggablePreviewState extends State<_DraggablePreview> {
  Offset? _start;
  bool _triggered = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (d) {
        _start = d.globalPosition;
        _triggered = false;
      },
      onPanUpdate: (d) {
        if (_triggered || _start == null) return;
        if ((d.globalPosition - _start!).distance >= 12.0) {
          _triggered = true;
          widget.onDragOut();
        }
      },
      onPanEnd: (_) {
        _start = null;
        _triggered = false;
      },
      child: widget.child,
    );
  }
}

class _PreviewBox extends StatelessWidget {
  const _PreviewBox({required this.file, required this.preview});

  final GokapiFile file;
  final FilePreview? preview;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (preview != null &&
        preview!.kind == PreviewKind.image &&
        preview!.bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          constraints: const BoxConstraints(maxHeight: 280),
          color: cs.surfaceContainerHigh,
          child: Image.memory(
            preview!.bytes!,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _FallbackIcon(file: file),
          ),
        ),
      );
    }
    if (preview != null && preview!.kind == PreviewKind.text) {
      return Container(
        constraints: const BoxConstraints(maxHeight: 240),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: SingleChildScrollView(
          child: Text(
            preview!.text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
      );
    }
    return _FallbackIcon(file: file);
  }
}

class _FallbackIcon extends StatelessWidget {
  const _FallbackIcon({required this.file});
  final GokapiFile file;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = Color(file.category.accentValue);
    return Container(
      height: 140,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(
        child: Icon(
          iconForCategory(file.category),
          size: 48,
          color: accent,
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(context).textTheme.bodyMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

IconData iconForCategory(FileCategory category) {
  switch (category) {
    case FileCategory.apk:
      return Icons.android;
    case FileCategory.windows:
      return Icons.desktop_windows_outlined;
    case FileCategory.linux:
      return Icons.terminal;
    case FileCategory.images:
      return Icons.image_outlined;
    case FileCategory.media:
      return Icons.movie_outlined;
    case FileCategory.archives:
      return Icons.folder_zip_outlined;
    case FileCategory.documents:
    case FileCategory.all:
      return Icons.insert_drive_file_outlined;
  }
}

class FileDetailsPage extends StatelessWidget {
  const FileDetailsPage({
    super.key,
    required this.controller,
    required this.fileId,
  });

  final AppController controller;
  final String fileId;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final file = controller.files.cast<GokapiFile?>().firstWhere(
              (f) => f?.id == fileId,
              orElse: () => null,
            );
        if (file == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('File details')),
            body: const Center(child: Text('File no longer available.')),
          );
        }
        return Scaffold(
          appBar: AppBar(title: Text(file.name, overflow: TextOverflow.ellipsis)),
          body: FileDetailsPane(
            controller: controller,
            file: file,
            onDeleted: () => Navigator.of(context).pop(),
          ),
        );
      },
    );
  }
}
