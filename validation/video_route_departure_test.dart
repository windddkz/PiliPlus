import 'package:PiliPlus/router/video_route_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _DeparturePage extends StatefulWidget {
  const _DeparturePage(this.observer, this.statuses);
  final RouteObserver<GetPageRoute> observer;
  final List<AnimationStatus> statuses;
  @override
  State<_DeparturePage> createState() => _DeparturePageState();
}

class _DeparturePageState extends State<_DeparturePage> with RouteAware {
  Animation<double>? departure;
  void record(AnimationStatus status) => widget.statuses.add(status);
  @override
  void initState() {
    super.initState();
    widget.observer.subscribe(this, Get.routing.route as GetPageRoute);
  }

  @override
  void didPushNext() {
    departure = ModalRoute.of(context)!.secondaryAnimation!
      ..addStatusListener(record);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) record(departure!.status);
    });
  }

  @override
  void dispose() {
    departure?.removeStatusListener(record);
    widget.observer.unsubscribe(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _ReturnRecorder with RouteAware {
  final events = <String>[];

  @override
  void didPushNext() => events.add('covered');

  @override
  Future<void> didPopNext() async {
    events.add('return-start');
    await WidgetsBinding.instance.endOfFrame;
    events.add('return-frame');
  }
}

void main() {
  tearDown(Get.reset);
  testWidgets(
    'two returns can await the same frame',
    (tester) async {
      final observer = RouteObserver<GetPageRoute>();
      await tester.pumpWidget(
        VideoRouteApp(
          initialRoute: '/',
          navigatorObservers: [observer],
          getPages: [
            GetPage(name: '/', page: () => const SizedBox.expand()),
            GetPage(name: '/videoV', page: () => const SizedBox.expand()),
            GetPage(name: '/member', page: () => const SizedBox.expand()),
          ],
        ),
      );
      await tester.pumpAndSettle();
      Get.toNamed<dynamic>('/videoV');
      await tester.pumpAndSettle();
      final recorder = _ReturnRecorder();
      observer.subscribe(recorder, Get.routing.route as GetPageRoute);
      Get.toNamed<dynamic>('/member');
      await tester.pumpAndSettle();
      Get
        ..back<dynamic>()
        ..toNamed<dynamic>('/member', preventDuplicates: false)
        ..back<dynamic>();
      expect(recorder.events, [
        'covered',
        'return-start',
        'covered',
        'return-start',
      ]);
      await tester.pumpAndSettle();
      expect(
        recorder.events.where((event) => event == 'return-frame'),
        hasLength(2),
      );
      observer.unsubscribe(recorder);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final target in ['/videoV', '/member']) {
    for (final transition in [
      Transition.native,
      Transition.zoom,
      Transition.fadeIn,
      Transition.rightToLeft,
    ]) {
      testWidgets(
        'departure follows $target with $transition through enter and return',
        (
          tester,
        ) async {
          final observer = RouteObserver<GetPageRoute>();
          final statuses = <AnimationStatus>[];
          await tester.pumpWidget(
            VideoRouteApp(
              initialRoute: '/',
              defaultTransition: transition,
              navigatorObservers: [observer],
              getPages: [
                GetPage(name: '/', page: () => const SizedBox.expand()),
                GetPage(name: '/member', page: () => const SizedBox.expand()),
                GetPage(
                  name: '/videoV',
                  page: () => _DeparturePage(observer, statuses),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();
          Get.toNamed<dynamic>('/videoV');
          await tester.pumpAndSettle();
          Get.toNamed<dynamic>(target, preventDuplicates: false);
          await tester.pump();
          await tester.pump();
          expect(statuses.last, AnimationStatus.forward);
          await tester.pump(const Duration(milliseconds: 80));
          expect(statuses.last, AnimationStatus.forward);
          await tester.pumpAndSettle();
          expect(statuses.last, AnimationStatus.completed);
          Get.back<dynamic>();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          expect(statuses.last, AnimationStatus.reverse);
          await tester.pumpAndSettle();
          expect(statuses.last, AnimationStatus.dismissed);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }
}
