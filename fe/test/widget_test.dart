import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:fe/main.dart';
import 'package:fe/screens/auth/splash_screen.dart';
import 'package:fe/screens/landing/landing_page.dart';
import 'package:fe/services/app_update.dart';
import 'package:fe/services/secure_store.dart';
import 'package:fe/theme/app_theme.dart';
import 'package:fe/widgets/animated_app_icon.dart';
import 'package:fe/widgets/news_section.dart';

Future<void> _pumpAppAt(
  WidgetTester tester,
  Size size, {
  double statusBarHeight = 0,
  bool showIntro = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.view.padding = FakeViewPadding(top: statusBarHeight);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPadding);

  await tester.pumpWidget(MyApp(showIntro: showIntro));
  await tester.pump();
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    NewsSection.debugLoader = () async => const [];
  });

  tearDownAll(() => NewsSection.debugLoader = null);

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    AppUpdate.instance = AppUpdate(fetch: () async => const {});
  });

  testWidgets('an older install is told about the new version when it opens', (
    WidgetTester tester,
  ) async {
    AppUpdate.instance = AppUpdate(
      fetch: () async => {
        'data': {
          'available': true,
          'version_name': '9.9.0',
          'version_code': AppVersion.code + 1,
          'updated_at': '2027-01-01T18:30:00.000000Z',
          'download_url': '/api/mobile-app/latest/download',
        },
      },
    );
    await _pumpAppAt(tester, const Size(390, 844));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Versi baru tersedia'), findsOneWidget);
    expect(find.textContaining('9.9.0'), findsOneWidget);
    expect(find.textContaining('2 Januari 2027'), findsOneWidget);
  });

  testWidgets('plays BRIN -> DeepCT-AI letter-by-letter splash before landing', (
    WidgetTester tester,
  ) async {
    await _pumpAppAt(tester, const Size(390, 844), showIntro: true);

    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.byKey(const Key('splash-brin-text')), findsOneWidget);
    expect(find.text('BRIN'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    final earlyTyped = tester.widget<Text>(
      find.byKey(const Key('splash-deepct-text')),
    );
    expect(earlyTyped.data, isEmpty);

    await tester.pump(const Duration(milliseconds: 900));
    final midTyped = tester.widget<Text>(
      find.byKey(const Key('splash-deepct-text')),
    );
    expect(midTyped.data!.length, greaterThan(0));
    expect(midTyped.data!.length, lessThan('DeepCT-AI'.length));
    expect('DeepCT-AI'.startsWith(midTyped.data!), isTrue);

    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LandingPage), findsOneWidget);
  });

  testWidgets('still exits splash to landing if secure storage read hangs', (
    WidgetTester tester,
  ) async {
    SecureStore.debugTimeout = const Duration(milliseconds: 100);
    SecureStore.debugRead = (_) => Completer<String?>().future;
    addTearDown(SecureStore.resetForTests);

    await _pumpAppAt(tester, const Size(390, 844), showIntro: true);
    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LandingPage), findsOneWidget);
  });

  testWidgets('boots to the public landing page when no token is stored', (
    WidgetTester tester,
  ) async {
    await _pumpAppAt(tester, const Size(1440, 1024));

    expect(find.byType(LandingPage), findsOneWidget);
  });

  group('landing page lays out without overflow', () {
    const viewports = <String, Size>{
      'phone': Size(390, 844),
      'small phone': Size(360, 640),
      'tablet': Size(768, 1024),
      'desktop': Size(1440, 1024),
      'short desktop': Size(1280, 720),
    };

    for (final entry in viewports.entries) {
      testWidgets(
        'at ${entry.key} (${entry.value.width.toInt()}x${entry.value.height.toInt()})',
        (WidgetTester tester) async {
          await _pumpAppAt(tester, entry.value);

          expect(find.byType(LandingPage), findsOneWidget);
          expect(
            tester.takeException(),
            isNull,
            reason: 'layout overflowed at ${entry.key}',
          );
        },
      );
    }
  });

  testWidgets('landing header clears the system status bar', (tester) async {
    const statusBarHeight = 44.0;
    await _pumpAppAt(
      tester,
      const Size(390, 844),
      statusBarHeight: statusBarHeight,
    );

    final headerTop = tester.getTopLeft(find.byKey(LandingPage.headerKey)).dy;
    expect(headerTop, greaterThanOrEqualTo(statusBarHeight));
  });

  testWidgets('the status bar strip is drawn and reserved exactly once', (
    tester,
  ) async {
    const statusBarHeight = 44.0;
    await _pumpAppAt(
      tester,
      const Size(390, 844),
      statusBarHeight: statusBarHeight,
    );

    final strip = find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.color == AppTheme.systemBar &&
          w.constraints?.maxHeight == statusBarHeight,
    );
    expect(strip, findsOneWidget);

    final headerTop = tester.getTopLeft(find.byKey(LandingPage.headerKey)).dy;
    expect(headerTop, statusBarHeight);
  });

  group('landing header, sidebar-only navigation & footer', () {
    testWidgets('header has no tabs and places hamburger left & DeepCT-AI right', (
      tester,
    ) async {
      const width = 390.0;
      await _pumpAppAt(tester, const Size(width, 844));

      final hamburger = find.byKey(const Key('landing-hamburger'));
      final brandRight = find.byKey(const Key('landing-brand-right'));

      expect(hamburger, findsOneWidget);
      expect(brandRight, findsOneWidget);
      expect(find.byKey(const Key('landing-tab-bar')), findsNothing);
      expect(find.text('HOME'), findsNothing);
      expect(find.text('RESEARCH'), findsNothing);
      expect(find.text('DeepCT-AI'), findsWidgets);
      expect(find.text('CITRA AI'), findsNothing);

      expect(tester.getTopLeft(hamburger).dx, lessThanOrEqualTo(20.0));
      expect(width - tester.getTopRight(brandRight).dx, lessThanOrEqualTo(20.0));
      expect(
        tester.getTopLeft(brandRight).dx,
        greaterThan(tester.getTopRight(hamburger).dx),
      );
    });

    testWidgets('even on wide windows header stays clean using sidebar only', (
      tester,
    ) async {
      await _pumpAppAt(tester, const Size(1280, 800));

      expect(find.byKey(const Key('landing-hamburger')), findsOneWidget);
      expect(find.byKey(const Key('landing-tab-bar')), findsNothing);
      expect(find.text('HOME'), findsNothing);
      expect(find.text('RESEARCH'), findsNothing);
    });

    testWidgets('shows BRIN logo, AnimatedAppIcon, and balanced footer', (
      tester,
    ) async {
      await _pumpAppAt(tester, const Size(390, 844));

      expect(find.byKey(const Key('landing-brin-banner')), findsOneWidget);
      expect(find.byType(AnimatedAppIcon), findsOneWidget);
      expect(find.byKey(const Key('landing-footer')), findsOneWidget);
      expect(find.byKey(const Key('landing-language-control')), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('landing-language-control'))).top,
        greaterThanOrEqualTo(
          tester.getRect(find.byKey(LandingPage.headerKey)).bottom,
        ),
      );
    });

    testWidgets('sidebar switches cleanly and footer stays pinned identically across tabs', (
      tester,
    ) async {
      await _pumpAppAt(tester, const Size(390, 844));

      final homeFooterRect = tester.getRect(find.byKey(const Key('landing-footer')));
      expect(homeFooterRect.bottom, closeTo(844.0, 1.0));

      // Home active initially
      expect(
        find.text('Platform Riset Deep Learning CT BRIN'),
        findsOneWidget,
      );
      expect(find.text('Tentang Model'), findsNothing);

      // Open left sidebar -> tap ABOUT (Indonesian default)
      await tester.tap(find.byKey(const Key('landing-hamburger')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('BERANDA'), findsOneWidget);
      expect(find.text('TENTANG'), findsOneWidget);
      expect(find.text('RISET'), findsOneWidget);
      expect(find.text('AKSES'), findsOneWidget);
      expect(find.text('MASUK'), findsOneWidget);

      await tester.tap(find.byKey(const Key('landing-drawer-about')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Tentang Model'), findsOneWidget);
      expect(find.byKey(const Key('about-model-slider')), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('landing-footer'))).top,
        closeTo(homeFooterRect.top, 1.0),
      );
      expect(
        find.text('Platform Riset Deep Learning CT BRIN'),
        findsNothing,
      );

      // Advance About slider
      await tester.tap(find.byKey(const Key('about-slide-next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Lingkungan Terisolasi'), findsOneWidget);

      // Open sidebar -> tap RESEARCH
      await tester.tap(find.byKey(const Key('landing-hamburger')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const Key('landing-drawer-research')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Berita & Publikasi Riset'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('landing-footer'))).top,
        closeTo(homeFooterRect.top, 1.0),
      );

      // Open sidebar -> tap JOIN
      await tester.tap(find.byKey(const Key('landing-hamburger')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const Key('landing-drawer-join')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Ajukan Akses Riset'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('landing-footer'))).top,
        closeTo(homeFooterRect.top, 1.0),
      );

      // Live toggle ID -> EN flips visible landing content immediately
      await tester.tap(find.text('EN'));
      await tester.pump();
      expect(find.text('Join Research'), findsOneWidget);
      expect(find.text('Ajukan Akses Riset'), findsNothing);

      // And toggle EN -> ID flips back immediately
      await tester.tap(find.text('ID'));
      await tester.pump();
      expect(find.text('Ajukan Akses Riset'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
