import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'package:fe/config/api_config.dart';
import 'package:fe/models/news_post.dart';
import 'package:fe/services/authed_image_cache.dart';
import 'package:fe/services/secure_store.dart';
import 'package:fe/widgets/authed_image.dart';
import 'package:fe/widgets/news_article_view.dart';
import 'package:fe/widgets/news_section.dart';
import 'package:fe/widgets/news_video_player.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  setUp(() {
    SecureStore.debugRead = (_) async => null;
  });

  tearDown(SecureStore.resetForTests);

  group('NewsPost.fromJson', () {
    test('reads the public payload', () {
      final post = NewsPost.fromJson(const {
        'id': 3,
        'title': 'Beamline upgraded',
        'summary': 'The detector was replaced.',
        'body': 'A longer article.',
        'has_image': true,
        'image_url': '/news/3/image',
        'published_at': '2026-08-10T02:00:00+00:00',
        'sort_order': 2,
      });

      expect(post.id, 3);
      expect(post.title, 'Beamline upgraded');
      expect(post.hasImage, isTrue);
      expect(post.sortOrder, 2);
      expect(post.publishedAt, isNotNull);
    });

    test('treats a post without the admin flag as published', () {
      final post = NewsPost.fromJson(const {'id': 1, 'title': 'Live'});

      expect(post.isPublished, isTrue);
    });

    test('reads the draft flag when the admin list sends it', () {
      final post = NewsPost.fromJson(const {
        'id': 1,
        'title': 'Draft',
        'is_published': false,
      });

      expect(post.isPublished, isFalse);
    });

    test('builds the image URL from the configured base URL', () {
      final post = NewsPost.fromJson(const {
        'id': 3,
        'image_url': '/news/3/image',
      });

      expect(post.imageUrl, '${ApiConfig.baseUrl}/news/3/image');
    });

    test('has no image URL when there is no photo', () {
      final post = NewsPost.fromJson(const {'id': 4, 'has_image': false});

      expect(post.imageUrl, isNull);
      expect(post.hasImage, isFalse);
    });

    test('survives a payload with missing keys', () {
      final post = NewsPost.fromJson(const {});

      expect(post.id, 0);
      expect(post.title, '');
      expect(post.summary, '');
      expect(post.body, isNull);
    });
  });

  group('NewsSection slider', () {
    tearDown(() {
      NewsSection.debugLoader = null;
      AuthedImageCache.clear();
    });

    void surface(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    NewsPost post(int id, String title, {String? body}) => NewsPost(
      id: id,
      title: title,
      summary: 'Summary of $title.',
      body: body,
    );

    testWidgets('renders nothing when there is no news', (tester) async {
      NewsSection.debugLoader = () async => const [];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      expect(find.text('Latest News'), findsNothing);
      expect(tester.getSize(find.byType(NewsSection)), Size.zero);
    });

    testWidgets('renders nothing when the fetch fails', (tester) async {
      NewsSection.debugLoader = () async => throw Exception('offline');

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      expect(find.text('Latest News'), findsNothing);
      expect(tester.getSize(find.byType(NewsSection)), Size.zero);
    });

    testWidgets('shows the post in a compact slide with READ MORE', (
      tester,
    ) async {
      NewsSection.debugLoader = () async => [post(1, 'Beamline upgraded')];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      expect(find.text('Latest News'), findsOneWidget);
      expect(find.byKey(const Key('news-slider')), findsOneWidget);
      expect(find.text('Beamline upgraded'), findsOneWidget);
      expect(find.text('READ MORE'), findsOneWidget);
    });

    testWidgets('slides horizontally across multiple stories without vertical stacking', (
      tester,
    ) async {
      surface(tester, const Size(390, 844));

      NewsSection.debugLoader = () async => [
        post(1, 'First story', body: 'Body 1'),
        post(2, 'Second story', body: 'Body 2'),
        post(3, 'Third story', body: 'Body 3'),
      ];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      expect(find.text('First story'), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.byKey(const Key('news-slide-next')), findsOneWidget);

      // Advance slide via chevron button
      await tester.tap(find.byKey(const Key('news-slide-next')));
      await tester.pumpAndSettle();

      expect(find.text('Second story'), findsOneWidget);
      expect(find.text('2 / 3'), findsOneWidget);

      // Tap READ MORE on second story to open full article dialog
      await tester.tap(find.byKey(const Key('news-read-more-2')));
      await tester.pumpAndSettle();
      expect(find.text('Body 2'), findsOneWidget);
    });

    testWidgets('caps the slider at six posts maximum', (tester) async {
      surface(tester, const Size(390, 844));

      NewsSection.debugLoader = () async => [
        for (var i = 1; i <= 12; i++) post(i, 'Story $i'),
      ];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      expect(find.text('1 / 6'), findsOneWidget);
      expect(find.text('Story 7'), findsNothing);
    });

    for (final entry in const <String, Size>{
      'phone': Size(390, 844),
      'small phone': Size(360, 640),
      'tablet': Size(768, 1024),
      'desktop': Size(1440, 1024),
    }.entries) {
      testWidgets('the slider fits ${entry.key} without overflow', (
        tester,
      ) async {
        surface(tester, entry.value);

        NewsSection.debugLoader = () async => [
          NewsPost(
            id: 1,
            title: 'Neutron imaging beamline upgraded after shutdown',
            summary:
                'The detector was replaced and the sample stage is now '
                'motorised, which cuts a full scan from six hours to two.',
            body: 'A longer article body.',
          ),
          post(2, 'Second research update'),
        ];

        await tester.pumpWidget(_host(const NewsSection()));
        await tester.pump();

        expect(tester.takeException(), isNull);
      });
    }

    NewsPost withClip({String? body, bool photo = false}) => NewsPost(
      id: 1,
      title: 'Beamline in motion',
      summary: 'A short summary.',
      body: body,
      hasImage: photo,
      imagePath: photo ? '/news/1/image' : null,
      hasVideo: true,
      videoPath: '/news/1/video',
      videoSizeBytes: 19049369,
    );

    testWidgets('desktop shows photo and video side by side in slide header', (
      tester,
    ) async {
      surface(tester, const Size(1440, 1024));

      AuthedImageCache.seed('/news/1/image', null);
      NewsSection.debugLoader = () async => [withClip(photo: true)];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      final photoPanel = tester.getRect(
        find.byKey(const Key('news-media-photo')),
      );
      final videoPanel = tester.getRect(
        find.byKey(const Key('news-media-video')),
      );

      expect(photoPanel.overlaps(videoPanel), isFalse);
      expect(videoPanel.left, greaterThan(photoPanel.right));
      expect(find.text('READ MORE'), findsOneWidget);
    });

    testWidgets('video-only post keeps NewsVideoPlayer lazy and offers READ MORE', (
      tester,
    ) async {
      NewsSection.debugLoader = () async => [withClip(body: 'The article.')];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      expect(find.byType(NewsVideoPlayer), findsOneWidget);
      expect(find.byType(VideoPlayer), findsNothing);
      expect(find.text('READ MORE'), findsOneWidget);
    });

    testWidgets('CLOSE shuts the opened article cleanly', (tester) async {
      surface(tester, const Size(1440, 1024));

      NewsSection.debugLoader = () async => [
        NewsPost(id: 1, title: 'Story 1', summary: 'S', body: 'The article.'),
      ];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      await tester.tap(find.text('READ MORE'));
      await tester.pumpAndSettle();
      expect(find.text('The article.'), findsOneWidget);

      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();

      expect(find.text('The article.'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(find.text('Story 1'), findsOneWidget);
    });
  });

  group('the opened post', () {
    tearDown(() {
      NewsSection.debugLoader = null;
      AuthedImageCache.clear();
    });

    NewsPost full() => NewsPost(
      id: 1,
      title: 'Beamline in motion',
      summary:
          'The detector was replaced and the sample stage is now '
          'motorised, which cuts a full scan from six hours to two.',
      body: 'A much longer article than the slide has room for.',
      hasImage: true,
      imagePath: '/news/1/image',
      hasVideo: true,
      videoPath: '/news/1/video',
      videoSizeBytes: 19049369,
      publishedAt: DateTime(2026, 8, 10),
    );

    Future<void> open(WidgetTester tester, NewsPost post) async {
      AuthedImageCache.seed(post.imagePath ?? '', null);
      NewsSection.debugLoader = () async => [post];

      await tester.pumpWidget(_host(const NewsSection()));
      await tester.pump();

      final button = find.text('READ MORE');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();

      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('shows the whole post rather than one paragraph of it', (
      tester,
    ) async {
      await open(tester, full());

      final article = find.byType(NewsArticleView);
      expect(article, findsOneWidget);

      Finder inside(Finder matching) =>
          find.descendant(of: article, matching: matching);

      expect(inside(find.text('10 AUG 2026')), findsOneWidget);
      expect(inside(find.text('Beamline in motion')), findsOneWidget);
      expect(
        inside(find.byKey(const Key('news-article-summary'))),
        findsOneWidget,
      );
      expect(
        inside(find.text('A much longer article than the slide has room for.')),
        findsOneWidget,
      );
      expect(inside(find.byType(AuthedImage)), findsWidgets);
      expect(inside(find.byType(NewsVideoPlayer)), findsOneWidget);
    });

    testWidgets('shows the photograph whole instead of cropping it', (
      tester,
    ) async {
      await open(tester, full());

      final images = tester.widgetList<AuthedImage>(
        find.descendant(
          of: find.byType(NewsArticleView),
          matching: find.byType(AuthedImage),
        ),
      );

      expect(images.first.fit, BoxFit.contain);
    });

    testWidgets('does not clip the summary the way the slide does', (
      tester,
    ) async {
      await open(tester, full());

      final summary = tester.widget<Text>(
        find.byKey(const Key('news-article-summary')),
      );

      expect(summary.maxLines, isNull);
    });

    testWidgets('hands the clip its size, which web needs before it starts', (
      tester,
    ) async {
      await open(tester, full());

      final player = tester.widget<NewsVideoPlayer>(
        find.descendant(
          of: find.byType(NewsArticleView),
          matching: find.byType(NewsVideoPlayer),
        ),
      );

      expect(player.sizeBytes, 19049369);
      expect(NewsVideoPlayer.webDownloadLimitBytes, greaterThan(19049369));
    });

    testWidgets('opens a post that is only a photograph', (tester) async {
      const photoOnly = NewsPost(
        id: 1,
        title: 'One picture',
        summary: 'A short summary.',
        hasImage: true,
        imagePath: '/news/1/image',
      );
      await open(tester, photoOnly);

      expect(find.byType(NewsArticleView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NewsArticleView),
          matching: find.byType(NewsVideoPlayer),
        ),
        findsNothing,
      );
    });
  });
}
