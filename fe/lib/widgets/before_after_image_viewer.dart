import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/locale_provider.dart';
import '../theme/app_theme.dart';

/// Interactive dark charcoal (`#111827`) before/after comparison viewer with
/// pinch-to-zoom & pan (`InteractiveViewer`), draggable vertical split divider
/// (`Asli` / `Hasil`), and a one-time subtle hint wiggle (`50% -> 42% -> 50%`)
/// on first render.
///
/// If [afterImage] is null, gracefully falls back to single-image inspection
/// with optional [singleModeBadge] metadata overlay.
class BeforeAfterImageViewer extends StatefulWidget {
  /// Original input image (left side of split).
  final Widget beforeImage;

  /// Model-generated / restored image (right side of split). Null enables
  /// single-image fallback mode.
  final Widget? afterImage;

  /// Left-side pill label (defaults to localized `Asli` / `Original`).
  final String? beforeLabel;

  /// Right-side pill label (defaults to localized `Hasil` / `Output`).
  final String? afterLabel;

  /// Optional pill shown when [afterImage] is null.
  final String? singleModeBadge;

  /// Initial split ratio in `0.1 .. 0.9`.
  final double initialSplit;

  /// Optional height constraint; defaults to expanding to parent bounds.
  final double? height;

  const BeforeAfterImageViewer({
    super.key,
    required this.beforeImage,
    this.afterImage,
    this.beforeLabel,
    this.afterLabel,
    this.singleModeBadge,
    this.initialSplit = 0.5,
    this.height,
  });

  @override
  State<BeforeAfterImageViewer> createState() => _BeforeAfterImageViewerState();
}

class _BeforeAfterImageViewerState extends State<BeforeAfterImageViewer>
    with SingleTickerProviderStateMixin {
  late double _split = widget.initialSplit.clamp(0.1, 0.9);
  bool _userDragged = false;
  bool _wiggleScheduled = false;
  final TransformationController _transform = TransformationController();

  late final AnimationController _hintController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  late final Animation<double> _hintTween = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 0.50,
        end: 0.42,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 50,
    ),
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 0.42,
        end: 0.50,
      ).chain(CurveTween(curve: Curves.easeInOut)),
      weight: 50,
    ),
  ]).animate(_hintController);

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransformChanged);
    _hintController.addListener(() {
      if (!_userDragged && mounted) {
        setState(() => _split = _hintTween.value);
      }
    });
  }

  void _onTransformChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_wiggleScheduled &&
        widget.afterImage != null &&
        !MediaQuery.disableAnimationsOf(context)) {
      _wiggleScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _userDragged) return;
        _hintController.forward(from: 0);
      });
    }
  }

  @override
  void dispose() {
    _transform.removeListener(_onTransformChanged);
    _transform.dispose();
    _hintController.dispose();
    super.dispose();
  }

  void _updateSplitFromLocalDx(double dx, double totalWidth) {
    if (totalWidth <= 0) return;
    if (!_userDragged) {
      _userDragged = true;
      _hintController.stop();
      HapticFeedback.selectionClick();
    }
    setState(() {
      _split = (dx / totalWidth).clamp(0.06, 0.94);
    });
  }

  @override
  Widget build(BuildContext context) {
    final child = Container(
      height: widget.height,
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.viewerDark,
        borderRadius: AppRadius.cardBorder,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      clipBehavior: Clip.antiAlias,
      child: widget.afterImage == null
          ? _buildSingleMode()
          : _buildSplitMode(),
    );

    return child;
  }

  Widget _buildSingleMode() {
    return Stack(
      fit: StackFit.expand,
      children: [
        InteractiveViewer(
          minScale: 1.0,
          maxScale: 6.0,
          child: Center(child: widget.beforeImage),
        ),
        if (widget.singleModeBadge != null)
          Positioned(
            top: 12,
            left: 12,
            child: _ViewerPill(
              label: widget.singleModeBadge!,
              accent: AppColors.crimsonAccent,
            ),
          ),
      ],
    );
  }

  Widget _buildSplitMode() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final dividerX = width * _split;
        // Convert viewport dividerX into InteractiveViewer child coordinates so
        // the clip seam stays locked to the handle under any zoom/pan level.
        final m = _transform.value;
        final scale = m.getMaxScaleOnAxis();
        final tx = m.storage[12];
        final childClipX = scale > 0
            ? ((dividerX - tx) / scale).clamp(0.0, width)
            : dividerX;

        return Stack(
          fit: StackFit.expand,
          children: [
            // Zoomable & pannable synchronized before/after composition.
            InteractiveViewer(
              transformationController: _transform,
              minScale: 1.0,
              maxScale: 6.0,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Base layer: After / Hasil (right side)
                  Positioned.fill(child: Center(child: widget.afterImage!)),
                  // Clipped top layer: Before / Asli (left side up to childClipX)
                  Positioned.fill(
                    child: ClipRect(
                      clipper: _HorizontalSplitClipper(clipWidth: childClipX),
                      child: Center(child: widget.beforeImage),
                    ),
                  ),
                ],
              ),
            ),

            // Vertical divider line + draggable center handle
            Positioned(
              left: (dividerX - 24).clamp(0.0, (width - 48).clamp(0.0, width)),
              top: 0,
              bottom: 0,
              width: 48,
              child: GestureDetector(
                key: const Key('before-after-handle'),
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (_) {
                  if (!_userDragged) {
                    _userDragged = true;
                    _hintController.stop();
                  }
                  HapticFeedback.lightImpact();
                },
                onHorizontalDragUpdate: (details) {
                  final box = context.findRenderObject() as RenderBox?;
                  if (box == null) return;
                  final local = box.globalToLocal(details.globalPosition);
                  _updateSplitFromLocalDx(local.dx, width);
                },
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 2,
                      color: Colors.white.withValues(alpha: 0.92),
                    ),
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: AppColors.navyPrimary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.crimsonAccent,
                          width: 2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.compare_arrows_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Top-left "Asli" / "Original" label
            Positioned(
              top: 12,
              left: 12,
              child: IgnorePointer(
                child: _ViewerPill(
                  label: widget.beforeLabel ??
                      LocaleProvider.tr(context, id: 'Asli', en: 'Original'),
                  accent: Colors.white70,
                ),
              ),
            ),

            // Top-right "Hasil" / "Output" label
            Positioned(
              top: 12,
              right: 12,
              child: IgnorePointer(
                child: _ViewerPill(
                  label: widget.afterLabel ??
                      LocaleProvider.tr(context, id: 'Hasil', en: 'Output'),
                  accent: AppColors.crimsonAccent,
                ),
              ),
            ),

            // Subtle bottom hint pill
            Positioned(
              bottom: 10,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: AppRadius.pillBorder,
                    ),
                    child: Text(
                      LocaleProvider.tr(
                        context,
                        id: 'Geser pemisah · Cubit untuk perbesar',
                        en: 'Drag divider · Pinch to zoom',
                      ),
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.white.withValues(alpha: 0.78),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HorizontalSplitClipper extends CustomClipper<Rect> {
  final double clipWidth;

  const _HorizontalSplitClipper({required this.clipWidth});

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, clipWidth.clamp(0.0, size.width), size.height);

  @override
  bool shouldReclip(covariant _HorizontalSplitClipper oldClipper) =>
      oldClipper.clipWidth != clipWidth;
}

class _ViewerPill extends StatelessWidget {
  final String label;
  final Color accent;

  const _ViewerPill({required this.label, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.navyPrimary.withValues(alpha: 0.85),
        borderRadius: AppRadius.pillBorder,
        border: Border.all(color: accent.withValues(alpha: 0.65)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}
