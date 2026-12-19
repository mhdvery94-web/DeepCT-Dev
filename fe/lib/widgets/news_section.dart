import 'package:flutter/material.dart';

import '../models/news_post.dart';
import '../services/locale_provider.dart';
import '../services/news_service.dart';
import '../theme/app_theme.dart';
import 'authed_image.dart';
import 'news_article_view.dart';
import 'news_video_player.dart';

/// Swipeable horizontal research news slider on the landing page's Research tab.
///
/// Uses a manual-swipe [PageView] (no auto-rotate timer, so open article
/// dialogs are never disrupted and tests never leave pending timers) and keeps
/// every slide compact with a prominent **READ MORE** button so the section
/// never stretches vertically down the screen.
///
/// Loads its own data and renders nothing at all when empty or offline.
class NewsSection extends StatefulWidget {
  const NewsSection({super.key});

  /// Replaces the network fetch. Tests only — production leaves it null.
  static Future<List<NewsPost>> Function()? debugLoader;

  @override
  State<NewsSection> createState() => _NewsSectionState();
}

class _NewsSectionState extends State<NewsSection> {
  final NewsService _service = NewsService();
  PageController? _pageController;

  List<NewsPost> _posts = const [];
  int _currentIndex = 0;
  double _lastViewportFraction = 1.0;

  static const double _contentMaxWidth = 1280;
  static const int _maxOnLanding = 6;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _pageController?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final loader = NewsSection.debugLoader;
      final posts = loader != null
          ? await loader()
          : await _service.publicFeed(limit: _maxOnLanding);
      if (!mounted) return;

