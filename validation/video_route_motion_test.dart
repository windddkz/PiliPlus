import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/router/video_route_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(Get.reset);
  for (final mode in [
    'card',
    'fallback',
    'disabled',
    'reduced',
    'system-reduced',
  ]) {
    final disabled =
        mode == 'disabled' || mode == 'reduced' || mode == 'system-reduced';
    testWidgets('video routes move in both directions, mode=$mode', (
      tester,
    ) async {
      if (mode == 'system-reduced') {
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      final video = GlobalKey();
      final cover = GlobalKey();
      VideoEntrySnapshot? snapshot;
      await tester.pumpWidget(
        VideoRouteApp(
          defaultTransition: mode == 'disabled'
              ? Transition.noTransition
              : Transition.rightToLeft,
          initialRoute: '/',
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: mode == 'reduced' || mode == 'system-reduced',
            ),
            child: child!,
          ),
          getPages: [
            GetPage(
              name: '/',
              page: () => Align(
                alignment: Alignment.bottomLeft,
                child: RepaintBoundary(
                  key: cover,
                  child: const SizedBox(
                    width: 160,
                    height: 90,
                    child: ColoredBox(color: Colors.orange),
                  ),
                ),
              ),
            ),
            GetPage(
              name: '/videoV',
              page: () => SizedBox.expand(
                key: video,
                child: const ColoredBox(color: Colors.blue),
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      if (mode == 'card') snapshot = VideoEntrySnapshot.capture(cover);
      Get.toNamed<dynamic>('/videoV', arguments: {'videoEntry': snapshot});
      await tester.pump();
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(video)).dx, disabled ? 0 : 800);
      await tester.pump(const Duration(milliseconds: 80));
      final entering = tester.getTopLeft(find.byKey(video)).dx;
      expect(entering, disabled ? 0 : greaterThan(0));
      expect(tester.getSize(find.byKey(video)), const Size(800, 600));
      expect(
        (Get.routing.route! as GetPageRoute).transitionDuration,
        disabled ? Duration.zero : const Duration(milliseconds: 200),
      );
      snapshot?.revealVideo();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(video)).dx, 0);
      Get.back<dynamic>();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      if (disabled) {
        expect(find.byKey(video), findsNothing);
      } else {
        expect(tester.getTopLeft(find.byKey(video)).dx, greaterThan(0));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(video), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
  testWidgets('nested video returns keep each route and its scroll position', (
    tester,
  ) async {
    final pages = List.generate(3, (_) => GlobalKey());
    final scrolls = List.generate(3, (_) => ScrollController());
    addTearDown(() {
      for (final scroll in scrolls) {
        scroll.dispose();
      }
    });
    await tester.pumpWidget(
      VideoRouteApp(
        initialRoute: '/',
        defaultTransition: Transition.rightToLeft,
        getPages: [
          GetPage(name: '/', page: () => const SizedBox.expand()),
          GetPage(
            name: '/videoV',
            page: () {
              final index = Get.arguments as int;
              return SizedBox.expand(
                key: pages[index],
                child: ListView.builder(
                  controller: scrolls[index],
                  itemExtent: 100,
                  itemCount: 30,
                  itemBuilder: (_, item) => Text('$index / $item'),
                ),
              );
            },
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    for (var index = 0; index < 3; index++) {
      Get.toNamed<dynamic>(
        '/videoV',
        arguments: index,
        preventDuplicates: false,
      );
      await tester.pumpAndSettle();
      scrolls[index].jumpTo(300.0 + index * 100);
      await tester.pump();
    }
    for (var index = 2; index >= 0; index--) {
      Get.back<dynamic>();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getTopLeft(find.byKey(pages[index])).dx, greaterThan(0));
      await tester.pumpAndSettle();
      if (index > 0) {
        expect(tester.getTopLeft(find.byKey(pages[index - 1])).dx, 0);
        expect(scrolls[index - 1].offset, 300.0 + (index - 1) * 100);
      }
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
