import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:fe/services/connection_monitor.dart';
import 'package:fe/services/locale_provider.dart';
import 'package:fe/widgets/connection_status_dot.dart';

void main() {
  setUp(() {
    ConnectionMonitor.testMode = true;
  });

  tearDown(() {
    ConnectionMonitor.testMode = false;
  });

  Color? extractDotColor(WidgetTester tester) {
    final containers = tester
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .toList();
    for (final c in containers) {
      final dec = c.decoration;
      if (dec is BoxDecoration && dec.shape == BoxShape.circle) {
        return dec.color;
      }
    }
    return null;
  }

  testWidgets('ConnectionStatusDot shows green, yellow, and red colors only', (
    tester,
  ) async {
    final monitor = ConnectionMonitor.instance;
    monitor.stateNotifier.value = ServerConnectionState.connected;

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => LocaleProvider(),
        child: const MaterialApp(
          home: Scaffold(body: Center(child: ConnectionStatusDot())),
        ),
      ),
    );
    await tester.pump();

    // Pure color indicator — no visible text widgets rendered inside the dot.
    expect(find.descendant(of: find.byType(ConnectionStatusDot), matching: find.byType(Text)), findsNothing);
    expect(extractDotColor(tester), const Color(0xFF22C55E));

    monitor.stateNotifier.value = ServerConnectionState.reconnecting;
    await tester.pump(const Duration(milliseconds: 250));
    expect(extractDotColor(tester), const Color(0xFFF59E0B));

    monitor.stateNotifier.value = ServerConnectionState.disconnected;
    await tester.pump(const Duration(milliseconds: 250));
    expect(extractDotColor(tester), const Color(0xFFEF4444));
  });
}
