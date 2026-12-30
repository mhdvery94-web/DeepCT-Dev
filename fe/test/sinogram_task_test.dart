import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fe/models/model_info.dart';
import 'package:fe/models/model_task.dart';
import 'package:fe/models/prediction.dart';
import 'package:fe/services/me_service.dart';
import 'package:fe/utils/frame_bundle.dart';

void main() {
  Map<String, dynamic> run(Object? details, {String? task = 'sinogram_restoration'}) => {
    'id': 7,
    'job_id': 'abc',
    'status': 'completed',
    'task': task,
    'input_files_count': 3,
    'output_files_count': 2,
    'frame_provenance': details,
  };

  final details = [
    {
      'frame': 'gigi_restored.tif', 'source': 'gigi.tif', 'status': 'restored',
      'missing_rows': 3, 'total_rows': 48, 'widest_gap_rows': 2,
      'widest_gap_percent': 4.2, 'quality': 'normal', 'scan': '180',
    },
    {
      'frame': 'mesin_restored.tif', 'source': 'mesin.tif', 'status': 'restored',
      'missing_rows': 20, 'total_rows': 100, 'widest_gap_rows': 20,
      'widest_gap_percent': 20, 'quality': 'warning',
    },
    {
      'frame': null, 'source': 'lebar.tif', 'status': 'rejected',
      'reason_code': 'gap_too_wide', 'reason': 'Celah terlalu lebar.',
    },
  ];

  test('the chosen model says what kind of data it reads', () {
    AvailableModel model(String? task) =>
        AvailableModel.fromJson({'id': 1, 'name': 'M', 'status': 'online', 'is_available': true, 'task': task});

    expect(model('sinogram_restoration').task, ModelTask.sinogram);
    expect(model('frame_interpolation').task, ModelTask.frames);
    // An API older than this app says nothing, and every model then read frames.
    expect(model(null).task, ModelTask.frames);
    expect(ModelInfo.fromJson({'id': 1, 'task': 'sinogram_restoration'}).task, ModelTask.sinogram);
  });

  test('the upload rules follow the chosen model', () {
    expect(ModelTask.frames.rules(isId: true).join(), contains('dua frame bernomor'));
    expect(ModelTask.sinogram.rules(isId: true).join(), isNot(contains('dua frame')));
    expect(ModelTask.sinogram.rules(isId: true).join(), contains('64–256 piksel'));
    expect(ModelTask.sinogram.rules(isId: false).join(), contains('64–256 pixels'));
  });

  test('each restored sinogram is paired with the file it came from', () {
    final prediction = Prediction.fromJson(run(details));

    expect(prediction.isSinogram, isTrue);
    expect(prediction.sourceOf('gigi_restored.tif'), 'gigi.tif');
    expect(prediction.sourceOf('mesin_restored.tif'), 'mesin.tif');
    expect(prediction.sourceOf('lain.tif'), isNull);
  });

  test('wide gaps and refusals stay visible beside the results', () {
    final [normal, wide, refused] = Prediction.fromJson(run(details)).sinograms;

    expect(normal.needsChecking, isFalse);
    expect(normal.widestGapPercent, 4.2);
    expect(wide.needsChecking, isTrue);
    expect(refused.isRestored, isFalse);
    expect(refused.reason, 'Celah terlalu lebar.');
  });

  test('each result says which scan type the model worked with', () {
    final [known, older, refused] = Prediction.fromJson(run(details)).sinograms;

    expect(known.scan, ScanType.half);
    // Runs made before the platform recorded it say nothing.
    expect(older.scan, isNull);
    expect(refused.scan, isNull);
  });

  test('the scan types use the names the API knows', () {
    expect(ScanType.values.map((t) => t.wireName), ['auto', '180', '360']);
  });

  test('sinogram details never appear as frame provenance, nor the reverse', () {
    expect(Prediction.fromJson(run(details)).frameProvenance, isEmpty);

    final frames = Prediction.fromJson(run([
      {'frame': 'frame_003.tif', 'index': 3, 'from': [1, 5], 'generation': 1, 'synthetic_parents': 0},
    ], task: null));
    expect(frames.isSinogram, isFalse);
    expect(frames.sinograms, isEmpty);
    expect(frames.frameProvenance.single.rightIndex, 5);
  });

  test('sinograms are bundled under their own archive name', () async {
    final bundle = await bundleFrames([
      (name: 'gigi.tif', bytes: Uint8List.fromList([1, 2, 3])),
    ], filename: ModelTask.sinogram.archiveName);

    expect(bundle.filename, 'sinogram.zip');
    expect(ZipDecoder().decodeBytes(bundle.bytes).files.single.name, 'gigi.tif');
  });
}
