import 'package:flutter/material.dart';

import '../services/locale_provider.dart';
import '../theme/app_theme.dart';
import 'scale_tap_button.dart';

/// Dark charcoal (`#111827`) processing viewport with a sweeping white-core +
/// crimson-glow (`#C8102E`) horizontal laser line and animated 3-step pipeline
/// indicator (`Unggah Selesai` -> `Inferensi Model` -> `Menyusun Hasil`).
class ScanningLaserOverlay extends StatefulWidget {
  /// Optional background preview widget (e.g., CT projection preview or icon).
  final Widget? preview;

  /// Progress in `0.0 .. 1.0`.
  final double progress;

  /// Current pipeline step index: `0`, `1`, or `2`.
  final int activeStep;

  /// Label displayed above the progress bar (e.g., dataset filename).
  final String title;

  /// Secondary description text (e.g., transfer size or active model name).
  final String subtitle;

  /// Optional cancel callback wired to Dio's [CancelToken].
  final VoidCallback? onCancel;

  /// Optional live elapsed time label (e.g. `00:14`).
  final String? elapsedLabel;

  /// Optional estimated time remaining label (e.g. `~00:22`).
  final String? etaLabel;

  /// Optional live transfer/throughput detail (e.g. `12.4 / 20.0 MB · 2.1 MB/s`).
  final String? detailLabel;

  /// Step labels; defaults to the 3 localized scientific pipeline stages.
  final List<String>? steps;

  const ScanningLaserOverlay({
    super.key,
    this.preview,
    required this.progress,
    this.activeStep = 0,
    required this.title,
    required this.subtitle,
    this.onCancel,
    this.elapsedLabel,
    this.etaLabel,
    this.detailLabel,
    this.steps,
  });

  @override
  State<ScanningLaserOverlay> createState() => _ScanningLaserOverlayState();
}

