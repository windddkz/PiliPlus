import 'dart:async';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/pages/video/related/controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _Related extends RelatedController {
  _Related() : super(autoQuery: false);
  final requests =
      <String, Completer<LoadingState<List<HotVideoItemModel>?>>>{};
  @override
  Future<LoadingState<List<HotVideoItemModel>?>> customGetData() =>
      (requests[bvid] = Completer<LoadingState<List<HotVideoItemModel>?>>())
          .future;
}

void main() {
  tearDown(Get.reset);
  testWidgets('video change supersedes pending related response', (
    tester,
  ) async {
    late _Related controller;
    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: '/',
        getPages: [
          GetPage(name: '/', page: () => const SizedBox()),
          GetPage(
            name: '/detail',
            page: () {
              controller = Get.put(_Related());
              return const SizedBox();
            },
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    Get.toNamed<dynamic>('/detail', arguments: {'bvid': 'A'});
    await tester.pumpAndSettle();
    final a = controller.queryData();
    controller.bvid = 'B';
    final b = controller.queryData();
    expect(controller.requests.keys, ['A', 'B']);
    controller.requests['B']!.complete(const Success([]));
    await b;
    controller.requests['A']!.complete(const Error('old A'));
    await a;
    expect(
      controller.loadingState.value,
      isA<Success<List<HotVideoItemModel>?>>(),
    );
    expect(controller.isLoading, isFalse);
    controller.bvid = 'C';
    final c = controller.queryData();
    Get.delete<_Related>();
    controller.requests['C']!.complete(const Error('closed C'));
    await c;
    expect(
      controller.loadingState.value,
      isA<Success<List<HotVideoItemModel>?>>(),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
