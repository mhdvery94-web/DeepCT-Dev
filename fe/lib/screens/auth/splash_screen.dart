import 'dart:async';
import 'package:flutter/material.dart';

import '../../services/locale_provider.dart';
import '../../theme/app_theme.dart';

/// Animated startup loading screen shown before entering the main screen.
///
/// Sequence (centered in the viewport):
/// 1. Official BRIN mark + bold **`BRIN`** wordmark fade and scale in first.
/// 2. Crimson accent rule expands below **`BRIN`**.
/// 3. **`DeepCT-AI`** types out cleanly letter by letter with a subtle blinking
///    cursor underneath **`BRIN`**.
/// 4. Smooth loading bar completes and notifies [onComplete] so the app enters
///    the landing page (or active researcher/admin console).
class SplashScreen extends StatefulWidget {
  /// Invoked once when the intro loading animation completes.
  final VoidCallback? onComplete;

  /// Total duration of the intro animation sequence.
  final Duration duration;

  const SplashScreen({
    super.key,
    this.onComplete,
    this.duration = const Duration(milliseconds: 2400),
  });

  static const String brandTitle = 'BRIN';
  static const String appWordmark = 'DeepCT-AI';

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _failsafeTimer;
  bool _completedNotified = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _notifyComplete();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;

    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notifyComplete();
      });
    } else {
      _failsafeTimer = Timer(
        widget.duration + const Duration(milliseconds: 800),
        _notifyComplete,
      );
      _controller.forward();
    }
  }

  void _notifyComplete() {
    _failsafeTimer?.cancel();
    if (_completedNotified) return;
    _completedNotified = true;
    widget.onComplete?.call();
  }

  @override
  void dispose() {
    _failsafeTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.navyPrimary,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.navyPrimary,
              AppColors.navySurface,
              AppColors.viewerDark,
            ],
          ),
        ),
        child: SafeArea(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value;

              // Phase 1 (0.00 -> 0.30): BRIN emblem + "BRIN" appear first
              final brinProgress = Curves.easeOutCubic.transform(
                (t / 0.30).clamp(0.0, 1.0),
              );

              // Accent divider expands (0.24 -> 0.38)
              final lineProgress = Curves.easeOutCubic.transform(
                ((t - 0.24) / 0.14).clamp(0.0, 1.0),
              );

              // Phase 2 (0.34 -> 0.80): "DeepCT-AI" appears letter by letter
              final typingT = ((t - 0.34) / 0.46).clamp(0.0, 1.0);
              const fullText = SplashScreen.appWordmark;
              final visibleChars = (typingT * fullText.length)
                  .floor()
                  .clamp(0, fullText.length);
              final typedWordmark = fullText.substring(0, visibleChars);
              final isTypingActive = t >= 0.32 && t < 0.90;
              final cursorVisible =
                  isTypingActive && ((t * 16).floor().isEven || visibleChars < fullText.length);

              // Phase 3 (0.76 -> 1.00): subtitle & loading bar settle
              final subtitleOpacity = Curves.easeOut.transform(
                ((t - 0.72) / 0.20).clamp(0.0, 1.0),
              );

              return Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Spacer(),

                      // BRIN logo + BRIN text (appears FIRST)
                      Opacity(
                        opacity: brinProgress,
                        child: Transform.translate(
                          offset: Offset(0, (1 - brinProgress) * 18),
                          child: Transform.scale(
                            scale: 0.90 + (brinProgress * 0.10),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 68,
                                  height: 68,
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.crimsonAccent
                                            .withValues(alpha: 0.25),
                                        blurRadius: 22,
                                        spreadRadius: 1,
                                      ),
                                    ],
                                  ),
                                  child: Image.asset(
                                    'assets/branding/brin_logo.png',
                                    fit: BoxFit.contain,
                                    semanticLabel: 'Logo BRIN',
                                  ),
                                ),
                                const SizedBox(height: 20),
                                Text(
                                  SplashScreen.brandTitle,
                                  key: const Key('splash-brin-text'),
                                  style: AppTextStyles.urbanist(
                                    fontSize: 38,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    letterSpacing: 6.0,
                                    height: 1.05,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 12),

                      // Expanding crimson bar between BRIN and DeepCT-AI
                      Container(
                        width: 56 * lineProgress,
                        height: 3.2,
                        decoration: const BoxDecoration(
                          color: AppColors.crimsonAccent,
                          borderRadius: AppRadius.pillBorder,
                        ),
                      ),

                      const SizedBox(height: 14),

                      // "DeepCT-AI" revealed letter by letter underneath BRIN
                      SizedBox(
                        height: 40,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              typedWordmark,
                              key: const Key('splash-deepct-text'),
                              style: AppTextStyles.outfit(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                color: Colors.white.withValues(alpha: 0.96),
                                letterSpacing: 1.6,
                              ),
                            ),
                            AnimatedOpacity(
                              opacity: cursorVisible ? 1.0 : 0.0,
                              duration: const Duration(milliseconds: 90),
                              child: Container(
                                width: 2.5,
                                height: 24,
                                margin: const EdgeInsets.only(left: 3),
                                decoration: const BoxDecoration(
                                  color: AppColors.crimsonAccent,
                                  borderRadius: AppRadius.pillBorder,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 10),

                      Opacity(
                        opacity: subtitleOpacity,
                        child: Text(
                          LocaleProvider.tr(
                            context,
                            id: 'Platform Prediksi Citra Riset BRIN',
                            en: 'BRIN Research CT Prediction Platform',
                          ),
                          textAlign: TextAlign.center,
                          style: AppTextStyles.avenirNext(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                            color: Colors.white.withValues(alpha: 0.76),
                          ),
                        ),
                      ),

                      const SizedBox(height: 28),

                      // Slim animated loading progress bar
                      SizedBox(
                        width: 156,
                        child: ClipRRect(
                          borderRadius: AppRadius.pillBorder,
                          child: LinearProgressIndicator(
                            value: t.clamp(0.05, 1.0),
                            minHeight: 3.5,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.14,
                            ),
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              AppColors.crimsonAccent,
                            ),
                          ),
                        ),
                      ),

                      const Spacer(),

                      Text(
                        'Badan Riset dan Inovasi Nasional · DeepCT-AI',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.outfit(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.54),
                          letterSpacing: 0.6,
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
