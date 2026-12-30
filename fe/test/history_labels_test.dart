import 'package:flutter_test/flutter_test.dart';

import 'package:fe/models/pagination.dart';
import 'package:fe/models/prediction.dart';

/// The two labels under a prediction in the history list.
///
/// `GET /predictions` sends no `from`/`to`, and the range read "0-0 of 17" on a
/// page that was plainly showing fifteen rows. The retention label was written
/// in English only, and counted a year of retention in hours.
void main() {
  Map<String, dynamic> page(int current) => {
    'current_page': current,
    'per_page': 15,
    'total': 17,
    'last_page': 2,
  };

  Prediction expiring(DateTime? at, {DateTime? deleted}) => Prediction.fromJson({
    'id': 1,
    'job_id': 'job-1',
    'status': 'completed',
    'input_files_count': 2,
    'output_files_count': 1,
    'created_at': '2026-12-28T00:00:00Z',
    'expires_at': at?.toUtc().toIso8601String(),
    'files_deleted_at': deleted?.toUtc().toIso8601String(),
  });

  // Half a unit of slack, so the seconds this test takes cannot change the
  // number it is looking for.
  DateTime inFuture(Duration d) =>
      DateTime.now().add(d + const Duration(seconds: 30));

  group('page range', () {
    test('is worked out from the page number when the server omits it', () {
      expect(Pagination.fromJson(page(1)).rangeLabel, '1-15 of 17');
    });

    test('stops at the total on the last page', () {
      expect(Pagination.fromJson(page(2)).rangeLabel, '16-17 of 17');
    });

    test('keeps the range the server did send', () {
      final sent = {...page(1), 'from': 3, 'to': 9};
      expect(Pagination.fromJson(sent).rangeLabel, '3-9 of 17');
    });
  });

  group('retention label', () {
    test('is Indonesian when the app is', () {
      final p = expiring(inFuture(const Duration(hours: 5)));
      expect(p.expiryLabel(isId: true), 'Tersisa 5 jam');
      expect(p.expiryLabel(isId: false), '5h left');
    });

    test('counts long retention in days, not thousands of hours', () {
      final p = expiring(inFuture(const Duration(days: 364)));
      expect(p.expiryLabel(isId: true), 'Tersisa 364 hari');
      expect(p.expiryLabel(isId: false), '364d left');
    });

    test('counts the last hour in minutes', () {
      final p = expiring(inFuture(const Duration(minutes: 45)));
      expect(p.expiryLabel(isId: true), 'Tersisa 45 menit');
      expect(p.expiryLabel(isId: false), '45m left');
    });

    test('says when the files are gone', () {
      final p = expiring(null, deleted: DateTime(2026, 12, 27));
      expect(p.expiryLabel(isId: true), 'Kedaluwarsa');
      expect(p.expiryLabel(isId: false), 'Expired');
    });

    test('says when the window has just closed', () {
      final p = expiring(DateTime.now().subtract(const Duration(minutes: 1)));
      expect(p.expiryLabel(isId: true), 'Segera dihapus');
      expect(p.expiryLabel(isId: false), 'Expiring now');
    });
  });
}
