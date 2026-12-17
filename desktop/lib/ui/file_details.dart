import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../state/app_controller.dart';
import 'expressive.dart';

/// KMP-matching post-download dialog asking whether to open the downloaded file.
Future<void> showDownloadedDialog({
  required BuildContext context,
  required AppController controller,
  required GokapiFile file,
  required File savedFile,
}) {
  final cs = Theme.of(context).colorScheme;
  final savedName = savedFile.uri.pathSegments.last;
  final renamed = savedName != file.name;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.check_circle_outline_rounded, size: 28, color: cs.primary),
      title: Text(
        'Downloaded ${file.name}',
        textAlign: TextAlign.center,
      ),
      content: Text(
        'Saved to Downloads/Gokapi${renamed ? ' as $savedName' : ''}. Open it now?',
        textAlign: TextAlign.center,
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            unawaited(controller.showInFolder(savedFile));
          },
          child: const Text('Show in folder'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
        ExpressiveHoverScale(
          hoverScale: 0.96,
          pressScale: 0.92,
          child: FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(controller.openFile(savedFile));
            },
            child: const Text('Open'),
          ),
        ),
      ],
    ),
  );
}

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

    final facts = [
      (Icons.storage_outlined, 'Size', file.size),
      (Icons.sell_outlined, 'Type', file.contentType),
      (Icons.calendar_today_outlined, 'Uploaded', file.age()),
      (
        file.unlimitedTime ? Icons.all_inclusive : Icons.hourglass_bottom,
        'Expiry',
        file.expiry(),
      ),
      (
        Icons.download_outlined,
        'Downloads',
        file.unlimitedDownloads
            ? 'Unlimited'
            : '${file.downloadsRemaining} left',
      ),
    ];

    final actions = <_ActionSpec>[
      if (isDesktop && !file.encrypted)
        _ActionSpec(
          icon: Icons.open_in_new_rounded,
          label: 'Open',
          onTap: () => _handleDownload(context, openAfter: true),
        ),
      if (isDesktop && !file.encrypted)
        _ActionSpec(
          icon: Icons.folder_open_outlined,
          label: 'Show in folder',
          onTap: () => _handleDownload(context, revealInFolder: true),
        ),
      if (serverUrl.isNotEmpty)
        _ActionSpec(
          icon: Icons.link_rounded,
          label: 'Copy link',
          onTap: () async {
            final url = file.link(serverUrl, imageHotlink: file.isImage);
            await Clipboard.setData(ClipboardData(text: url));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Link copied')),
              );
            }
          },
        ),
      _ActionSpec(
        icon: Icons.delete_outline_rounded,
        label: 'Delete',
        destructive: true,
        onTap: () => _confirmDelete(context),
      ),
    ];

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _DraggablePreview(
          onDragOut: () => unawaited(controller.startDragOut([file])),
          child: _PreviewBox(file: file, preview: preview),
        ),
        const SizedBox(height: 20),
        Text(
          file.name,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 19,
              ),
        ),
        if (file.encrypted) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Chip(
              avatar: Icon(Icons.lock_outline, size: 16, color: cs.error),
              label: const Text('Encrypted'),
            ),
          ),
        ],
        const SizedBox(height: 18),
        if (download != null) ...[
          ValueListenableBuilder(
            valueListenable: download,
            builder: (context, progress, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WavyLinearProgressIndicator(value: progress.fraction),
                const SizedBox(height: 6),
                Text(
                  'Downloading ${formatBytes(progress.doneBytes)} / ${formatBytes(progress.totalBytes)}',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        ExpressiveHoverScale(
          hoverScale: 0.98,
          pressScale: 0.95,
          child: SizedBox(
            height: 48,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: download != null || file.encrypted
                  ? null
                  : () => _handleDownload(context),
              icon: Icon(
                file.isApk ? Icons.install_mobile : Icons.download_rounded,
                size: 20,
              ),
              label: Text(file.isApk ? 'Download APK' : 'Download'),
            ),
          ),
        ),
        const SizedBox(height: 20),
        // Segmented metadata list
        for (var i = 0; i < facts.length; i++) ...[
          if (i > 0) const SizedBox(height: kSegmentGap),
          Material(
            color: cs.surfaceContainer,
            borderRadius: segmentBorderRadius(i, facts.length),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(facts[i].$1, size: 18, color: cs.onSurfaceVariant),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 82,
                    child: Text(
                      facts[i].$2,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontSize: 13,
                          ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      facts[i].$3,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        // Segmented actions list
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(height: kSegmentGap),
          Material(
            color: cs.surfaceContainer,
            borderRadius: segmentBorderRadius(i, actions.length),
            child: InkWell(
              borderRadius: segmentBorderRadius(i, actions.length),
              onTap: actions[i].onTap,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    Icon(
                      actions[i].icon,
                      size: 19,
                      color: actions[i].destructive ? cs.error : cs.onSurface,
                    ),
                    const SizedBox(width: 14),
                    Text(
                      actions[i].label,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: actions[i].destructive
                                ? cs.error
                                : cs.onSurface,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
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
      await showDownloadedDialog(
        context: context,
        controller: controller,
        file: file,
        savedFile: saved,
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

class _ActionSpec {
  const _ActionSpec({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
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
    return AspectRatio(
      aspectRatio: 16 / 10,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Container(
          color: cs.surfaceContainerHigh,
          child: _inner(context),
        ),
      ),
    );
  }

  Widget _inner(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (preview != null &&
        preview!.kind == PreviewKind.image &&
        preview!.bytes != null) {
      final isAppIcon = file.isApk || file.isWindows || file.isLinux;
      return Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: EdgeInsets.all(isAppIcon ? 24 : 0),
            child: Image.memory(
              preview!.bytes!,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => _FallbackIcon(file: file),
            ),
          ),
          if (file.isVideo)
            Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 34,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      );
    }
    if (preview != null && preview!.kind == PreviewKind.text) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: SingleChildScrollView(
          child: Text(
            preview!.text,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              color: cs.onSurface,
            ),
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
    final accent = Color(file.category.accentValue);
    final lifted = groupAccent(context, accent);
    return Center(
      child: ScallopedBadge(
        size: 96,
        color: accent.withValues(alpha: 0.16),
        child: Icon(
          iconForCategory(file.category),
          size: 42,
          color: lifted,
        ),
      ),
    );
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
