import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:fe/models/user_model.dart';
import 'package:fe/screens/auth/password_gate.dart';
import 'package:fe/services/auth_provider.dart';
import 'package:fe/theme/app_theme.dart';

/// An AuthProvider holding a user, without going near the network.
class _FakeAuth extends AuthProvider {
  _FakeAuth(this._fake);

  UserModel? _fake;

  @override
  UserModel? get user => _fake;

  @override
  void clearMustChangePassword() {
    final current = _fake;
    if (current == null) return;
    _fake = current.withPasswordChanged();
    notifyListeners();
  }
}

UserModel _user({required bool mustChange}) => UserModel(
  id: 2,
  name: 'Dr Sample Researcher',
  email: 'researcher@brin.go.id',
  role: 'user',
  isActive: true,
  mustChangePassword: mustChange,
);

Widget _host(AuthProvider auth) => ChangeNotifierProvider<AuthProvider>.value(
  value: auth,
  child: MaterialApp(
    theme: AppTheme.lightTheme,
    home: const PasswordGate(child: Scaffold(body: Text('THE CONSOLE'))),
  ),
);

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('lets a normal account straight through', (tester) async {
    await tester.pumpWidget(_host(_FakeAuth(_user(mustChange: false))));

    expect(find.text('THE CONSOLE'), findsOneWidget);
  });

  testWidgets('blocks an account still on its default password', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_FakeAuth(_user(mustChange: true))));

    expect(find.text('THE CONSOLE'), findsNothing);
    expect(find.text('Atur Kata Sandi Baru'), findsOneWidget);
  });

  testWidgets('offers signing out rather than trapping the account', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_FakeAuth(_user(mustChange: true))));

    expect(find.text('Keluar Sesi'), findsOneWidget);
  });

  testWidgets('has no cancel button — the step is not optional', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_FakeAuth(_user(mustChange: true))));

    expect(find.text('Batal'), findsNothing);
    expect(find.text('Simpan Kata Sandi'), findsOneWidget);
  });

  testWidgets('updates live password strength meter and checklist', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_FakeAuth(_user(mustChange: true))));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(3));

    // Weak password
    await tester.enterText(fields.at(1), 'abc');
    await tester.pump();
    expect(find.text('Lemah'), findsOneWidget);

    // Medium password (8+ chars + letters & digits)
    await tester.enterText(fields.at(1), 'Brin2026');
    await tester.pump();
    expect(find.text('Sedang'), findsOneWidget);

    // Strong password (8+ chars + letters & digits + symbol)
    await tester.enterText(fields.at(1), 'Brin@2026!');
    await tester.pump();
    expect(find.text('Kuat'), findsOneWidget);
    expect(find.text('Minimal 8 karakter'), findsOneWidget);
    expect(find.text('Kombinasi huruf dan angka'), findsOneWidget);
    expect(find.text('Minimal satu simbol unik'), findsOneWidget);
  });

  testWidgets('shows the console once the flag clears', (tester) async {
    final auth = _FakeAuth(_user(mustChange: true));
    await tester.pumpWidget(_host(auth));

    expect(find.text('THE CONSOLE'), findsNothing);

    auth.clearMustChangePassword();
    await tester.pumpAndSettle();

    expect(find.text('THE CONSOLE'), findsOneWidget);
  });

  testWidgets('a signed-out visitor is not held here', (tester) async {
    await tester.pumpWidget(_host(_FakeAuth(null)));

    expect(find.text('THE CONSOLE'), findsOneWidget);
  });
}
