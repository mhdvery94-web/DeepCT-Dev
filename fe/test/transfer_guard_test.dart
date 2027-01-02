import 'dart:async';

import 'package:fe/services/app_language.dart';
import 'package:fe/services/transfer_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('id.go.brin.neutronct/transfer');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];

  void answer(Future<Object?>? Function(MethodCall)? handler) =>
      messenger.setMockMethodCallHandler(channel, handler);

  setUp(() {
    calls.clear();
    answer((call) async {
      calls.add([call.method, ?call.arguments?['title']].join(' '));
      return null;
    });
  });
  tearDown(() {
    AppLanguage.code = 'id';
    answer(null);
  });

  test('overlapping transfers share one service', () async {
    final first = Completer<int>();
    final second = Completer<int>();
    final a = TransferGuard.upload(() => first.future);
    final b = TransferGuard.download(() => second.future);
    first.complete(1);
    expect(await a, 1);
    await pumpEventQueue();
    expect(calls, ['start Mengunggah ke DeepCT']);
    second.complete(2);
    expect(await b, 2);
    await pumpEventQueue();
    expect(calls, ['start Mengunggah ke DeepCT', 'stop']);
  });

  test('stops after a failure, which still reaches the caller', () async {
    AppLanguage.code = 'en';
    await expectLater(
      TransferGuard.download(() async => throw StateError('offline')),
      throwsStateError,
    );
    await pumpEventQueue();
    expect(calls, ['start Downloading from DeepCT', 'stop']);
  });

  test('a refused service does not stop the transfer', () async {
    answer((_) async => throw PlatformException(code: 'NOT_STARTED'));
    expect(await TransferGuard.upload(() async => 3), 3);
    answer(null);
    expect(await TransferGuard.upload(() async => 4), 4);
  });
}
