import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/prediction.dart';
import '../../models/prediction_frame.dart';
import '../../services/api_client.dart';
import '../../services/locale_provider.dart';
import '../../services/prediction_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/async_state_views.dart';
import '../../widgets/before_after_image_viewer.dart';
import '../../widgets/frame_stack_viewer.dart';
import '../../widgets/scale_tap_button.dart';

/// Scientific CT frame inspector for a prediction job:
/// - **Bandingkan (Before/After)**: Interactive dark charcoal `#111827` split
///   slider (`BeforeAfterImageViewer`) pairing an original scanned frame
///   (`Asli`) against an AI-interpolated slice (`Hasil`) with pinch-to-zoom.
/// - **Galeri Frame**: Lazy thumbnail grid with `AI` / `AI G2` provenance badges.
/// - **Putar Stack**: Smooth ImageJ-style full-stack scrubber (`FrameStackViewer`).
class FrameGalleryScreen extends StatefulWidget {
  final Prediction prediction;

  const FrameGalleryScreen({super.key, required this.prediction});

  @override
  State<FrameGalleryScreen> createState() => _FrameGalleryScreenState();
}

class _FrameGalleryScreenState extends State<FrameGalleryScreen> {
  final PredictionService _service = PredictionService();
  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();
  final Map<String, Future<Uint8List>> _inflight = {};

  static const int _maxCacheEntries = 80;
  static const int _thumbSize = 160;
  static const int _fastSize = 512;
  static const int _hdSize = 1024;

  bool _isLoading = true;
  bool _highRes = false;
  String? _error;
  List<PredictionFrame> _frames = const [];

  bool _generatedOnly = false;
  int _viewMode = 0; // 0: Bandingkan Asli/Hasil, 1: Galeri Frame
  int _selectedPairIndex = 0;

  int get _activePreviewSize => _highRes ? _hdSize : _fastSize;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final frames = await _service.frames(widget.prediction.id);

      frames.sort((a, b) {
        final an = a.frameNumber;
        final bn = b.frameNumber;
        if (an == null || bn == null) return a.name.compareTo(b.name);
        return an.compareTo(bn);
      });

      if (!mounted) return;
      final hasGenerated = frames.any((f) => f.isGenerated);
      setState(() {
        _frames = frames;
        _viewMode = hasGenerated ? 0 : 1;
        _selectedPairIndex = 0;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    }
  }

  Future<Uint8List> _preview(String name, int size) {
    final key = '$name@$size';
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached; // refresh LRU recency
      return SynchronousFuture<Uint8List>(cached);
    }

    final existing = _inflight[key];
    if (existing != null) return existing;

    final future = _service
        .framePreview(
          id: widget.prediction.id,
          name: name,
          size: size,
        )
        .then((bytes) {
      _cache[key] = bytes;
      while (_cache.length > _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      return bytes;
    }).whenComplete(() {
      _inflight.remove(key);
    });

    _inflight[key] = future;
    return future;
  }

  List<PredictionFrame> get _visible =>
      _generatedOnly ? _frames.where((f) => f.isGenerated).toList() : _frames;

  List<PredictionFrame> get _generatedFrames =>
      _frames.where((f) => f.isGenerated).toList();

  List<PredictionFrame> get _inputFrames =>
      _frames.where((f) => !f.isGenerated).toList();

  /// Finds the nearest original scanned frame to compare against [target].
  PredictionFrame? _nearestOriginal(PredictionFrame target) {
    final originals = _inputFrames;
    if (originals.isEmpty) return null;
    final targetNum = target.frameNumber;
    if (targetNum == null) return originals.first;

    PredictionFrame best = originals.first;
    var bestDist = ((best.frameNumber ?? 0) - targetNum).abs();
    for (final candidate in originals.skip(1)) {
      final dist = ((candidate.frameNumber ?? 0) - targetNum).abs();
      if (dist < bestDist) {
        best = candidate;
        bestDist = dist;
      }
    }
    return best;
  }

  FrameProvenance? _provenanceFor(String name) {
    for (final p in widget.prediction.frameProvenance) {
      if (p.frame == name) return p;
    }
    return null;
  }

