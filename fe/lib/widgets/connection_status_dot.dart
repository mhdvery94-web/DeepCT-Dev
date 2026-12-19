import 'package:flutter/material.dart';

import '../services/connection_monitor.dart';
import '../services/locale_provider.dart';

/// Minimalist color-only server connection indicator:
/// - Green: connected
/// - Yellow (pulsing): reconnecting / checking
/// - Red: disconnected
///
/// Tapping triggers an immediate reachability re-check.
class ConnectionStatusDot extends StatefulWidget {
  final ConnectionMonitor? monitor;
  final bool darkBackground;
  final double size;

  const ConnectionStatusDot({
    super.key,
    this.monitor,
    this.darkBackground = true,
    this.size = 11,
  });

  @override
  State<ConnectionStatusDot> createState() => _ConnectionStatusDotState();
}

class _ConnectionStatusDotState extends State<ConnectionStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  ConnectionMonitor get _monitor => widget.monitor ?? ConnectionMonitor.instance;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _monitor.start();
    _monitor.stateNotifier.addListener(_syncPulse);
    _syncPulse();
  }

  void _syncPulse() {
    if (!mounted) return;
    if (_monitor.state == ServerConnectionState.reconnecting) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      _pulseController.stop();
      _pulseController.value = 0;
    }
  }

  @override
  void didUpdateWidget(covariant ConnectionStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.monitor != widget.monitor) {
      (oldWidget.monitor ?? ConnectionMonitor.instance).stateNotifier
          .removeListener(_syncPulse);
      _monitor.stateNotifier.addListener(_syncPulse);
      _syncPulse();
    }
  }

  @override
  void dispose() {
    _monitor.stateNotifier.removeListener(_syncPulse);
    _pulseController.dispose();
    super.dispose();
  }

  Color _dotColor(ServerConnectionState state) {
    switch (state) {
      case ServerConnectionState.connected:
        return const Color(0xFF22C55E); // Green
      case ServerConnectionState.reconnecting:
        return const Color(0xFFF59E0B); // Yellow / Amber
      case ServerConnectionState.disconnected:
        return const Color(0xFFEF4444); // Red
    }
  }

  String _tooltipLabel(BuildContext context, ServerConnectionState state) {
    final isId = LocaleProvider.isIndonesian(context);
    switch (state) {
      case ServerConnectionState.connected:
        return isId ? 'Terkoneksi ke server' : 'Connected to server';
      case ServerConnectionState.reconnecting:
        return isId ? 'Menghubungkan ulang…' : 'Reconnecting…';
      case ServerConnectionState.disconnected:
        return isId
            ? 'Koneksi terputus (ketuk untuk coba lagi)'
            : 'Disconnected (tap to retry)';
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return ValueListenableBuilder<ServerConnectionState>(
      valueListenable: _monitor.stateNotifier,
      builder: (context, status, _) {
        final color = _dotColor(status);
        final label = _tooltipLabel(context, status);
        final ringBorder = widget.darkBackground
            ? Colors.white.withValues(alpha: 0.28)
            : Colors.black.withValues(alpha: 0.12);

        return Tooltip(
          message: label,
          child: Semantics(
            label: label,
            button: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _monitor.checkNow(showReconnecting: true),
              child: SizedBox(
                width: 28,
                height: 28,
                child: Center(
                  child: AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, child) {
                      final pulsing =
                          status == ServerConnectionState.reconnecting &&
                          !disableAnim;
                      final glowAlpha = pulsing
                          ? 0.20 + (_pulseController.value * 0.45)
                          : 0.35;
                      final glowSpread = pulsing
                          ? 1.5 + (_pulseController.value * 3.0)
                          : 2.0;

                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: widget.size,
                        height: widget.size,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color,
                          border: Border.all(color: ringBorder, width: 1.2),
                          boxShadow: [
                            BoxShadow(
                              color: color.withValues(alpha: glowAlpha),
                              blurRadius: 6,
                              spreadRadius: glowSpread,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
