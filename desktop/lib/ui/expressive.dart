import 'package:flutter/material.dart';

import '../data/models.dart';

const double kSegmentGap = 2.5;
const double kOuterRadius = 20.0;
const double kInnerRadius = 4.0;

/// Lifts deep category colors toward white in dark mode so icons stay crisp.
Color groupAccent(BuildContext context, Color base) {
  final isDark = Theme.of(context).colorScheme.surface.computeLuminance() < 0.5;
  return isDark ? Color.lerp(base, Colors.white, 0.45)! : base;
}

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
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              preview!.bytes!,
              width: 48,
              height: 48,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _tintedIcon(context, accent),
            ),
            if (file.isVideo)
              Center(
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    size: 14,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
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
      base = _tintedIcon(context, accent);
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

  Widget _tintedIcon(BuildContext context, Color accent) {
    final lifted = groupAccent(context, accent);
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(iconForCategory(file.category), color: lifted, size: 22),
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
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
            ),
      ),
    );
  }
}

class ChoiceOption<T> {
  const ChoiceOption({
    required this.value,
    required this.label,
    this.icon,
  });

  final T value;
  final String label;
  final IconData? icon;
}

/// Material 3 Expressive connected pill choice row (matches KMP ConnectedChoices).
class ConnectedChoiceRow<T> extends StatelessWidget {
  const ConnectedChoiceRow({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.containerColor,
  });

  final List<ChoiceOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final Color? containerColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final unselectedBg = containerColor ?? cs.surfaceContainerHigh;

    return Row(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: 2.5),
          Expanded(
            child: Builder(
              builder: (context) {
                final opt = options[i];
                final isSelected = opt.value == selected;
                final radius = isSelected
                    ? BorderRadius.circular(24)
                    : BorderRadius.horizontal(
                        left: Radius.circular(i == 0 ? 24 : 6),
                        right: Radius.circular(i == options.length - 1 ? 24 : 6),
                      );
                return Material(
                  color: isSelected ? cs.primary : unselectedBg,
                  borderRadius: radius,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    borderRadius: radius,
                    onTap: () => onSelect(opt.value),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 11,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (opt.icon != null) ...[
                            Icon(
                              opt.icon,
                              size: 16,
                              color: isSelected
                                  ? cs.onPrimary
                                  : cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              opt.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: isSelected
                                    ? cs.onPrimary
                                    : cs.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

class SettingsIconBadge extends StatelessWidget {
  const SettingsIconBadge({
    super.key,
    required this.icon,
    required this.color,
  });

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(icon, color: color, size: 20),
    );
  }
}