  void _openViewer(int indexInVisible) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FrameStackViewer(
          frames: _visible,
          initialIndex: indexInVisible,
          loader: (name) => _preview(name, _activePreviewSize),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final generated = _generatedFrames.length;
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    return Scaffold(
      backgroundColor: AppColors.canvasLight,
      appBar: AppBar(
        backgroundColor: AppColors.navyPrimary,
        foregroundColor: Colors.white,
        title: Row(
          children: [
            Hero(
              tag: 'prediction-hero-${widget.prediction.id}',
              child: Material(
                color: Colors.transparent,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: AppColors.viewerDark,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.crimsonAccent.withValues(alpha: 0.7),
                    ),
                  ),
                  child: const Icon(
                    Icons.biotech_outlined,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '#BRIN-${widget.prediction.id} · ${tr('Hasil Citra', 'Image Results')}',
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.tabular(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (_visible.isNotEmpty) ...[
            TextButton(
              onPressed: () => setState(() => _highRes = !_highRes),
              style: TextButton.styleFrom(
                foregroundColor: _highRes ? AppColors.tealSoft : Colors.white70,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 36),
              ),
              child: Text(
                _highRes ? 'HD' : '512px',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              key: const Key('open-stack-viewer'),
              onPressed: () => _openViewer(0),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
              label: Text(tr('Stack', 'Stack')),
            ),
          ],
        ],
      ),
      body: SafeArea(
        top: false,
        child: _buildBody(context, generatedCount: generated),
      ),
    );
  }

  Widget _buildBody(BuildContext context, {required int generatedCount}) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);

    if (_isLoading) {
      return LoadingView(
        message: tr('Memuat frame citra CT…', 'Loading CT image frames…'),
      );
    }

    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }

    if (_frames.isEmpty) {
      return EmptyView(
        message: tr(
          'Tidak ada frame tersimpan di disk untuk sesi ini',
          'No frames stored on disk for this session',
        ),
      );
    }

    return Column(
      children: [
        // Mode switcher + summary bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SlidingFilterPills(
                labels: [
                  tr('Bandingkan Asli / Hasil', 'Compare Original / Output'),
                  tr('Galeri Frame', 'Frame Gallery'),
                ],
                selectedIndex: _viewMode,
                onChanged: (idx) => setState(() => _viewMode = idx),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.prediction.displayName} · '
                      '${_frames.length - generatedCount} ${tr('asli', 'original')}, '
                      '$generatedCount ${tr('hasil AI', 'AI generated')}',
                      style: Theme.of(context).textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_viewMode == 1 &&
                      generatedCount > 0 &&
                      generatedCount < _frames.length)
                    TextButton(
                      onPressed: () =>
                          setState(() => _generatedOnly = !_generatedOnly),
                      child: Text(
                        _generatedOnly
                            ? tr('Tampilkan Semua', 'Show All')
                            : tr('Hasil AI Saja', 'AI Output Only'),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),

        Expanded(
          child: _viewMode == 0
              ? _buildCompareMode(context)
              : _buildGridMode(),
        ),
      ],
    );
  }

  Widget _buildCompareMode(BuildContext context) {
    String tr(String id, String en) =>
        LocaleProvider.tr(context, id: id, en: en);
    final generated = _generatedFrames;
    final hasPair = generated.isNotEmpty && _inputFrames.isNotEmpty;

    final targetFrame = hasPair
        ? generated[_selectedPairIndex.clamp(0, generated.length - 1)]
        : _frames.first;
    final originalFrame = hasPair ? _nearestOriginal(targetFrame) : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BeforeAfterImageViewer(
            height: 340,
            beforeImage: _AsyncFrameImage(
              future: _preview(
                (originalFrame ?? targetFrame).name,
                _activePreviewSize,
              ),
            ),
            afterImage: hasPair
                ? _AsyncFrameImage(
                    future: _preview(targetFrame.name, _activePreviewSize),
                  )
                : null,
            beforeLabel: originalFrame != null
                ? '${tr('Asli', 'Original')} (${originalFrame.name})'
                : tr('Asli', 'Original'),
            afterLabel: '${tr('Hasil', 'Output')} (${targetFrame.name})',
            singleModeBadge: tr('CITRA ASLI', 'ORIGINAL IMAGE'),
          ),
          const SizedBox(height: 14),

          // Summary card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceCard,
              borderRadius: AppRadius.cardBorder,
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: const BoxDecoration(
                        color: AppColors.crimsonSoft,
                        borderRadius: AppRadius.pillBorder,
                      ),
                      child: Text(
                        widget.prediction.modelLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.crimsonAccent,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '#BRIN-${widget.prediction.id}',
                      style: AppTextStyles.tabular(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  originalFrame != null
                      ? tr(
                          'Perbandingan Frame ${originalFrame.name} vs ${targetFrame.name}',
                          'Frame Comparison ${originalFrame.name} vs ${targetFrame.name}',
                        )
                      : tr(
                          'Pratinjau Frame ${targetFrame.name}',
                          'Frame Preview ${targetFrame.name}',
                        ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  widget.prediction.expiryLabel,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (generated.length > 1) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(
                            'Frame Hasil AI (${_selectedPairIndex + 1} / ${generated.length})',
                            'AI Output Frame (${_selectedPairIndex + 1} / ${generated.length})',
                          ),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Sebelumnya', 'Previous'),
                        onPressed: _selectedPairIndex > 0
                            ? () => setState(() => _selectedPairIndex--)
                            : null,
                        constraints: const BoxConstraints.tightFor(
                          width: 34,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.chevron_left_rounded, size: 20),
                      ),
                      IconButton(
                        tooltip: tr('Berikutnya', 'Next'),
                        onPressed: _selectedPairIndex < generated.length - 1
                            ? () => setState(() => _selectedPairIndex++)
                            : null,
                        constraints: const BoxConstraints.tightFor(
                          width: 34,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.chevron_right_rounded, size: 20),
                      ),
                    ],
                  ),
                  Slider(
                    value: _selectedPairIndex
                        .clamp(0, generated.length - 1)
                        .toDouble(),
                    min: 0,
                    max: (generated.length - 1).toDouble(),
                    divisions: generated.length > 1 ? generated.length - 1 : null,
                    onChanged: (v) =>
                        setState(() => _selectedPairIndex = v.round()),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGridMode() {
    final visible = _visible;
    final width = MediaQuery.of(context).size.width;
    final columns = width < 500
        ? 2
        : width < 900
        ? 3
        : width < 1300
        ? 4
        : 5;

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.82,
      ),
      itemCount: visible.length,
      itemBuilder: (context, index) => _FrameTile(
        frame: visible[index],
        provenance: _provenanceFor(visible[index].name),
        load: () => _preview(visible[index].name, _thumbSize),
        onTap: () => _openViewer(index),
      ),
    );
  }
}

