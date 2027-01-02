import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'theme/app_theme.dart';
import 'services/app_installer.dart';
import 'services/app_update.dart';
import 'services/auth_provider.dart';
import 'services/connection_monitor.dart';
import 'services/locale_provider.dart';
import 'screens/landing/landing_page.dart';
import 'screens/admin/admin_shell.dart';
import 'screens/user/user_shell.dart';
import 'screens/auth/access_denied_screen.dart';
import 'screens/auth/password_gate.dart';
import 'screens/auth/splash_screen.dart';
import 'widgets/app_update_dialog.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Status bar strip uses Deep Navy (`AppTheme.systemBar`), so light status bar
  // icons keep clock and battery indicators crisp and readable.
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light, // Android
      statusBarBrightness: Brightness.dark, // iOS
    ),
  );

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  /// Whether to run the startup `BRIN -> DeepCT-AI` animated splash before
  /// revealing the initial destination. Defaults to `true` in production;
  /// layout-only tests may pass `false` to jump straight to [LandingPage].
  final bool showIntro;

  const MyApp({super.key, this.showIntro = true});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => LocaleProvider()..load()),
      ],
      child: MaterialApp(
        title: 'DeepCT-AI · BRIN Platform',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          final baseScale = mq.textScaler.scale(14) / 14;
          final boosted = (baseScale * 1.10).clamp(1.08, 1.65);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(boosted)),
            child: _SystemBarStrip(child: child),
          );
        },
        home: AppInitializer(showIntro: showIntro),
      ),
    );
  }
}

/// Gives the system status bar a strip of its own, distinct from the screen
/// underneath it (mandatory on Android 15/16 targeting SDK 35+).
class _SystemBarStrip extends StatelessWidget {
  final Widget? child;

  const _SystemBarStrip({required this.child});

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).top;

    if (inset <= 0 || child == null) return child ?? const SizedBox.shrink();

    return Column(
      children: [
        Container(height: inset, color: AppTheme.systemBar),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child!,
          ),
        ),
      ],
    );
  }
}

class AppInitializer extends StatefulWidget {
  final bool showIntro;

  const AppInitializer({super.key, this.showIntro = true});

  @override
  State<AppInitializer> createState() => _AppInitializerState();
}

class _AppInitializerState extends State<AppInitializer>
    with WidgetsBindingObserver {
  late bool _introDone;
  bool _authChecked = false;
  Timer? _introFailsafe;

  @override
  void initState() {
    super.initState();
    _introDone = !widget.showIntro;
    if (widget.showIntro) {
      // Hard failsafe so OEM animation throttling or battery saver can never
      // leave the app trapped on the splash loading screen.
      _introFailsafe = Timer(
        const Duration(milliseconds: 3500),
        _onIntroComplete,
      );
    }
    ConnectionMonitor.instance.start();
    _checkAuthStatus();
    if (AppUpdate.supported) {
      WidgetsBinding.instance.addObserver(this);
      _checkForUpdate();
    }
  }

  @override
  void dispose() {
    _introFailsafe?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkForUpdate();
  }

  Future<void> _checkForUpdate() async {
    final update = AppUpdate.instance;
    await update.check();
    if (update.latest != null && !update.updateAvailable) {
      AppInstaller.instance.cleanUp();
    }
    _announceUpdate();
  }

  /// Waits for the splash to finish, so the dialog lands on a usable screen.
  void _announceUpdate() {
    if (!mounted || !_introDone || !_authChecked) return;
    final release = AppUpdate.instance.takeAnnouncement();
    if (release != null) showAppUpdateDialog(context, release);
  }

  Future<void> _checkAuthStatus() async {
    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      await authProvider.checkAuthStatus().timeout(const Duration(seconds: 6));
    } catch (_) {
      // Never block entry on a failed or timed-out startup auth probe.
    } finally {
      if (mounted) {
        setState(() => _authChecked = true);
        _announceUpdate();
      }
    }
  }

  void _onIntroComplete() {
    _introFailsafe?.cancel();
    if (!mounted || _introDone) return;
    setState(() => _introDone = true);
    _announceUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return Consumer<AuthProvider>(
      builder: (context, authProvider, _) {
        final Widget screen;
        if (!_introDone || !_authChecked) {
          screen = SplashScreen(
            key: const ValueKey('app-splash'),
            onComplete: _onIntroComplete,
          );
        } else if (authProvider.isLoggedIn) {
          final user = authProvider.user;
          if (user != null && !user.isActive) {
            screen = const AccessDeniedScreen(key: ValueKey('app-denied'));
          } else {
            screen = PasswordGate(
              key: const ValueKey('app-console'),
              child: authProvider.isAdmin
                  ? const AdminShell()
                  : const UserShell(),
            );
          }
        } else {
          screen = const LandingPage(key: ValueKey('app-landing'));
        }

        if (!widget.showIntro || disableAnim) {
          return screen;
        }

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 380),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: screen,
        );
      },
    );
  }
}
