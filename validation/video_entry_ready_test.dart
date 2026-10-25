import 'dart:async';

import 'package:PiliPlus/router/video_route_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _Page extends StatefulWidget {
  const _Page(this.ready, this.contentKey, this.painted);
  final Completer<void> ready;
  final GlobalKey contentKey;
  final List<int> painted;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    VideoRouteApp.holdEntry(context, widget.ready.future);
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: widget.contentKey,
    painter: _PaintProbe(widget.painted),
    child: const SizedBox.expand(),
  );
}

class _PaintProbe extends CustomPainter {
  _PaintProbe(this.painted);
  final List<int> painted;
  @override
  void paint(Canvas canvas, Size size) {
    painted.add(1);
    canvas.drawRect(Offset.zero & size, Paint());
  }

  @override
  bool shouldRepaint(_PaintProbe oldDelegate) => true;
}

void main() {
  tearDown(Get.reset);
  for (final mode in [
    'ready',
    'error',
    'timeout',
    'pop',
    'remove',
    'covered',
    'disabled',
    'reduced',
    'dependencies',
  ]) {
    testWidgets('source-less entry readiness: $mode', (tester) async {
      final ready = Completer<void>();
      final key = GlobalKey();
      final painted = <int>[];
      final changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      await tester.pumpWidget(
        VideoRouteApp(
          initialRoute: '/',
          defaultTransition: mode == 'disabled'
              ? Transition.noTransition
              : Transition.rightToLeft,
          builder: (context, child) => ValueListenableBuilder<int>(
            valueListenable: changes,
            builder: (context, value, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: mode == 'reduced',
                textScaler: TextScaler.linear(1 + value / 10),
              ),
              child: child!,
            ),
          ),
          getPages: [
            GetPage(name: '/', page: () => const SizedBox.expand()),
            GetPage(name: '/videoV', page: () => _Page(ready, key, painted)),
            GetPage(name: '/other', page: () => const SizedBox.expand()),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final result = Get.toNamed<dynamic>('/videoV');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final route = Get.routing.route! as GetPageRoute;
      if (mode == 'disabled' || mode == 'reduced') {
        expect(route.animation!.value, 1);
      } else {
        expect(
          route.animation!.value,
          0,
          reason: 'keep source visible until output or bounded deadline',
        );
        expect(
          painted,
          isNotEmpty,
          reason: 'destination must paint to create its native window',
        );
      }
      if (mode == 'dependencies') {
        changes.value++;
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 50));
      } else if (mode == 'pop') {
        Get.back<dynamic>(result: 7);
      } else if (mode == 'remove') {
        await tester.pumpWidget(const SizedBox.shrink());
      } else if (mode == 'covered') {
        Get.toNamed<void>('/other');
        await tester.pump();
      } else if (mode == 'error') {
        ready.completeError(StateError('output unavailable'));
      } else if (mode == 'timeout') {
        await tester.pump(const Duration(milliseconds: 80));
      } else {
        ready.complete();
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      if (mode == 'dependencies' || mode == 'timeout') {
        expect(
          route.animation!.value,
          greaterThan(0),
          reason: 'deadline must not restart on dependency changes',
        );
      }
      if (mode == 'covered') {
        ready.complete();
        await tester.pumpAndSettle();
        Get.back<void>();
      }
      await tester.pumpAndSettle();
      if (mode == 'pop') {
        expect(await result, 7);
        expect(find.byKey(key), findsNothing);
      } else if (mode != 'remove') {
        expect(route.animation!.value, 1);
        Get.back<dynamic>();
        await tester.pumpAndSettle();
      }
      if (!ready.isCompleted) ready.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