class _ScanningLaserOverlayState extends State<ScanningLaserOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2100),
  );

  bool _loopStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _controller.stop();
      _controller.value = 0.5;
      _loopStarted = false;
    } else if (!_loopStarted) {
      _loopStarted = true;
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    final resolvedSteps = widget.steps ??
        [
          tr('Unggah Selesai', 'Upload Done'),
          tr('Inferensi Model', 'Model Inference'),
          tr('Menyusun Hasil', 'Building Output'),
        ];
    final pct = (widget.progress * 100).clamp(0, 100).toStringAsFixed(0);
    final clampedStep = widget.activeStep.clamp(0, resolvedSteps.length - 1);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.viewerDark,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.navySurface),
        boxShadow: [
          BoxShadow(
            color: AppColors.navyPrimary.withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Dark charcoal CT preview + sweeping laser line
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppRadius.card),
            ),
            child: SizedBox(
              height: 190,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  widget.preview ?? const _DefaultTomographyScanCanvas(),

                  // Corner reticle brackets for scientific framing
                  const IgnorePointer(
                    child: CustomPaint(painter: _ReticleFramePainter()),
                  ),

                  // Animated horizontal white-core + crimson-glow laser line
                  AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      return LayoutBuilder(
                        builder: (context, constraints) {
                          final y = _controller.value *
                              (constraints.maxHeight - 28);
                          return Stack(
                            children: [
                              Positioned(
                                top: y,
                                left: 0,
                                right: 0,
                                height: 28,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        AppColors.crimsonAccent.withValues(
                                          alpha: 0.0,
                                        ),
                                        AppColors.crimsonAccent.withValues(
                                          alpha: 0.42,
                                        ),
                                        AppColors.crimsonAccent.withValues(
                                          alpha: 0.0,
                                        ),
                                      ],
                                    ),
                                  ),
                                  child: Center(
                                    child: Container(
                                      height: 2,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        boxShadow: [
                                          BoxShadow(
                                            color: AppColors.crimsonAccent
                                                .withValues(alpha: 0.9),
                                            blurRadius: 10,
                                            spreadRadius: 1.5,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      );
                    },
                  ),

                  // Live status badge + tabular percentage
                  Positioned(
                    top: 12,
                    left: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.navyPrimary.withValues(alpha: 0.85),
                        borderRadius: AppRadius.pillBorder,
                        border: Border.all(
                          color: AppColors.crimsonAccent.withValues(alpha: 0.7),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.radar,
                            size: 13,
                            color: AppColors.crimsonAccent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            tr('PEMINDAIAN AKTIF', 'ACTIVE SCAN'),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: AppRadius.pillBorder,
                      ),
                      child: Text(
                        '$pct%',
                        style: AppTextStyles.tabular(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Progress bar, 3-step pipeline tracker, and optional cancel button
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  widget.subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: AppRadius.pillBorder,
                  child: LinearProgressIndicator(
                    value: widget.progress <= 0 ? null : widget.progress,
                    minHeight: 7,
                    backgroundColor: Colors.white.withValues(alpha: 0.12),
                    valueColor: const AlwaysStoppedAnimation(
                      AppColors.crimsonAccent,
                    ),
                  ),
                ),
                if (widget.elapsedLabel != null ||
                    widget.etaLabel != null ||
                    widget.detailLabel != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    key: const Key('upload-telemetry-strip'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: AppRadius.inputBorder,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (widget.elapsedLabel != null) ...[
                              const Icon(
                                Icons.timer_outlined,
                                size: 14,
                                color: AppColors.crimsonAccent,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                '${tr('Waktu', 'Elapsed')}: ${widget.elapsedLabel}',
                                style: AppTextStyles.tabular(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                            const Spacer(),
                            if (widget.etaLabel != null)
                              Text(
                                '${tr('Sisa', 'ETA')}: ${widget.etaLabel}',
                                style: AppTextStyles.tabular(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white.withValues(alpha: 0.82),
                                ),
                              ),
                          ],
                        ),
                        if (widget.detailLabel != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            widget.detailLabel!,
                            style: AppTextStyles.tabular(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.68),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // 3-step pipeline indicator
                Row(
                  children: [
                    for (var i = 0; i < resolvedSteps.length; i++) ...[
                      if (i > 0)
                        Expanded(
                          child: Container(
                            height: 2,
                            margin: const EdgeInsets.only(bottom: 18),
                            color: i <= clampedStep
                                ? AppColors.crimsonAccent
                                : Colors.white.withValues(alpha: 0.15),
                          ),
                        ),
                      _StepDot(
                        label: resolvedSteps[i],
                        completed: i < clampedStep,
                        active: i == clampedStep,
                      ),
                    ],
                  ],
                ),

                if (widget.onCancel != null) ...[
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ScaleTapButton(
                      onTap: widget.onCancel,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.crimsonAccent.withValues(
                            alpha: 0.16,
                          ),
                          borderRadius: AppRadius.buttonBorder,
                          border: Border.all(
                            color: AppColors.crimsonAccent.withValues(
                              alpha: 0.6,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              tr('Batalkan Proses', 'Cancel Process'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepDot extends StatelessWidget {
  final String label;
  final bool completed;
  final bool active;

  const _StepDot({
    required this.label,
    required this.completed,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = completed
        ? AppColors.statusSuccess
        : (active ? AppColors.crimsonAccent : AppColors.viewerSurface);

    return SizedBox(
      width: 84,
      child: Column(
        children: [
          AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: bgColor,
              shape: BoxShape.circle,
              border: Border.all(
                color: active || completed
                    ? Colors.white.withValues(alpha: 0.85)
                    : Colors.white.withValues(alpha: 0.2),
                width: 1.5,
              ),
            ),
            child: Icon(
              completed
                  ? Icons.check
                  : (active ? Icons.memory : Icons.circle_outlined),
              size: 13,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: active || completed
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: active || completed
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.55),
            ),
          ),
        ],
      ),
    );
  }
}

class _DefaultTomographyScanCanvas extends StatelessWidget {
  const _DefaultTomographyScanCanvas();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment.center,
          radius: 0.9,
          colors: [AppColors.navySurface, AppColors.viewerDark],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.biotech_outlined,
          size: 72,
          color: Colors.white.withValues(alpha: 0.22),
        ),
      ),
    );
  }
}

class _ReticleFramePainter extends CustomPainter {
  const _ReticleFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    const m = 10.0;
    const len = 18.0;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(m, m + len)
        ..lineTo(m, m)
        ..lineTo(m + len, m),
      paint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(size.width - m - len, m)
        ..lineTo(size.width - m, m)
        ..lineTo(size.width - m, m + len),
      paint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(m, size.height - m - len)
        ..lineTo(m, size.height - m)
        ..lineTo(m + len, size.height - m),
      paint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(size.width - m - len, size.height - m)
        ..lineTo(size.width - m, size.height - m)
        ..lineTo(size.width - m, size.height - m - len),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
