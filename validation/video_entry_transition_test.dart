import 'dart:ui' as ui;

import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/router/video_route_app.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

final entryPaint = find.descendant(
  of: find.byType(VideoEntryTransition),
  matching: find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter != null,
  ),
);

Rect paintedBounds(WidgetTester tester) {
  Rect? bounds;
  expect(
    tester.renderObject<RenderCustomPaint>(entryPaint),
    paints..something(
      (method, arguments) {
        if (method != #drawRect) return false;
        bounds = arguments.first as Rect;
        return true;
      },
    ),
  );
  return bounds!;
}

void main() {
  tearDown(Get.reset);
  for (final mode in [
    'complete',
    'early-frame',
    'late-target',
    'delayed-frame',
    'interaction',
    'cancel',
    'cancel-loading',
    'cancel-handoff',
    'rotate',
    'disable-during-load',
  ]) {
    testWidgets(
      'entry paints live content and releases snapshot: $mode',
      (tester) async {
        final cover = GlobalKey();
        final updates = ValueNotifier(0);
        addTearDown(updates.dispose);
        VideoEntrySnapshot? snapshot;
        var playerTaps = 0;
        await tester.pumpWidget(
          VideoRouteApp(
            initialRoute: '/',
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
                page: () => ValueListenableBuilder<int>(
                  valueListenable: updates,
                  builder: (_, value, _) => Column(
                    children: [
                      SizeChangedLayoutNotifier(
                        child: SizedBox(
                          key: snapshot!.targetKey,
                          width: 800,
                          height: value == 2 ? 500 : 400,
                          child: GestureDetector(
                            onTap: () => playerTaps++,
                            child: ColoredBox(
                              color: value == 0 ? Colors.blue : Colors.green,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        snapshot = VideoEntrySnapshot.capture(cover);
        expect(snapshot, isNotNull);
        expect(snapshot!.image, isNotNull);
        final result = Get.toNamed<dynamic>(
          '/videoV',
          arguments: {'videoEntry': snapshot},
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect((Get.routing.route! as GetPageRoute).allowSnapshotting, isFalse);
        expect(
          (Get.routing.route! as GetPageRoute).transitionDuration,
          const Duration(milliseconds: 200),
        );
        expect(
          tester.renderObject<RenderCustomPaint>(entryPaint),
          paints..something(
            (method, arguments) {
              if (method != #drawImageRect) return false;
              final source = arguments[1] as Rect;
              final destination = arguments[2] as Rect;
              return (source.width / source.height -
                          destination.width / destination.height)
                      .abs() <
                  1e-6;
            },
          ),
        );
        updates.value = 1;
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.byWidgetPredicate(
            (widget) => widget is ColoredBox && widget.color == Colors.green,
          ),
          findsOneWidget,
        );
        if (mode == 'early-frame') snapshot.revealVideo();
        if (mode == 'late-target') updates.value = 2;
        if (mode == 'late-target' ||
            mode == 'complete' ||
            mode == 'early-frame' ||
            mode == 'delayed-frame' ||
            mode == 'interaction') {
          await tester.pump(const Duration(milliseconds: 250));
          expect(
            entryPaint,
            mode == 'early-frame' ? findsNothing : findsOneWidget,
          );
          if (mode == 'late-target') {
            expect(tester.getSize(find.byKey(snapshot.targetKey)).height, 500);
            expect(paintedBounds(tester).height, 500);
          }
          if (mode == 'complete' || mode == 'late-target') {
            snapshot.revealVideo();
            await tester.pump();
            expect(entryPaint, findsNothing);
            expect(snapshot.image, isNull);
          }
          if (mode == 'delayed-frame') {
            await tester.pump(const Duration(seconds: 5));
            expect(entryPaint, findsOneWidget);
            expect(snapshot.image, isNotNull);
            snapshot.revealVideo();
          }
        }
        if (mode == 'interaction') {
          await tester.pump(const Duration(seconds: 5));
          expect(snapshot.image, isNotNull);
          await tester.tapAt(paintedBounds(tester).center);
          expect(playerTaps, 1);
        }
        if (mode == 'cancel-handoff') {
          await tester.pump(const Duration(milliseconds: 250));
          snapshot.revealVideo();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 40));
        }
        if (mode == 'cancel-loading') {
          await tester.pump(const Duration(seconds: 5));
        }
        if (mode == 'cancel' ||
            mode == 'cancel-loading' ||
            mode == 'cancel-handoff') {
          final imageSize = mode == 'cancel-handoff'
              ? null
              : paintedBounds(tester).size;
          Get.back<dynamic>(result: 42);
          if (mode == 'cancel-loading') updates.value = 2;
          if (mode != 'cancel-handoff') {
            await tester.pump();
            await tester.pump(
              Duration(milliseconds: mode == 'cancel-loading' ? 160 : 40),
            );
            expect(entryPaint, findsOneWidget);
            final returningSize = paintedBounds(tester).size;
            expect(returningSize.width, closeTo(imageSize!.width, 1e-6));
            expect(returningSize.height, closeTo(imageSize.height, 1e-6));
            expect(snapshot.image, isNotNull);
          }
        }
        if (mode == 'disable-during-load') {
          await tester.pump(const Duration(seconds: 5));
          expect(snapshot.image, isNotNull);
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          await tester.pump();
        }
        if (mode == 'rotate') {
          tester.view.physicalSize =
              const Size(600, 800) * tester.view.devicePixelRatio;
          addTearDown(tester.view.resetPhysicalSize);
          await tester.pump();
          expect(entryPaint, findsNothing);
        }
        await tester.pumpAndSettle();
        expect(entryPaint, findsNothing);
        expect(snapshot.image, isNull);
        snapshot.revealVideo(); // Late callbacks after cancellation/release are harmless.
        if (mode != 'cancel' &&
            mode != 'cancel-loading' &&
            mode != 'cancel-handoff') {
          expect(
            find.byWidgetPredicate(
              (widget) => widget is ColoredBox && widget.color == Colors.green,
            ),
            findsOneWidget,
          );
          Get.back<dynamic>(result: 42);
          await tester.pumpAndSettle();
        }
        expect(await result, 42);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
  testWidgets('late dimensions repaint the cover in the same layout frame', (
    tester,
  ) async {
    final screen = GlobalKey();
    final cover = GlobalKey();
    final height = ValueNotifier(400.0);
    addTearDown(height.dispose);
    VideoEntrySnapshot? snapshot;
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: VideoRouteApp(
          initialRoute: '/',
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
              page: () => ColoredBox(
                color: Colors.green,
                child: ValueListenableBuilder<double>(
                  valueListenable: height,
                  builder: (_, value, _) => Column(
                    children: [
                      SizeChangedLayoutNotifier(
                        child: SizedBox(
                          key: snapshot!.targetKey,
                          width: 800,
                          height: value,
                          child: const ColoredBox(color: Colors.blue),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    snapshot = VideoEntrySnapshot.capture(cover)!;
    Get.toNamed<dynamic>('/videoV', arguments: {'videoEntry': snapshot});
    await tester.pumpAndSettle();
    // Only the child's layout changes: no route tick or extra repaint pump.
    for (final value in [420.0, 460.0, 500.0, 440.0, 360.0]) {
      height.value = value;
      await tester.pump(const Duration(milliseconds: 16));
      final image = await tester.runAsync(
        () =>
            (screen.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 1),
      );
      final bytes = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      Color pixel(int x, int y) {
        final offset = 4 * (y * image!.width + x);
        return Color.fromARGB(
          bytes!.getUint8(offset + 3),
          bytes.getUint8(offset),
          bytes.getUint8(offset + 1),
          bytes.getUint8(offset + 2),
        );
      }

      expect(
        pixel(400, value.toInt() - 30).toARGB32(),
        Colors.orange.toARGB32(),
        reason: 'cover height $value',
      );
      expect(
        pixel(400, value.toInt() + 10).toARGB32(),
        Colors.green.toARGB32(),
        reason: 'below player $value',
      );
      image!.dispose();
    }
    snapshot.revealVideo();
    await tester.pumpAndSettle();
    expect(snapshot.image, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  for (final offset in [0.0, 400.0]) {
    testWidgets(
      'entry reveals the previous page and preserves the card at $offset',
      (
        tester,
      ) async {
        final screen = GlobalKey();
        final cover = GlobalKey();
        final animation = AnimationController(vsync: tester, value: .5);
        addTearDown(animation.dispose);
        VideoEntrySnapshot? snapshot;
        Widget host(Widget child) => MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Theme(
              data: ThemeData(canvasColor: Colors.white),
              child: RepaintBoundary(
                key: screen,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Colors.pink),
                    child,
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(
          host(
            Align(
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
        );
        await tester.pump();
        snapshot = VideoEntrySnapshot.capture(cover)!;
        await tester.pumpWidget(
          host(
            Transform.translate(
              offset: Offset(offset, 0),
              child: VideoEntryTransition(
                snapshot: snapshot,
                animation: animation,
                child: ColoredBox(
                  color: Colors.green,
                  child: Column(
                    children: [
                      SizedBox(
                        key: snapshot.targetKey,
                        width: 800,
                        height: 400,
                        child: const ColoredBox(color: Colors.blue),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        Future<Color> pixel(int x, int y) async {
          final image = await tester.runAsync(
            () =>
                (screen.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 1),
          );
          final bytes = await tester.runAsync(
            () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
          );
          final offset = 4 * (y * image!.width + x);
          final color = Color.fromARGB(
            bytes!.getUint8(offset + 3),
            bytes.getUint8(offset),
            bytes.getUint8(offset + 1),
            bytes.getUint8(offset + 2),
          );
          image.dispose();
          return color;
        }

        expect(
          (await pixel(700, 100)).toARGB32(),
          Colors.pink.toARGB32(),
          reason: 'the previous page remains visible above the expanding card',
        );
        expect(
          (await pixel(700, 550)).toARGB32(),
          Colors.green.toARGB32(),
          reason: 'the mask must not cover the surrounding page',
        );
        expect(
          (await pixel((offset / 2 + 50).toInt(), 350)).toARGB32(),
          Colors.orange.toARGB32(),
          reason:
              'the source card can extend left of the sliding destination page',
        );
        animation.value = 1;
        await tester.pump();
        snapshot.revealVideo();
        await tester.pump();
        expect(
          (await pixel(700, 100)).toARGB32(),
          Colors.blue.toARGB32(),
          reason: 'first frame must reveal the live player, not a page-colored overlay',
        );
        expect(snapshot.image, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
  for (final mode in ['unpainted', 'offscreen', 'removed', 'partial']) {
    testWidgets('capture handles a $mode source card', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Stack(
              children: [
                Positioned(
                  left: mode == 'offscreen'
                      ? 810
                      : mode == 'partial'
                      ? 750
                      : 20,
                  top: 20,
                  child: Offstage(
                    offstage: mode == 'unpainted',
                    child: RepaintBoundary(
                      key: key,
                      child: const SizedBox(
                        width: 100,
                        height: 80,
                        child: ColoredBox(color: Colors.orange),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (mode == 'unpainted') {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        expect(boundary.hasSize, isTrue);
        expect(boundary.debugNeedsPaint, isTrue);
      } else if (mode == 'removed') {
        await tester.pumpWidget(const SizedBox.shrink());
        expect(key.currentContext, isNull);
      }
      final snapshot = VideoEntrySnapshot.capture(key);
      if (mode == 'partial') {
        expect(snapshot, isNotNull);
        expect(snapshot!.rect, const Rect.fromLTWH(750, 20, 100, 80));
        expect(snapshot.image, isNotNull);
        snapshot.dispose();
        expect(snapshot.image, isNull);
      } else {
        expect(snapshot, isNull);
      }
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
  testWidgets('missing and reduced-motion cells skip the snapshot', (
    tester,
  ) async {
    expect(VideoEntrySnapshot.capture(GlobalKey()), isNull);
    final key = GlobalKey();
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(800, 600),
          disableAnimations: true,
        ),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: key,
            child: const SizedBox(width: 100, height: 100),
          ),
        ),
      ),
    );
    expect(VideoEntrySnapshot.capture(key), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
