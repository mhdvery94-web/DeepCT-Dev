import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Animated brand emblem built from `assets/icon/app_icon.png`.
///
/// Combines a smooth continuous orbital spin of the concentric CT spiral rings,
/// a subtle floating levitation, a gentle breathing pulse, and an orbiting
/// crimson radar arc around the circular medallion. Respects
/// [MediaQuery.disableAnimationsOf] so reduced-motion environments and widget
/// tests render cleanly without hanging.
class AnimatedAppIcon extends StatefulWidget {
  /// Diameter of the inner circular medallion holding `app_icon.png`.
  final double size;

  /// Whether to draw the outer orbital radar ring & soft glow halo.
  final bool showOrbitalRing;

  /// Whether motion is enabled (can be turned off for tiny static icons).
  final bool animate;

  /// Whether the widget sits on a dark background (controls ring/glow colors).
  final bool darkBackground;

  const AnimatedAppIcon({
    super.key,
    this.size = 96,
    this.showOrbitalRing = true,
    this.animate = true,
    this.darkBackground = true,
  });

  @override
  State<AnimatedAppIcon> createState() => _AnimatedAppIconState();
}

class _AnimatedAppIconState extends State<AnimatedAppIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant AnimatedAppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final shouldRun = widget.animate && !MediaQuery.disableAnimationsOf(context);
    if (shouldRun) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim =
        !widget.animate || MediaQuery.disableAnimationsOf(context);
    final outerSize = widget.showOrbitalRing ? widget.size * 1.34 : widget.size;

    final medallion = Container(
      width: widget.size,
      height: widget.size,
      padding: EdgeInsets.all(widget.size * 0.08),
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(
          color: widget.darkBackground
              ? Colors.white.withValues(alpha: 0.9)
              : AppColors.borderSubtle,
          width: widget.size >= 60 ? 2.4 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.crimsonAccent.withValues(
              alpha: widget.darkBackground ? 0.28 : 0.14,
            ),
            blurRadius: widget.size * 0.28,
            spreadRadius: widget.size * 0.02,
          ),
        ],
      ),
      child: ClipOval(
        child: Image.asset(
          'assets/icon/app_icon.png',
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          semanticLabel: 'DeepCT-AI Icon',
        ),
      ),
    );

    if (disableAnim) {
      return SizedBox(
        width: outerSize,
        height: outerSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (widget.showOrbitalRing)
              CustomPaint(
                size: Size.square(outerSize),
                painter: _OrbitalRadarPainter(
                  progress: 0.12,
                  darkBackground: widget.darkBackground,
                ),
              ),
            medallion,
          ],
        ),
      );
    }

    return SizedBox(
      width: outerSize,
      height: outerSize,
      child: AnimatedBuilder(
        animation: _controller,
        child: medallion,
        builder: (context, child) {
          final t = _controller.value;
          final angle = t * 2 * math.pi;
          // Gentle vertical levitation & subtle breathing scale
          final dy = widget.showOrbitalRing
              ? math.sin(angle * 2) * (widget.size * 0.045)
              : 0.0;
          final scale = 1.0 + math.sin(angle * 2) * 0.032;

          return Transform.translate(
            offset: Offset(0, dy),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (widget.showOrbitalRing)
                  CustomPaint(
                    size: Size.square(outerSize),
                    painter: _OrbitalRadarPainter(
                      progress: t,
                      darkBackground: widget.darkBackground,
                    ),
                  ),
                Transform.scale(
                  scale: scale,
                  child: Transform.rotate(
                    angle: angle,
                    child: child,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _OrbitalRadarPainter extends CustomPainter {
  final double progress;
  final bool darkBackground;

  const _OrbitalRadarPainter({
    required this.progress,
    required this.darkBackground,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 4;
    final baseColor = darkBackground ? Colors.white : AppColors.navyPrimary;

    // Subtle pulsing outer aura ring
    final pulse = 0.5 + 0.5 * math.sin(progress * 4 * math.pi);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = baseColor.withValues(alpha: 0.14 + (pulse * 0.10))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // Sweeping crimson orbital arc rotating counter to the icon
    final arcStart = -progress * 2 * math.pi;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(
      rect,
      arcStart,
      math.pi * 0.55,
      false,
      Paint()
        ..color = AppColors.crimsonAccent.withValues(alpha: 0.88)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.6,
    );

    // Secondary crisp white/navy counter-arc on the opposite side
    canvas.drawArc(
      rect,
      arcStart + math.pi,
      math.pi * 0.35,
      false,
      Paint()
        ..color = baseColor.withValues(alpha: 0.48)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.8,
    );

    // Orbiting highlight node at the tip of the crimson arc
    final tipAngle = arcStart + math.pi * 0.55;
    final tip = Offset(
      center.dx + math.cos(tipAngle) * radius,
      center.dy + math.sin(tipAngle) * radius,
    );
    canvas.drawCircle(
      tip,
      3.6,
      Paint()..color = AppColors.crimsonAccent,
    );
  }

  @override
  bool shouldRepaint(covariant _OrbitalRadarPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.darkBackground != darkBackground;
}
