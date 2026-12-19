import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Pressable wrapper applying a subtle 0.97 scale micro-interaction and light
/// haptic feedback while respecting [MediaQuery.disableAnimationsOf].
class ScaleTapButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius borderRadius;
  final double pressedScale;
  final bool enableHaptics;

  const ScaleTapButton({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius = AppRadius.buttonBorder,
    this.pressedScale = 0.97,
    this.enableHaptics = true,
  });

  @override
  State<ScaleTapButton> createState() => _ScaleTapButtonState();
}

class _ScaleTapButtonState extends State<ScaleTapButton> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onTap != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled
          ? (_) {
              _setPressed(true);
              if (widget.enableHaptics) {
                HapticFeedback.lightImpact();
              }
            }
          : null,
      onTapUp: enabled ? (_) => _setPressed(false) : null,
      onTapCancel: enabled ? () => _setPressed(false) : null,
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: (_pressed && !disableAnim) ? widget.pressedScale : 1.0,
        duration: disableAnim
            ? Duration.zero
            : const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Animates a numeric count or percentage from zero to [value] over ~350 ms
/// with tabular figures (`FontFeature.tabularFigures()`).
class AnimatedCountText extends StatelessWidget {
  final num value;
  final String suffix;
  final String prefix;
  final int fractionDigits;
  final TextStyle? style;
  final Duration duration;

  const AnimatedCountText({
    super.key,
    required this.value,
    this.prefix = '',
    this.suffix = '',
    this.fractionDigits = 0,
    this.style,
    this.duration = const Duration(milliseconds: 350),
  });

  String _format(double v) {
    final number = fractionDigits > 0
        ? v.toStringAsFixed(fractionDigits)
        : v.round().toString();
    return '$prefix$number$suffix';
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final resolvedStyle = (style ?? AppTextStyles.metric()).copyWith(
      fontFeatures: AppTextStyles.tabularFeatures,
    );

    if (disableAnim) {
      return Text(_format(value.toDouble()), style: resolvedStyle);
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: value.toDouble()),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, current, _) => Text(
        _format(current),
        style: resolvedStyle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Animated sliding pill tab bar for status filters (`Semua`, `Selesai`,
/// `Proses`, `Gagal`).
class SlidingFilterPills extends StatelessWidget {
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const SlidingFilterPills({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final count = labels.length;
    final clampedIndex = selectedIndex.clamp(0, count - 1);

    return Container(
      height: 42,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.pillBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slotWidth = constraints.maxWidth / count;

          return Stack(
            children: [
              AnimatedPositioned(
                duration: disableAnim
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: clampedIndex * slotWidth,
                top: 0,
                bottom: 0,
                width: slotWidth,
                child: Container(
                  decoration: const BoxDecoration(
                    color: AppColors.navyPrimary,
                    borderRadius: AppRadius.pillBorder,
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < count; i++)
                    Expanded(
                      child: InkWell(
                        borderRadius: AppRadius.pillBorder,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onChanged(i);
                        },
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: disableAnim
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: i == clampedIndex
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: i == clampedIndex
                                  ? Colors.white
                                  : AppColors.textMuted,
                            ),
                            child: Text(
                              labels[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Subtle single-shot fade + slight upward slide entrance for dashboard cards
/// and action tiles. Falls back instantly when animations are disabled.
class StaggeredEntrance extends StatelessWidget {
  final int index;
  final Widget child;

  const StaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;

    final delayMs = (index * 45).clamp(0, 270);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: 280 + delayMs),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) {
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 12),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}
