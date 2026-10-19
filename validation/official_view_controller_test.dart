import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/widgets/official_view_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const handoff = MethodChannel('piliplus/official_player');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  for (final failure in [false, true]) {
    testWidgets('native disposal follows handoff; failure=$failure', (
      tester,
    ) async {
      final calls = <String>[];
      final ready = Completer<void>();
      messenger
        ..setMockMethodCallHandler(SystemChannels.platform_views, (
          call,
        ) async {
          calls.add(call.method);
          return null;
        })
        ..setMockMethodCallHandler(handoff, (call) async {
          expect(call.method, 'awaitVideoHandoff');
          expect(call.arguments, {'viewId': 42});
          calls.add('wait');
          await ready.future;
          if (failure) throw PlatformException(code: 'engine_detached');
          return null;
        });
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(SystemChannels.platform_views, null)
          ..setMockMethodCallHandler(handoff, null);
      });
      final view = PlatformViewsService.initExpensiveAndroidView(
        id: 42,
        viewType: 'piliplus/official_surface',
        layoutDirection: TextDirection.ltr,
      );
      final controller = OfficialViewController(view);
      expect(controller.viewId, 42);
      await controller.create();
      await controller.clearFocus();
      expect(calls, ['create', 'clearFocus']);
      final disposal = controller.dispose();
      expect(identical(disposal, controller.dispose()), isTrue);
      await tester.pump();
      expect(calls, ['create', 'clearFocus', 'wait']);
      ready.complete();
      await tester.pump();
      await disposal;
      expect(calls, ['create', 'clearFocus', 'wait', 'dispose']);
    });
  }

  testWidgets('unanswered handoff times out and still disposes once', (
    tester,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });
    final ready = Completer<void>();
    messenger.setMockMethodCallHandler(handoff, (_) => ready.future);
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(SystemChannels.platform_views, null)
        ..setMockMethodCallHandler(handoff, null);
    });
    final view = PlatformViewsService.initExpensiveAndroidView(
      id: 43,
      viewType: 'piliplus/official_surface',
      layoutDirection: TextDirection.ltr,
    );
    final controller = OfficialViewController(view);
    await controller.create();
    final disposal = controller.dispose();
    await tester.pump(const Duration(milliseconds: 349));
    expect(calls, ['create']);
    await tester.pump(const Duration(milliseconds: 2));
    await disposal;
    expect(calls, ['create', 'dispose']);
    ready.complete();
    await tester.pump();
    await controller.dispose();
    expect(calls, ['create', 'dispose']);
  });
}
