import 'package:flutter_test/flutter_test.dart';

import 'package:fe/screens/admin/admin_shell.dart';
import 'package:fe/screens/user/user_shell.dart';

/// Pinned navigation order and v1.0 parity checks for Researcher & Admin shells.
void main() {
  test('both roles no longer include the removed research assistant', () {
    expect(UserSection.values.map((s) => s.name), isNot(contains('assistant')));
    expect(AdminSection.values.map((s) => s.name), isNot(contains('assistant')));
  });

  test('the researcher sections include account settings in swipe order', () {
    expect(UserSection.values.first, UserSection.dashboard);
    expect(
      UserSection.values.map((s) => s.name).toList(),
      ['dashboard', 'analysis', 'history', 'activity', 'messages', 'account'],
    );
  });

  test('stepping stops at both ends rather than wrapping', () {
    expect(nextSection(UserSection.dashboard, -1), UserSection.dashboard);
    expect(nextSection(UserSection.values.last, 1), UserSection.values.last);
  });

  test('stepping moves exactly one place', () {
    expect(nextSection(UserSection.dashboard, 1), UserSection.analysis);
    expect(nextSection(UserSection.history, -1), UserSection.analysis);
  });

  test('the admin sections keep Dashboard first and include storage, queue, account', () {
    expect(AdminSection.values.first, AdminSection.dashboard);
    final names = AdminSection.values.map((s) => s.name).toList();
    expect(names, containsAll(['storage', 'queue', 'account', 'messages', 'models', 'news', 'users', 'accessRequests']));
  });

  test('admin stepping clamps and moves one place', () {
    expect(nextAdminSection(AdminSection.dashboard, -1), AdminSection.dashboard);
    expect(nextAdminSection(AdminSection.dashboard, 1), AdminSection.users);
    expect(
      nextAdminSection(AdminSection.values.last, 1),
      AdminSection.values.last,
    );
  });

  test('training tabs remain removed for both roles', () {
    expect(UserSection.values.map((s) => s.name), isNot(contains('training')));
    expect(AdminSection.values.map((s) => s.name), isNot(contains('training')));
  });
}
