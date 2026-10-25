import 'dart:async';

import 'package:PiliPlus/router/video_route_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _Page extends StatefulWidget {
  const _Page(this.observer, this.ready, this.contentKey);
  final RouteObserver<GetPageRoute> observer;
  final Completer<void> ready;
  final GlobalKey contentKey;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with RouteAware {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.observer.subscribe(this, ModalRoute.of(context)! as GetPageRoute);
  }

  @override
  void didPop() => VideoRouteApp.holdReturn(context, widget.ready.future);

  @override
  void dispose() {
    widget.observer.unsubscribe(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(key: widget.contentKey);
}

void main() {
  tearDown(Get.reset);
  for (final mode in [
    'ready',
    'error',
    'timeout',
    'dispose',
    'disabled',
    'reduced',
    'gesture',
  ]) {
    testWidgets('return capture coordination: $mode', (tester) async {
      final observer = RouteObserver<GetPageRoute>();
      final ready = Completer<void>();
      final key = GlobalKey();
      await tester.pumpWidget(
        VideoRouteApp(
          initialRoute: '/',
          defaultTransition: mode == 'disabled'
              ? Transition.noTransition
              : Transition.rightToLeft,
          navigatorObservers: [observer],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: mode == 'reduced'),
            child: child!,
          ),
          getPages: [
            GetPage(name: '/', page: () => const SizedBox.expand()),
            GetPage(name: '/videoV', page: () => _Page(observer, ready, key)),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final result = Get.toNamed<dynamic>('/videoV');
      await tester.pumpAndSettle();
      final route = Get.routing.route! as GetPageRoute;
      final navigator = route.navigator!;
      if (mode == 'gesture') navigator.didStartUserGesture();
      Get.back<dynamic>(result: 7);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      if (mode == 'disabled' || mode == 'reduced') {
        expect(find.byKey(key), findsNothing);
        ready.complete();
      } else if (mode == 'gesture') {
        expect(tester.getTopLeft(find.byKey(key)).dx, greaterThan(0));
        ready.complete();
        navigator.didStopUserGesture();
      } else {
        expect(
          tester.getTopLeft(find.byKey(key)).dx,
          0,
          reason:
              'outgoing page must cover the target until its capture is ready',
        );
        if (mode == 'dispose') {
          await tester.pumpWidget(const SizedBox.shrink());
          ready.complete();
        } else if (mode == 'timeout') {
          await tester.pump(const Duration(milliseconds: 350));
        } else if (mode == 'error') {
          ready.completeError(StateError('capture failed'));
        } else {
          ready.complete();
        }
      }
      await tester.pumpAndSettle();
      expect(await result, 7);
      expect(find.byKey(key), findsNothing);
      if (!ready.isCompleted) ready.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
  testWidgets('popUntil completes navigation while two captures are pending', (
    tester,
  ) async {
    final observer = RouteObserver<GetPageRoute>();
    final captures = [Completer<void>(), Completer<void>()];
    final keys = [GlobalKey(), GlobalKey()];
    var created = 0;
    await tester.pumpWidget(
      VideoRouteApp(
        initialRoute: '/',
        navigatorObservers: [observer],
        getPages: [
          GetPage(name: '/', page: () => const SizedBox.expand()),
          GetPage(
            name: '/videoV',
            page: () {
              final index = created++;
              return _Page(observer, captures[index], keys[index]);
            },
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final first = Get.toNamed<dynamic>('/videoV');
    await tester.pumpAndSettle();
    final second = Get.toNamed<dynamic>('/videoV', preventDuplicates: false);
    await tester.pumpAndSettle();
    Get.key.currentState!.popUntil((route) => route.isFirst);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(await first, isNull);
    expect(await second, isNull);
    captures[1].complete();
    captures[0].complete();
    await tester.pumpAndSettle();
    expect(find.byType(_Page), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
