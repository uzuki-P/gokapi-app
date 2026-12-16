import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/models.dart';

const double kSegmentGap = 2.5;
const double kOuterRadius = 20.0;
const double kInnerRadius = 4.0;

/// Subtle Material 3 Expressive hover/press scale animation (scales down slightly on hover/press).
class ExpressiveHoverScale extends StatefulWidget {
  const ExpressiveHoverScale({
    super.key,
    required this.child,
    this.hoverScale = 0.97,
    this.pressScale = 0.94,
  });

  final Widget child;
  final double hoverScale;
  final double pressScale;

  @override
  State<ExpressiveHoverScale> createState() => _ExpressiveHoverScaleState();
}

class _ExpressiveHoverScaleState extends State<ExpressiveHoverScale> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final target = _pressed
        ? widget.pressScale
        : (_hovered ? widget.hoverScale : 1.0);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: Listener(
        onPointerDown: (_) => setState(() => _pressed = true),
        onPointerUp: (_) => setState(() => _pressed = false),
        onPointerCancel: (_) => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: target,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}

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
      base = SizedBox(
        width: 48,
        height: 48,
        child: ClipRRect(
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
                      color: Colors.black.withValues(alpha: 0.65),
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
    return ScallopedBadge(
      size: 48,
      color: accent.withValues(alpha: 0.16),
      child: Icon(iconForCategory(file.category), color: lifted, size: 22),
    );
  }
}

/// Material 3 Expressive 12-lobe scalloped ("cookie") badge used for empty
/// states, file-type fallback icons, and feature callout headers.
class ScallopedBadge extends StatelessWidget {
  const ScallopedBadge({
    super.key,
    required this.size,
    required this.color,
    required this.child,
    this.lobes = 12,
  });

  final double size;
  final Color color;
  final Widget child;
  final int lobes;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ScallopedPainter(color: color, lobes: lobes),
        child: Center(child: child),
      ),
    );
  }
}

class _ScallopedPainter extends CustomPainter {
  const _ScallopedPainter({required this.color, required this.lobes});

  final Color color;
  final int lobes;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final maxR = math.min(cx, cy);
    final avgR = maxR * 0.91;
    final amp = maxR * 0.09;
    final steps = lobes * 12;
    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final theta = (i / steps) * math.pi * 2;
      final r = avgR + amp * math.cos(lobes * theta);
      final x = cx + r * math.cos(theta);
      final y = cy + r * math.sin(theta);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_ScallopedPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.lobes != lobes;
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
                return ExpressiveHoverScale(
                  child: Material(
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

/// Material 3 Expressive wavy/squiggly linear progress indicator.
class WavyLinearProgressIndicator extends StatefulWidget {
  const WavyLinearProgressIndicator({
    super.key,
    this.value,
    this.height = 12,
    this.strokeWidth = 3.5,
    this.amplitude = 3.0,
    this.wavelength = 22.0,
  });

  final double? value;
  final double height;
  final double strokeWidth;
  final double amplitude;
  final double wavelength;

  @override
  State<WavyLinearProgressIndicator> createState() =>
      _WavyLinearProgressIndicatorState();
}

class _WavyLinearProgressIndicatorState
    extends State<WavyLinearProgressIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => CustomPaint(
          painter: _WavyProgressPainter(
            progress: widget.value,
            phase: _controller.value * 2 * math.pi,
            activeColor: cs.primary,
            trackColor: cs.surfaceContainerHighest,
            strokeWidth: widget.strokeWidth,
            amplitude: widget.amplitude,
            wavelength: widget.wavelength,
          ),
        ),
      ),
    );
  }
}

class _WavyProgressPainter extends CustomPainter {
  _WavyProgressPainter({
    required this.progress,
    required this.phase,
    required this.activeColor,
    required this.trackColor,
    required this.strokeWidth,
    required this.amplitude,
    required this.wavelength,
  });

  final double? progress;
  final double phase;
  final Color activeColor;
  final Color trackColor;
  final double strokeWidth;
  final double amplitude;
  final double wavelength;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final activePaint = Paint()
      ..color = activeColor
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final frac = (progress ?? 0.45).clamp(0.0, 1.0);
    final activeEnd = size.width * frac;
    final gap = strokeWidth * 2;

    if (activeEnd + gap < size.width) {
      canvas.drawLine(
        Offset(activeEnd + gap, cy),
        Offset(size.width - strokeWidth / 2, cy),
        trackPaint,
      );
    }

    if (activeEnd <= strokeWidth) return;

    final path = Path();
    const step = 1.5;
    final startX = strokeWidth / 2;
    final endX = activeEnd - strokeWidth / 2;
    var first = true;
    for (double x = startX; x <= endX; x += step) {
      final y = cy + math.sin((x / wavelength) * 2 * math.pi - phase) * amplitude;
      if (first) {
        path.moveTo(x, y);
        first = false;
      } else {
        path.lineTo(x, y);
      }
    }
    if (!first) {
      final y =
          cy + math.sin((endX / wavelength) * 2 * math.pi - phase) * amplitude;
      path.lineTo(endX, y);
      canvas.drawPath(path, activePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WavyProgressPainter old) =>
      old.phase != phase ||
      old.progress != progress ||
      old.activeColor != activeColor ||
      old.trackColor != trackColor;
}
