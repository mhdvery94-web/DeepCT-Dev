import 'dart:typed_data';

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

  /// Replaced in tests only.
  final PredictionService? service;

  const FrameGalleryScreen({super.key, required this.prediction, this.service});

  @override
  State<FrameGalleryScreen> createState() => _FrameGalleryScreenState();
}

class _FrameGalleryScreenState extends State<FrameGalleryScreen> {
  late final PredictionService _service = widget.service ?? PredictionService();

  /// The run being shown. Opened from a list row, which leaves out what
  /// happened to each sinogram, so [_load] replaces it with the full record.
  late Prediction _prediction = widget.prediction;

  static const int _thumbSize = 160;
  static const int _fastSize = 160;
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
      final id = widget.prediction.id;
      if (widget.prediction.isSinogram) _prediction = await _service.show(id);
      final frames = [...await _service.frames(id)];

      frames.sort((a, b) {
        // A sinogram's name is a name, not a position in a sequence.
        if (_prediction.isSinogram) return a.name.compareTo(b.name);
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
    return _service.framePreview(
      id: widget.prediction.id,
      name: name,
      size: size,
    );
  }

  List<PredictionFrame> get _visible =>
      _generatedOnly ? _frames.where((f) => f.isGenerated).toList() : _frames;

  List<PredictionFrame> get _generatedFrames =>
      _frames.where((f) => f.isGenerated).toList();

  List<PredictionFrame> get _inputFrames =>
      _frames.where((f) => !f.isGenerated).toList();

  /// The upload to compare [target] against: a sinogram's own source file, or
  /// for a generated frame the nearest one that came off the scanner.
  PredictionFrame? _originalFor(PredictionFrame target) {
    final originals = _inputFrames;
    if (_prediction.isSinogram) {
      final source = _prediction.sourceOf(target.name);
      return originals.where((f) => f.name == source).firstOrNull;
    }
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
                _highRes ? 'HD' : '160px',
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
        message: _prediction.isSinogram
            ? tr('Memuat sinogram…', 'Loading sinograms…')
            : tr('Memuat frame citra CT…', 'Loading CT image frames…'),
      );
    }

    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }

    if (_frames.isEmpty) {
      return EmptyView(
        message: _prediction.isSinogram
            ? tr(
                'Tidak ada sinogram tersimpan di disk untuk sesi ini',
                'No sinograms stored on disk for this session',
              )
            : tr(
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
                  _prediction.isSinogram
                      ? tr('Sebelum / Sesudah', 'Before / After')
                      : tr(
                          'Bandingkan Asli / Hasil',
                          'Compare Original / Output',
                        ),
                  _prediction.isSinogram
                      ? tr('Galeri Sinogram', 'Sinogram Gallery')
                      : tr('Galeri Frame', 'Frame Gallery'),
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
                      '${_frames.length - generatedCount} ${_prediction.isSinogram ? tr('diunggah', 'uploaded') : tr('asli', 'original')}, '
                      '$generatedCount ${_prediction.isSinogram ? tr('dipulihkan', 'restored') : tr('hasil AI', 'AI generated')}',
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
    final originalFrame = hasPair ? _originalFor(targetFrame) : null;
    final isSinogram = _prediction.isSinogram;
    final before = isSinogram
        ? tr('Sebelum', 'Before')
        : tr('Asli', 'Original');
    final after = isSinogram ? tr('Sesudah', 'After') : tr('Hasil', 'Output');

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
            beforeLabel: originalFrame != null && !isSinogram
                ? '$before (${originalFrame.name})'
                : before,
            afterLabel: isSinogram ? after : '$after (${targetFrame.name})',
            singleModeBadge: tr('CITRA ASLI', 'ORIGINAL IMAGE'),
          ),
          const SizedBox(height: 14),

          if (isSinogram) ...[
            _SinogramNotes(
              sinograms: _prediction.sinograms,
              shown: targetFrame.name,
            ),
            const SizedBox(height: 14),
          ],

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
                          'Perbandingan ${isSinogram ? 'Sinogram' : 'Frame'} ${originalFrame.name} vs ${targetFrame.name}',
                          '${isSinogram ? 'Sinogram' : 'Frame'} Comparison ${originalFrame.name} vs ${targetFrame.name}',
                        )
                      : tr(
                          'Pratinjau ${isSinogram ? 'Sinogram' : 'Frame'} ${targetFrame.name}',
                          '${isSinogram ? 'Sinogram' : 'Frame'} Preview ${targetFrame.name}',
                        ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  widget.prediction.expiryLabel(isId: LocaleProvider.isIndonesian(context)),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (generated.length > 1) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(
                            '${isSinogram ? 'Sinogram Dipulihkan' : 'Frame Hasil AI'} (${_selectedPairIndex + 1} / ${generated.length})',
                            '${isSinogram ? 'Restored Sinogram' : 'AI Output Frame'} (${_selectedPairIndex + 1} / ${generated.length})',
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

/// What the restoration did: the gap in the sinogram on screen, a warning when
/// that gap is wide, and every file that was refused with the reason.
class _SinogramNotes extends StatelessWidget {
  final List<SinogramDetail> sinograms;

  /// Name of the restored file being compared.
  final String shown;

  const _SinogramNotes({required this.sinograms, required this.shown});

  @override
  Widget build(BuildContext context) {
    final isId = LocaleProvider.isIndonesian(context);
    String tr(String id, String en) => isId ? id : en;
    final small = Theme.of(context).textTheme.bodySmall;
    final current = sinograms.where((s) => s.output == shown).firstOrNull;
    final refused = sinograms.where((s) => !s.isRestored).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (current != null)
          _panel(
            color: current.needsChecking
                ? AppColors.statusWarningLight
                : AppColors.surfaceCard,
            border: current.needsChecking
                ? AppColors.statusWarning
                : AppColors.borderSubtle,
            child: Text(
              tr(
                '${current.missingRows} dari ${current.totalRows} baris dipulihkan. '
                    'Celah terlebar ${current.widestGapRows} baris (${current.gapText(isId: true)} dari tinggi)'
                    '${current.needsChecking ? ', jadi hasilnya perlu diperiksa sebelum dipakai.' : '.'}'
                    '${current.scan == null ? '' : ' Diolah sebagai pemindaian ${current.scan!.wireName}°.'}',
                '${current.missingRows} of ${current.totalRows} rows restored. '
                    'Widest gap ${current.widestGapRows} rows (${current.gapText(isId: false)} of the height)'
                    '${current.needsChecking ? ', so check the result before using it.' : '.'}'
                    '${current.scan == null ? '' : ' Processed as a ${current.scan!.wireName}° scan.'}',
              ),
              style: small?.copyWith(color: AppColors.textPrimary),
            ),
          ),
        if (current != null && refused.isNotEmpty) const SizedBox(height: 10),
        if (refused.isNotEmpty)
          _panel(
            color: AppColors.statusErrorLight,
            border: AppColors.statusError,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(
                    '${refused.length} sinogram ditolak',
                    '${refused.length} sinograms refused',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (final item in refused) ...[
                  const SizedBox(height: 8),
                  Text(
                    item.source,
                    style: small?.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    item.reasonText(isId: isId),
                    style: small?.copyWith(color: AppColors.textPrimary),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _panel({
    required Color color,
    required Color border,
    required Widget child,
  }) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color,
      borderRadius: AppRadius.cardBorder,
      border: Border.all(color: border),
    ),
    child: child,
  );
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
        // A sinogram can be 64 pixels wide; without the expand it would be
        // drawn at that size, smaller than the slider handle on top of it.
        return SizedBox.expand(
          child: Image.memory(
            snapshot.data!,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
          ),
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
