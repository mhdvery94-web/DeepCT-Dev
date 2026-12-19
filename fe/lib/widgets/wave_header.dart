import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Organic deep-navy curved wave header used across Auth, Splash, Dashboards,
/// and compact viewer screens.
///
/// Animates height and wave control points smoothly when parameters change and
/// respects [MediaQuery.disableAnimationsOf].
class WaveHeader extends StatelessWidget {
  /// Total height of the header including the curved wave tail.
  final double height;

  /// Compact wave variant (~8% viewport height) for secondary/viewer screens.
  final bool compact;

  /// Content placed inside the deep-navy header region.
  final Widget? child;

  /// Inner padding around [child].
  final EdgeInsetsGeometry padding;

  const WaveHeader({
    super.key,
    this.height = 168,
    this.compact = false,
    this.child,
    this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 32),
  });

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final effectiveHeight = compact ? height.clamp(76.0, 108.0) : height;
    final curveDepth = compact ? 18.0 : 30.0;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: effectiveHeight),
      duration: disableAnim
          ? Duration.zero
          : const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
      builder: (context, animatedHeight, _) {
        return SizedBox(
          width: double.infinity,
          height: animatedHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Secondary translucent accent wave slightly below the main curve.
              Positioned.fill(
                child: CustomPaint(
                  painter: _SecondaryWavePainter(
                    curveDepth: curveDepth,
                    accentColor: AppColors.navySurface.withValues(alpha: 0.22),
                    crimsonGlow: AppColors.crimsonAccent.withValues(
                      alpha: 0.16,
                    ),
                  ),
                ),
              ),

              // Primary deep-navy clipped organic wave body.
              Positioned.fill(
                child: ClipPath(
                  clipper: _OrganicWaveClipper(curveDepth: curveDepth),
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppColors.navyPrimary, AppColors.navySurface],
                      ),
                    ),
                    child: Stack(
                      children: [
                        // Subtle geometric tomography rings watermark.
                        Positioned(
                          right: -36,
                          top: -42,
                          child: IgnorePointer(
                            child: CustomPaint(
                              size: const Size(176, 176),
                              painter: _TomographyGridPainter(),
                            ),
                          ),
                        ),
                        if (child != null)
                          Positioned.fill(
                            child: Padding(padding: padding, child: child),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OrganicWaveClipper extends CustomClipper<Path> {
  final double curveDepth;

  const _OrganicWaveClipper({required this.curveDepth});

  @override
  Path getClip(Size size) {
    final path = Path()
      ..lineTo(0, size.height - curveDepth)
      ..cubicTo(
        size.width * 0.24,
        size.height + curveDepth * 0.15,
        size.width * 0.62,
        size.height - curveDepth * 1.55,
        size.width,
        size.height - curveDepth * 0.45,
      )
      ..lineTo(size.width, 0)
      ..close();
    return path;
  }

  @override
  bool shouldReclip(covariant _OrganicWaveClipper oldClipper) =>
      oldClipper.curveDepth != curveDepth;
}

class _SecondaryWavePainter extends CustomPainter {
  final double curveDepth;
  final Color accentColor;
  final Color crimsonGlow;

  const _SecondaryWavePainter({
    required this.curveDepth,
    required this.accentColor,
    required this.crimsonGlow,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final backWave = Path()
      ..moveTo(0, size.height - curveDepth * 0.55)
      ..cubicTo(
        size.width * 0.30,
        size.height + curveDepth * 0.32,
        size.width * 0.72,
        size.height - curveDepth * 1.15,
        size.width,
        size.height - curveDepth * 0.15,
      )
      ..lineTo(size.width, 0)
      ..lineTo(0, 0)
      ..close();

    canvas.drawPath(backWave, Paint()..color = accentColor);

    final accentStroke = Path()
      ..moveTo(size.width * 0.54, size.height - curveDepth * 0.92)
      ..quadraticBezierTo(
        size.width * 0.78,
        size.height - curveDepth * 1.05,
        size.width,
        size.height - curveDepth * 0.40,
      );

    canvas.drawPath(
      accentStroke,
      Paint()
        ..color = crimsonGlow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(covariant _SecondaryWavePainter oldDelegate) =>
      oldDelegate.curveDepth != curveDepth ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.crimsonGlow != crimsonGlow;
}

class _TomographyGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.55, size.height * 0.48);
    final ringPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    for (final radius in const [28.0, 50.0, 74.0]) {
      canvas.drawCircle(center, radius, ringPaint);
    }

    final axisPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.05)
      ..strokeWidth = 1.0;

    canvas.drawLine(
      Offset(center.dx - 78, center.dy),
      Offset(center.dx + 78, center.dy),
      axisPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - 78),
      Offset(center.dx, center.dy + 78),
      axisPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Minimal geometric lens-node emblem with crimson accent scan line representing
/// tomographic imaging and neural interpolation.
class BrandEmblem extends StatelessWidget {
  final double size;
  final bool darkBackground;

  const BrandEmblem({
    super.key,
    this.size = 56,
    this.darkBackground = true,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _LensNodeEmblemPainter(darkBackground: darkBackground),
      ),
    );
  }
}

class _LensNodeEmblemPainter extends CustomPainter {
  final bool darkBackground;

  const _LensNodeEmblemPainter({required this.darkBackground});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.42;
    final strokeColor = darkBackground ? Colors.white : AppColors.navyPrimary;

    // Outer aperture circle
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = strokeColor.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.045,
    );

    // Inner lens ring
    canvas.drawCircle(
      center,
      r * 0.56,
      Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.05,
    );

    // Crimson horizontal beam / scan line across center
    canvas.drawLine(
      Offset(center.dx - r * 0.92, center.dy),
      Offset(center.dx + r * 0.92, center.dy),
      Paint()
        ..color = AppColors.crimsonAccent
        ..strokeCap = StrokeCap.round
        ..strokeWidth = size.width * 0.06,
    );

    // Center node
    canvas.drawCircle(
      center,
      size.width * 0.075,
      Paint()..color = AppColors.crimsonAccent,
    );

    // Orbital nodes (top & bottom)
    final nodePaint = Paint()..color = strokeColor;
    canvas.drawCircle(
      Offset(center.dx, center.dy - r),
      size.width * 0.055,
      nodePaint,
    );
    canvas.drawCircle(
      Offset(center.dx, center.dy + r),
      size.width * 0.055,
      nodePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _LensNodeEmblemPainter oldDelegate) =>
      oldDelegate.darkBackground != darkBackground;
}
