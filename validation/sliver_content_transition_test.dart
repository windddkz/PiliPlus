import 'package:PiliPlus/common/widgets/sliver_content_transition.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(Get.reset);
  for (final duringFade in [false, true]) {
    testWidgets('runtime motion setting is respected, fading=$duringFade', (
      tester,
    ) async {
      final scene = ValueNotifier('A');
      addTearDown(scene.dispose);
      await tester.pumpWidget(
        GetMaterialApp(
          defaultTransition: Transition.rightToLeft,
          home: ValueListenableBuilder(
            valueListenable: scene,
            builder: (_, value, _) => CustomScrollView(
              slivers: [
                SliverContentTransition(
                  scene: value,
                  child: SliverToBoxAdapter(child: Text(value)),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (duringFade) {
        scene.value = 'B';
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
      }
      Get.rootController.defaultTransition = Transition.noTransition;
      scene.value = 'C';
      await tester.pump();
      expect(find.text('C'), findsOneWidget);
      expect(find.text('A'), findsNothing);
      expect(
        tester
            .widget<SliverFadeTransition>(find.byType(SliverFadeTransition))
            .opacity
            .value,
        1,
      );
      expect(
        tester
            .widget<SliverIgnorePointer>(find.byType(SliverIgnorePointer))
            .ignoring,
        isFalse,
      );
      Get.rootController.defaultTransition = Transition.rightToLeft;
      scene.value = 'D';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text('C'), findsOneWidget);
      expect(
        tester
            .widget<SliverFadeTransition>(find.byType(SliverFadeTransition))
            .opacity
            .value,
        closeTo(.5, .01),
      );
      await tester.pumpAndSettle();
      expect(find.text('D'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('replacement fades, drops superseded data, and blocks old taps', (
    tester,
  ) async {
    final scene = ValueNotifier((Object(), 'A'));
    addTearDown(scene.dispose);
    final tapped = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: scene,
          builder: (_, value, _) => CustomScrollView(
            slivers: [
              SliverContentTransition(
                scene: value.$1,
                child: SliverToBoxAdapter(
                  child: GestureDetector(
                    onTap: () => tapped.add(value.$2),
                    child: SizedBox(height: 100, child: Text(value.$2)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final sameScene = scene.value.$1;
    scene.value = (sameScene, 'A appended');
    await tester.pump();
    expect(
      tester
          .widget<SliverFadeTransition>(find.byType(SliverFadeTransition))
          .opacity
          .value,
      1,
    );
    scene.value = (Object(), 'B');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.text('A appended'), findsOneWidget);
    expect(
      TickerMode.valuesOf(tester.element(find.text('A appended'))).enabled,
      isFalse,
    );
    expect(
      tester
          .widget<SliverFadeTransition>(find.byType(SliverFadeTransition))
          .opacity
          .value,
      closeTo(.5, .01),
    );
    await tester.tap(find.text('A appended'), warnIfMissed: false);
    expect(tapped, isEmpty);
    scene.value = (Object(), 'C');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(find.text('B'), findsNothing);
    expect(find.text('C'), findsOneWidget);
    expect(TickerMode.valuesOf(tester.element(find.text('C'))).enabled, isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.text('C'));
    expect(tapped, ['C']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'returning to the current scene cancels replacement; dispose stops fade',
    (
      tester,
    ) async {
      final original = Object();
      final scene = ValueNotifier(original);
      addTearDown(scene.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: scene,
            builder: (_, value, _) => CustomScrollView(
              slivers: [
                SliverContentTransition(
                  scene: value,
                  child: SliverToBoxAdapter(
                    child: Text(
                      identical(value, original) ? 'original' : 'replacement',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      scene.value = Object();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      scene.value = original;
      await tester.pumpAndSettle();
      expect(find.text('original'), findsOneWidget);
      expect(find.text('replacement'), findsNothing);
      expect(
        tester
            .widget<SliverIgnorePointer>(find.byType(SliverIgnorePointer))
            .ignoring,
        isFalse,
      );
      expect(
        tester
            .widget<SliverFadeTransition>(find.byType(SliverFadeTransition))
            .opacity
            .value,
        1,
      );
      scene.value = Object();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('reduced motion replaces immediately', (tester) async {
    final scene = ValueNotifier('A');
    addTearDown(scene.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: ValueListenableBuilder(
            valueListenable: scene,
            builder: (_, value, _) => CustomScrollView(
              slivers: [
                SliverContentTransition(
                  scene: value,
                  child: SliverToBoxAdapter(child: Text(value)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    scene.value = 'B';
    await tester.pump();
    expect(find.text('B'), findsOneWidget);
    expect(find.text('A'), findsNothing);
    expect(
      tester
          .widget<SliverFadeTransition>(find.byType(SliverFadeTransition))
          .opacity
          .value,
      1,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