class _AsyncFrameImage extends StatelessWidget {
  final Future<Uint8List> future;

  const _AsyncFrameImage({required this.future});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Icon(
              Icons.broken_image_outlined,
              size: 36,
              color: Colors.white38,
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: AppColors.crimsonAccent,
            ),
          );
        }
        return Image.memory(
          snapshot.data!,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
        );
      },
    );
  }
}

class _FrameTile extends StatelessWidget {
  final PredictionFrame frame;
  final FrameProvenance? provenance;
  final Future<Uint8List> Function() load;
  final VoidCallback onTap;

  const _FrameTile({
    required this.frame,
    required this.provenance,
    required this.load,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ScaleTapButton(
      onTap: onTap,
      borderRadius: AppRadius.cardBorder,
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.surfaceCard,
          borderRadius: AppRadius.cardBorder,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: AppRadius.cardBorder,
          border: Border.all(
            color: frame.isGenerated
                ? AppColors.crimsonAccent
                : AppColors.borderSubtle,
            width: frame.isGenerated ? 1.4 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ColoredBox(
                color: AppColors.viewerDark,
                child: FutureBuilder<Uint8List>(
                  future: load(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white38,
                        ),
                      );
                    }

                    if (!snapshot.hasData) {
                      return const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.crimsonAccent,
                          ),
                        ),
                      );
                    }

                    return SizedBox.expand(
                      child: Image.memory(
                        snapshot.data!,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                        gaplessPlayback: true,
                      ),
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      frame.name,
                      style: AppTextStyles.tabular(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (frame.isGenerated) _badge(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(BuildContext context) {
    final p = provenance;
    final compounded = p != null && !p.isFirstGeneration;

    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: compounded ? AppColors.statusWarningLight : AppColors.crimsonSoft,
        borderRadius: AppRadius.pillBorder,
      ),
      child: Text(
        p == null || p.isFirstGeneration ? 'AI' : 'AI G${p.generation}',
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: compounded
              ? AppColors.statusWarning
              : AppColors.crimsonAccent,
        ),
      ),
    );

    if (p == null) return chip;

    return Tooltip(
      message: p.isFirstGeneration
          ? LocaleProvider.tr(
              context,
              id: 'Diinterpolasi antara frame ${p.leftIndex} dan ${p.rightIndex} (keduanya frame asli pemindai).',
              en: 'Interpolated between frame ${p.leftIndex} and ${p.rightIndex} (both original scanned frames).',
            )
          : LocaleProvider.tr(
              context,
              id: 'Diinterpolasi antara frame ${p.leftIndex} dan ${p.rightIndex} (generasi ${p.generation}).',
              en: 'Interpolated between frame ${p.leftIndex} and ${p.rightIndex} (generation ${p.generation}).',
            ),
      child: chip,
    );
  }
}
