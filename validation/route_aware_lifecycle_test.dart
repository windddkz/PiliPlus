import 'package:PiliPlus/common/widgets/route_aware_mixin.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _Page extends StatefulWidget {
  const _Page({super.key, this.subscribeToRoute = false});

  final bool subscribeToRoute;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with RouteAware, RouteAwareMixin {
  int builds = 0;
  final events = <String>[];

  @override
  void didPushNext() => events.add('covered:${observedRoute.isCurrent}');

  @override
  void didPopNext() => events.add('returned:${observedRoute.isCurrent}');

  @override
  Widget build(BuildContext context) {
    builds++;
    if (widget.subscribeToRoute) ModalRoute.of(context);
    return const SizedBox.expand();
  }
}

void main() {
  tearDown(Get.reset);

  for (final legacy in [true, false]) {
    testWidgets('route identity and rebuilds, inherited subscription=$legacy', (
      tester,
    ) async {
      final home = GlobalKey<_PageState>();
      final detail = GlobalKey<_PageState>();
      await tester.pumpWidget(
        GetMaterialApp(
          navigatorObservers: [routeObserver],
          initialRoute: '/',
          getPages: [
            GetPage(
              name: '/',
              page: () => _Page(key: home, subscribeToRoute: legacy),
            ),
            GetPage(
              name: '/detail',
              page: () => _Page(key: detail),
            ),
            GetPage(name: '/nested', page: () => const _Page()),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final homeState = home.currentState!;
      final homeRoute = homeState.observedRoute;
      final initialBuilds = homeState.builds;
      expect(homeRoute.isCurrent, isTrue);
      Get.toNamed<dynamic>('/detail');
      await tester.pumpAndSettle();
      final detailState = detail.currentState!;
      expect(homeState.observedRoute, same(homeRoute));
      expect(homeRoute.isCurrent, isFalse);
      expect(homeState.events, ['covered:false']);
      expect(
        homeState.builds,
        legacy ? greaterThan(initialBuilds) : initialBuilds,
      );
      final detailBuilds = detailState.builds;
      Get.toNamed<dynamic>('/nested');
      await tester.pumpAndSettle();
      expect(detailState.observedRoute.isCurrent, isFalse);
      Get.back<dynamic>();
      await tester.pumpAndSettle();
      expect(detailState.observedRoute.isCurrent, isTrue);
      expect(detailState.events, ['covered:false', 'returned:true']);
      expect(detailState.builds, detailBuilds);
      Get.back<dynamic>();
      await tester.pumpAndSettle();
      expect(homeRoute.isCurrent, isTrue);
      expect(homeState.events, ['covered:false', 'returned:true']);
      expect(
        homeState.builds,
        legacy ? greaterThan(initialBuilds) : initialBuilds,
      );
      expect(detail.currentState, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
