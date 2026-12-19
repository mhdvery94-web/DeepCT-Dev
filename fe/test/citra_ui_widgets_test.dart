import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:fe/models/user_model.dart';
import 'package:fe/screens/auth/access_denied_screen.dart';
import 'package:fe/screens/auth/login_page.dart';
import 'package:fe/screens/auth/password_gate.dart';
import 'package:fe/screens/auth/splash_screen.dart';
import 'package:fe/services/auth_provider.dart';
import 'package:fe/theme/app_theme.dart';
import 'package:fe/widgets/animated_app_icon.dart';
import 'package:fe/widgets/before_after_image_viewer.dart';
import 'package:fe/widgets/curved_bottom_nav_bar.dart';
import 'package:fe/widgets/scale_tap_button.dart';
import 'package:fe/widgets/scanning_laser_overlay.dart';
import 'package:fe/widgets/wave_header.dart';

class _StubAuthProvider extends AuthProvider {
  _StubAuthProvider(this._stubUser);

  final UserModel? _stubUser;

  @override
  UserModel? get user => _stubUser;
}

Widget _wrap(Widget child, {bool disableAnimations = false}) {
  return MediaQuery(
    data: MediaQueryData(
      size: const Size(390, 844),
      disableAnimations: disableAnimations,
    ),
    child: MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('WaveHeader & BrandEmblem', () {
    testWidgets('renders normal and compact modes cleanly', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const Column(
            children: [
              WaveHeader(
                height: 160,
                child: Row(
                  children: [
                    BrandEmblem(size: 36),
                    SizedBox(width: 8),
                    Text('CITRA AI'),
                  ],
                ),
              ),
              WaveHeader(height: 90, compact: true),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WaveHeader), findsNWidgets(2));
      expect(find.byType(BrandEmblem), findsOneWidget);
      expect(find.text('CITRA AI'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ScanningLaserOverlay', () {
    testWidgets('displays 3-step indicator, progress, and fires cancel', (
      tester,
    ) async {
      var cancelled = false;
      await tester.pumpWidget(
        _wrap(
          ScanningLaserOverlay(
            progress: 0.64,
            activeStep: 1,
            title: 'neutron_sample.zip',
            subtitle: 'Mengunggah dataset…',
            elapsedLabel: '00:12',
            etaLabel: '~00:08',
            detailLabel: '12.0 / 20.0 MB · 1.5 MB/s',
            onCancel: () => cancelled = true,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pump();

      expect(find.text('64%'), findsOneWidget);
      expect(find.byKey(const Key('upload-telemetry-strip')), findsOneWidget);
      expect(find.text('Waktu: 00:12'), findsOneWidget);
      expect(find.text('Sisa: ~00:08'), findsOneWidget);
      expect(find.text('Unggah Selesai'), findsOneWidget);
      expect(find.text('Inferensi Model'), findsOneWidget);
      expect(find.text('Menyusun Hasil'), findsOneWidget);

      await tester.tap(find.text('Batalkan Proses'));
      await tester.pump();

      expect(cancelled, isTrue);
    });
  });

  group('BeforeAfterImageViewer', () {
    testWidgets('supports split drag and single-image fallback', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            height: 300,
            child: BeforeAfterImageViewer(
              beforeImage: ColoredBox(color: Colors.grey),
              afterImage: ColoredBox(color: Colors.blueGrey),
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pump();

      expect(find.text('Asli'), findsOneWidget);
      expect(find.text('Hasil'), findsOneWidget);
      expect(find.byKey(const Key('before-after-handle')), findsOneWidget);

      await tester.drag(
        find.byKey(const Key('before-after-handle')),
        const Offset(-60, 0),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Single-image fallback mode
      await tester.pumpWidget(
        _wrap(
          const SizedBox(
            height: 300,
            child: BeforeAfterImageViewer(
              beforeImage: ColoredBox(color: Colors.grey),
              singleModeBadge: 'CITRA ASLI',
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pump();

      expect(find.text('CITRA ASLI'), findsOneWidget);
      expect(find.byKey(const Key('before-after-handle')), findsNothing);
    });
  });

  group('CurvedBottomNavBar & micro-interactions', () {
    testWidgets('routes tab taps, unread badges, and center FAB', (
      tester,
    ) async {
      var selected = 0;
      var fabTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              bottomNavigationBar: CurvedBottomNavBar(
                items: const [
                  CurvedNavItem(
                    label: 'Beranda',
                    icon: Icons.home_outlined,
                    activeIcon: Icons.home_rounded,
                  ),
                  CurvedNavItem(
                    label: 'Riwayat',
                    icon: Icons.folder_outlined,
                    activeIcon: Icons.folder_rounded,
                  ),
                  CurvedNavItem(
                    label: 'Aktivitas',
                    icon: Icons.timeline_outlined,
                    activeIcon: Icons.timeline_rounded,
                  ),
                  CurvedNavItem(
                    label: 'Pesan',
                    icon: Icons.forum_outlined,
                    activeIcon: Icons.forum_rounded,
                    badge: 3,
                  ),
                ],
                selectedIndex: selected,
                onItemSelected: (i) => setState(() => selected = i),
                onCenterFabTap: () => fabTapped = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('3'), findsOneWidget);

      await tester.tap(find.text('Riwayat'));
      await tester.pumpAndSettle();
      expect(selected, 1);

      await tester.tap(find.byKey(const Key('curved-nav-fab')));
      await tester.pumpAndSettle();
      expect(fabTapped, isTrue);
    });

    testWidgets('SlidingFilterPills and AnimatedCountText update cleanly', (
      tester,
    ) async {
      var filter = 0;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                const AnimatedCountText(value: 42, suffix: ' sesi'),
                const SizedBox(height: 12),
                SlidingFilterPills(
                  labels: const ['Semua', 'Selesai', 'Proses', 'Gagal'],
                  selectedIndex: filter,
                  onChanged: (i) => setState(() => filter = i),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('42 sesi'), findsOneWidget);
      await tester.tap(find.text('Selesai'));
      await tester.pumpAndSettle();
      expect(filter, 1);
    });
  });

  group('Institutional auth screens', () {
    testWidgets('SplashScreen animates BRIN then DeepCT-AI letter by letter', (
      tester,
    ) async {
      var finished = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: SplashScreen(onComplete: () => finished = true),
        ),
      );
      await tester.pump();

      expect(find.text('BRIN'), findsOneWidget);
      expect(find.text('Platform Prediksi Citra Riset BRIN'), findsOneWidget);
      expect(finished, isFalse);

      // Advance to completion of the intro animation.
      await tester.pump(const Duration(milliseconds: 2500));
      expect(find.text('DeepCT-AI'), findsOneWidget);
      expect(finished, isTrue);
    });

    testWidgets('AnimatedAppIcon renders cleanly in static and animated modes', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedAppIcon(size: 64),
              SizedBox(width: 12),
              AnimatedAppIcon(size: 32, showOrbitalRing: false, animate: false),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(AnimatedAppIcon), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('LoginPage has strictly zero social login or self sign-up', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>.value(
          value: _StubAuthProvider(null),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const LoginPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Masuk'), findsOneWidget);
      expect(find.text('Masuk Aplikasi'), findsOneWidget);
      expect(find.text('ID Periset / Email'), findsOneWidget);
      expect(find.text('Kata Sandi'), findsOneWidget);
      expect(
        find.text('Ajukan Reset Kata Sandi (Hubungi Admin)'),
        findsOneWidget,
      );
      expect(find.textContaining('Google'), findsNothing);
      expect(find.textContaining('Sign Up'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PasswordGate blocks inactive user with AccessDeniedScreen', (
      tester,
    ) async {
      final inactiveUser = UserModel(
        id: 99,
        name: 'Periset Nonaktif',
        email: 'nonaktif@brin.go.id',
        role: 'user',
        isActive: false,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>.value(
          value: _StubAuthProvider(inactiveUser),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const PasswordGate(
              child: Scaffold(body: Text('THE CONSOLE')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AccessDeniedScreen), findsOneWidget);
      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
      expect(find.text('THE CONSOLE'), findsNothing);
    });
  });
}
