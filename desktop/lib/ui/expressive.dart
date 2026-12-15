import 'package:flutter/material.dart';

import '../data/models.dart';

const double kSegmentGap = 2.5;
const double kOuterRadius = 20.0;
const double kInnerRadius = 4.0;

BorderRadius segmentBorderRadius(
  int index,
  int count, {
  bool isolated = false,
}) {
  if (isolated || count <= 1) {
    return BorderRadius.circular(kOuterRadius);
  }
  final top = index == 0 ? kOuterRadius : kInnerRadius;
  final bottom = index == count - 1 ? kOuterRadius : kInnerRadius;
  return BorderRadius.vertical(
    top: Radius.circular(top),
    bottom: Radius.circular(bottom),
  );
}

IconData iconForCategory(FileCategory category) {
  switch (category) {
    case FileCategory.all:
      return Icons.folder_outlined;
    case FileCategory.apk:
      return Icons.android;
    case FileCategory.windows:
      return Icons.grid_view_rounded;
    case FileCategory.linux:
      return Icons.terminal_rounded;
    case FileCategory.images:
      return Icons.image_outlined;
    case FileCategory.media:
      return Icons.play_circle_outline_rounded;
    case FileCategory.archives:
      return Icons.folder_zip_outlined;
    case FileCategory.documents:
      return Icons.description_outlined;
  }
}

/// 48x48 file thumbnail/badge with overlapping bottom-right colored extension pill.
class ExpressiveFileThumb extends StatelessWidget {
  const ExpressiveFileThumb({
    super.key,
    required this.file,
    required this.preview,
    this.checked = false,
  });

  final GokapiFile file;
  final FilePreview? preview;
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = Color(file.category.accentValue);
    final ext = file.extensionLabel;

    if (checked) {
      return Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: cs.primary,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(Icons.check, color: cs.onPrimary, size: 22),
      );
    }

    Widget base;
    if (preview != null &&
        preview!.kind == PreviewKind.image &&
        preview!.bytes != null) {
      base = ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.memory(
          preview!.bytes!,
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _tintedIcon(accent),
        ),
      );
    } else if (preview != null &&
        preview!.kind == PreviewKind.text &&
        preview!.text.trim().isNotEmpty) {
      base = Container(
        width: 48,
        height: 48,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          preview!.text.trim(),
          maxLines: 5,
          overflow: TextOverflow.clip,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 6.5,
            height: 1.2,
            color: cs.onSurfaceVariant,
          ),
        ),
      );
    } else {
      base = _tintedIcon(accent);
    }

    return SizedBox(
      width: 52,
      height: 50,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(left: 0, top: 0, child: base),
          if (ext.isNotEmpty)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  ext,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    height: 1.15,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tintedIcon(Color accent) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(iconForCategory(file.category), color: accent, size: 22),
    );
  }
}

class GroupLabel extends StatelessWidget {
  const GroupLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}
