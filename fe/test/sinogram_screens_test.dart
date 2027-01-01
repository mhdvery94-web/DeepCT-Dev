import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fe/models/model_task.dart';
import 'package:fe/models/pagination.dart';
import 'package:fe/models/prediction.dart';
import 'package:fe/models/prediction_frame.dart';
import 'package:fe/screens/user/frame_gallery_screen.dart';
import 'package:fe/screens/user/prediction_history_screen.dart';
import 'package:fe/screens/user/upload_screen.dart';
import 'package:fe/services/api_client.dart';
import 'package:fe/services/me_service.dart';
import 'package:fe/services/prediction_service.dart';
import 'package:fe/services/upload_resume_store.dart';
import 'package:fe/utils/archive_source.dart';
import 'package:fe/widgets/model_status_strip.dart';

const _models = [
  AvailableModel(
    id: 1, name: 'STU-Net', version: 'v1', status: 'online', isAvailable: true,
  ),
  AvailableModel(
    id: 2, name: 'NAFNet', version: 'v1', status: 'online', isAvailable: true,
    task: ModelTask.sinogram,
  ),
];

class _FakeMeService extends MeService {
  @override
  Future<List<AvailableModel>> models() async => _models;
}

class _FakePredictionService extends PredictionService {
  final List<String> asked = [];
  final List<(int, ScanType?)> started = [];

  @override
  Future<void> start(int id, {ScanType? scanType}) async =>
      started.add((id, scanType));

  static final Uint8List _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );

  @override
  Future<PendingUpload?> pendingUpload() async => null;

  /// The list row the screen is opened from carries no per-file details; only
  /// this call does.
  @override
  Future<Prediction> show(int id) async => Prediction.fromJson({
    ..._row,
    'frame_provenance': [
      {
        'frame': 'a_restored.tif', 'source': 'a.tif', 'status': 'restored',
        'missing_rows': 40, 'total_rows': 180, 'widest_gap_rows': 40,
        'widest_gap_percent': 22.2, 'quality': 'warning', 'scan': '180',
      },
      {
        'frame': null, 'source': 'z9.tif', 'status': 'rejected',
        'reason_code': 'gap_too_wide', 'reason': 'Celah 41% terlalu lebar.',
      },
    ],
  });

  @override
  Future<List<PredictionFrame>> frames(int id) async => const [
    PredictionFrame(name: 'a.tif', kind: 'input', size: 10),
    PredictionFrame(name: 'z9.tif', kind: 'input', size: 10),
    PredictionFrame(name: 'a_restored.tif', kind: 'output', size: 10),
  ];

  @override
  Future<Uint8List> framePreview({
    required int id,
    required String name,
    int size = 160,
  }) async {
    asked.add(name);
    return _png;
  }
}

/// Hands the upload screen one sinogram, as if the researcher picked it.
class _OneSinogram extends FilePickerPlatform {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
  }) async => FilePickerResult([
    PlatformFile(name: 'a.tif', size: 4, bytes: Uint8List(4)),
  ]);
}

/// Takes the upload, and refuses to start it [refusals] times.
class _FakeUploadService extends _FakePredictionService {
  int refusals;
  int? uploadedFor;

  _FakeUploadService({this.refusals = 0});

  @override
  Future<Prediction> upload({
    required ArchiveSource source,
    required int modelId,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    uploadedFor = modelId;
    return Prediction.fromJson({..._row, 'status': 'uploaded'});
  }

  @override
  Future<void> start(int id, {ScanType? scanType}) async {
    if (refusals-- > 0) throw const ApiException('Model sedang offline.');
    await super.start(id, scanType: scanType);
  }
}

/// The history list with one sinogram upload nobody has started.
class _FakeHistoryService extends _FakePredictionService {
  @override
  Future<PaginatedResult<Prediction>> list({
    int page = 1,
    int perPage = 15,
    String? status,
    String? search,
  }) async => PaginatedResult(
    items: [Prediction.fromJson({..._row, 'status': 'uploaded'})],
    pagination: Pagination(
      currentPage: 1, lastPage: 1, perPage: perPage, total: 1,
    ),
  );
}

const _row = {
  'id': 5, 'job_id': 'job-5', 'status': 'completed',
  'task': 'sinogram_restoration',
  'input_files_count': 2, 'output_files_count': 1,
};

void main() {
  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('choosing the sinogram model changes what may be uploaded', (
    tester,
  ) async {
    ModelStatusStrip.debugLoader = () async => _models;
    addTearDown(() => ModelStatusStrip.debugLoader = null);

    await show(tester, UploadScreen(
      meService: _FakeMeService(),
      service: _FakePredictionService(),
    ));

    expect(find.textContaining('dua frame bernomor'), findsOneWidget);
    expect(find.textContaining('64–256 piksel'), findsNothing);

    await tester.tap(find.text('NAFNet v1').last);
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('dua frame bernomor'), findsNothing);
    expect(find.textContaining('64–256 piksel'), findsOneWidget);
    expect(find.textContaining('Pilih Sinogram'), findsWidgets);
    await close(tester);
  });