      setState(() {
        _posts = posts.take(_maxOnLanding).toList();
        _currentIndex = 0;
      });
    } catch (_) {
      // Deliberately silent when offline or unconfigured.
    }
  }

  PageController _ensureController(double viewportFraction) {
    if (_pageController == null ||
        (_lastViewportFraction - viewportFraction).abs() > 0.001) {
      _pageController?.dispose();
      _lastViewportFraction = viewportFraction;
      _pageController = PageController(
        initialPage: _currentIndex.clamp(
          0,
          _posts.isEmpty ? 0 : _posts.length - 1,
        ),
        viewportFraction: viewportFraction,
      );
    }
    return _pageController!;
  }

  void _goTo(int index) {
    if (_posts.isEmpty) return;
    final target = index.clamp(0, _posts.length - 1);
    _pageController?.animateToPage(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_posts.isEmpty) return const SizedBox.shrink();

    final isNarrow = MediaQuery.sizeOf(context).width < 700;
    final multiple = _posts.length > 1;
    final viewportFraction = multiple ? (isNarrow ? 0.92 : 0.88) : 1.0;
    final controller = _ensureController(viewportFraction);
    final cardHeight = isNarrow ? 416.0 : 448.0;

    return Center(
      child: ConstrainedBox(
        key: const Key('news-content-frame'),
        constraints: const BoxConstraints(maxWidth: _contentMaxWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(context, multiple: multiple),
            const SizedBox(height: 16),

            SizedBox(
              key: const Key('news-slider'),
              height: cardHeight,
              child: PageView.builder(
                controller: controller,
                padEnds: false,
                itemCount: _posts.length,
                onPageChanged: (index) => setState(() => _currentIndex = index),
                itemBuilder: (context, index) {
                  final post = _posts[index];
                  return Padding(
                    padding: EdgeInsets.only(
                      right: multiple && index < _posts.length - 1 ? 12 : 0,
                    ),
                    child: _NewsSlideCard(
                      post: post,
                      isNarrow: isNarrow,
                    ),
                  );
                },
              ),
            ),

            if (multiple) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < _posts.length; i++)
                        GestureDetector(
                          onTap: () => _goTo(i),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.only(right: 6),
                            width: _currentIndex == i ? 22 : 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _currentIndex == i
                                  ? AppColors.navyPrimary
                                  : AppColors.borderStrong,
                              borderRadius: AppRadius.pillBorder,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      Text(
                        '${_currentIndex + 1} / ${_posts.length}',
                        style: AppTextStyles.tabular(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      IconButton(
                        key: const Key('news-slide-prev'),
                        tooltip: LocaleProvider.trFallbackEn(
                          context,
                          id: 'Berita sebelumnya',
                          en: 'Previous news',
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: _currentIndex > 0
                            ? () => _goTo(_currentIndex - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded, size: 22),
                      ),
                      IconButton(
                        key: const Key('news-slide-next'),
                        tooltip: LocaleProvider.trFallbackEn(
                          context,
                          id: 'Berita berikutnya',
                          en: 'Next news',
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: _currentIndex < _posts.length - 1
                            ? () => _goTo(_currentIndex + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded, size: 22),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, {required bool multiple}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                LocaleProvider.trFallbackEn(
                  context,
                  id: 'Berita Terbaru',
                  en: 'Latest News',
                ),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Container(
                width: 36,
                height: 3,
                decoration: const BoxDecoration(
                  color: AppColors.crimsonAccent,
                  borderRadius: AppRadius.pillBorder,
                ),
              ),
            ],
          ),
        ),
        if (multiple)
          Text(
            LocaleProvider.trFallbackEn(
              context,
              id: 'Geser untuk lainnya',
              en: 'Swipe for more',
            ),
            style: AppTextStyles.outfit(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: AppColors.textMuted,
            ),
          ),
      ],
    );
  }
}

/// One compact swipeable news card containing a bounded media teaser, date,
/// title, summary, and an always-visible **READ MORE** button.
class _NewsSlideCard extends StatelessWidget {
  final NewsPost post;
  final bool isNarrow;

  const _NewsSlideCard({required this.post, required this.isNarrow});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mediaHeight = isNarrow ? 178.0 : 214.0;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: AppRadius.cardBorder,
        boxShadow: [
          BoxShadow(
            color: AppColors.navyPrimary.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Compact fixed-height media header
          SizedBox(
            height: mediaHeight,
            child: _SlideMediaHeader(post: post, isNarrow: isNarrow),
          ),

            // Body & Read More button
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(isNarrow ? 16 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: _Eyebrow(publishedAt: post.publishedAt)),
                        if (post.hasVideo)
                          _VideoChip(sizeLabel: post.videoSizeLabel),
                      ],
                    ),
                    const SizedBox(height: 10),

                    Text(
                      post.title,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        height: 1.25,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),

                    Expanded(
                      child: Text(
                        post.summary,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppTheme.textMuted,
                          height: 1.48,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),

                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton(
                        key: Key('news-read-more-${post.id}'),
                        onPressed: () =>
                            showNewsArticle(context: context, post: post),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.navyPrimary,
                          side: const BorderSide(color: AppColors.borderStrong),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              LocaleProvider.trFallbackEn(
                                context,
                                id: 'BACA SELENGKAPNYA',
                                en: 'READ MORE',
                              ),
                              style: AppTextStyles.outfit(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: AppColors.navyPrimary,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.arrow_forward_rounded, size: 15),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
      ),
    );
  }
}

/// Bounded media teaser for each news slide.
///
/// Shows the post photograph (cropped cleanly with [BoxFit.cover]) or, when a
/// post carries only a video clip, embeds [NewsVideoPlayer] directly without
/// stretching the slide vertically. Desktop/tablet posts with both photo and
/// video display both cleanly side by side.
class _SlideMediaHeader extends StatelessWidget {
  final NewsPost post;
  final bool isNarrow;

  const _SlideMediaHeader({required this.post, required this.isNarrow});

  @override
  Widget build(BuildContext context) {
    final videoUrl = post.videoUrl;
    final hasPhoto = post.imagePath != null;
    final hasVideo = post.hasVideo && videoUrl != null;

    if (!hasPhoto && !hasVideo) {
      return const NewsPhotoFrame();
    }

    if (hasPhoto && hasVideo && !isNarrow) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              key: const Key('news-media-photo'),
              color: AppTheme.textPrimary,
              child: SizedBox.expand(
                child: AuthedImage(
                  path: post.imagePath,
                  fit: BoxFit.cover,
                  placeholder: const NewsPhotoFrame(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Container(
              key: const Key('news-media-video'),
              color: AppTheme.textPrimary,
              child: NewsVideoPlayer(
                key: const Key('news-featured-video'),
                url: videoUrl,
                sizeLabel: post.videoSizeLabel,
                sizeBytes: post.videoSizeBytes,
              ),
            ),
          ),
        ],
      );
    }

    if (hasPhoto) {
      return ColoredBox(
        color: AppTheme.textPrimary,
        child: SizedBox.expand(
          child: AuthedImage(
            path: post.imagePath,
            fit: BoxFit.cover,
            placeholder: const NewsPhotoFrame(),
          ),
        ),
      );
    }

    return ColoredBox(
      color: AppTheme.textPrimary,
      child: NewsVideoPlayer(
        key: const Key('news-featured-video'),
        url: videoUrl!,
        sizeLabel: post.videoSizeLabel,
        sizeBytes: post.videoSizeBytes,
      ),
    );
  }
}

/// `▮ 23 AUG 2026` — crimson tick and date eyebrow.
class _Eyebrow extends StatelessWidget {
  final DateTime? publishedAt;

  const _Eyebrow({required this.publishedAt});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 14,
          height: 2.5,
          decoration: const BoxDecoration(
            color: AppColors.crimsonAccent,
            borderRadius: AppRadius.pillBorder,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            publishedAt == null
                ? LocaleProvider.trFallbackEn(context, id: 'BERITA', en: 'NEWS')
                : formatNewsDate(publishedAt!).toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppTheme.textMuted,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ],
    );
  }
}

class _VideoChip extends StatelessWidget {
  final String? sizeLabel;

  const _VideoChip({required this.sizeLabel});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('news-row-video'),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.navySoft,
        borderRadius: AppRadius.pillBorder,
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.play_arrow_rounded,
            size: 13,
            color: AppColors.navyPrimary,
          ),
          const SizedBox(width: 3),
          Text(
            sizeLabel == null ? 'VIDEO' : 'VIDEO · $sizeLabel',
            style: AppTextStyles.outfit(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: AppColors.navyPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