  /// Pick the sinogram model, 180°, and one file, then press the one button.
  Future<List<Prediction>> runOnce(
    WidgetTester tester,
    _FakeUploadService service,
  ) async {
    ModelStatusStrip.debugLoader = () async => _models;
    addTearDown(() => ModelStatusStrip.debugLoader = null);
    final platform = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _OneSinogram();
    addTearDown(() => FilePickerPlatform.instance = platform);

    final queued = <Prediction>[];
    await show(tester, UploadScreen(
      meService: _FakeMeService(), service: service, onQueued: queued.add,
    ));
    expect(find.text('Jenis pemindaian'), findsNothing);

    await tester.tap(find.text('NAFNet v1').last);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const Key('scan-180')));
    await tester.pump();
    // Packing the file runs off the UI isolate, which needs real time.
    await tester.runAsync(() async {
      await tester.tap(find.text('Ketuk untuk Memilih Sinogram'));
      for (var i = 0; i < 100 && find.text('sinogram.zip').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    await tester.tap(find.text('Jalankan Prediksi'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return queued;
  }

  testWidgets('one button uploads the files and runs the chosen model', (
    tester,
  ) async {
    final service = _FakeUploadService();
    final queued = await runOnce(tester, service);

    expect(service.uploadedFor, 2);
    expect(service.started, [(5, ScanType.half)]);
    expect(queued.single.id, 5);
    await close(tester);
  });

  testWidgets('a run the server refuses is kept and can be tried again', (
    tester,
  ) async {
    final service = _FakeUploadService(refusals: 1);
    final queued = await runOnce(tester, service);

    expect(service.started, isEmpty);
    expect(queued, isEmpty);
    expect(find.text('Model sedang offline.'), findsOneWidget);

    await tester.tap(find.text('Jalankan Prediksi').first);
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.started, [(5, ScanType.half)]);
    expect(queued.single.id, 5);
    await close(tester);
  });

  testWidgets('starting an uploaded sinogram asks for the scan type first', (
    tester,
  ) async {
    final service = _FakeHistoryService();
    await show(tester, PredictionHistoryScreen(service: service));

    await tester.tap(find.byKey(const Key('prediction-start-5')));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(service.started, isEmpty);
    expect(find.text('Jenis pemindaian'), findsOneWidget);

    await tester.tap(find.byKey(const Key('scan-180')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('scan-start')));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(service.started, [(5, ScanType.half)]);
    await close(tester);
  });

  testWidgets('backing out of the scan type starts nothing', (tester) async {
    final service = _FakeHistoryService();
    await show(tester, PredictionHistoryScreen(service: service));

    await tester.tap(find.byKey(const Key('prediction-start-5')));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(service.started, isEmpty);
    await close(tester);
  });

  testWidgets('a restored sinogram is shown beside its own input', (
    tester,
  ) async {
    final service = _FakePredictionService();
    await show(tester, FrameGalleryScreen(
      prediction: Prediction.fromJson(_row), service: service,
    ));

    expect(service.asked, containsAll(['a.tif', 'a_restored.tif']));
    // Sinogram file names are long, so on a phone the two labels would run into
    // each other; the names are in the caption below instead.
    expect(find.text('Sebelum'), findsOneWidget);
    expect(find.text('Sesudah'), findsOneWidget);
    expect(find.textContaining('a.tif vs a_restored.tif'), findsOneWidget);
    expect(find.textContaining(RegExp('frame', caseSensitive: false)),
      findsNothing,
   );
    await close(tester);
  });

  testWidgets('a small sinogram is enlarged to fill the viewer', (
    tester,
  ) async {
    await show(tester, FrameGalleryScreen(
      prediction: Prediction.fromJson(_row), service: _FakePredictionService(),
    ));

    for (final image in find.byType(Image).evaluate()) {
      expect(image.size!.height, greaterThan(300));
    }
    expect(find.byType(Image), findsNWidgets(2));
    await close(tester);
  });

  testWidgets('wide gaps are flagged and refused files keep their reason', (
    tester,
  ) async {
    await show(tester, FrameGalleryScreen(
      prediction: Prediction.fromJson(_row), service: _FakePredictionService(),
    ));

    expect(find.textContaining('22,2%'), findsOneWidget);
    expect(find.textContaining('perlu diperiksa'), findsOneWidget);
    expect(find.textContaining('pemindaian 180°'), findsOneWidget);
    expect(find.text('z9.tif'), findsOneWidget);
    expect(find.text('Celah 41% terlalu lebar.'), findsOneWidget);
    await close(tester);
  });
}
