import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/common/widgets/video_preload_scope.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('mixed horizontal previews and rows follow the viewport', () {
    final cards = <Rect?>[
      const Rect.fromLTWH(0, 0, 140, 80),
      const Rect.fromLTWH(150, 0, 140, 80),
      const Rect.fromLTWH(300, 0, 140, 80),
      const Rect.fromLTWH(0, 100, 300, 80),
      const Rect.fromLTWH(0, 200, 300, 80),
      const Rect.fromLTWH(0, 300, 300, 80),
      null,
    ];
    var order = orderedPreloadCards(cards, const Rect.fromLTWH(0, 0, 300, 200));
    expect(order.indices, [0, 1, 3, 4, 5, 2, 6]);
    expect(order.visibleCount, 3);
    order = orderedPreloadCards(cards, const Rect.fromLTWH(0, 200, 300, 200));
    expect(order.indices, [4, 5, 0, 1, 2, 3, 6]);
    expect(order.visibleCount, 2);
    // Horizontal movement makes the third preview clickable; the first leaves.
    cards[0] = cards[0]!.shift(const Offset(-150, 0));
    cards[1] = cards[1]!.shift(const Offset(-150, 0));
    cards[2] = cards[2]!.shift(const Offset(-150, 0));
    order = orderedPreloadCards(cards, const Rect.fromLTWH(0, 0, 300, 200));
    expect(order.indices, [1, 2, 3, 4, 5, 0, 6]);
    expect(order.visibleCount, 3);
  });

  group('optional search CID lookup', () {
    late Directory temp;
    late Future<Map<String, dynamic>> Function() respond;
    late RequestOptions request;
    setUpAll(() async {
      temp = await Directory.systemTemp.createTemp('pili-search-preload-');
      Hive.init(temp.path);
      GStorage.setting = await Hive.openBox('setting');
      GStorage.localCache = await Hive.openBox('cache');
      Request();
      Request.dio.interceptors.clear();
      Request.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            request = options;
            expect(options.path, Api.ab2c);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: await respond(),
              ),
            );
          },
        ),
      );
    });
    tearDownAll(() async {
      Request.dio.close(force: true);
      await Hive.close();
      await temp.delete(recursive: true);
    });
    test(
      'background lookup supplies CID and dimensions, foreground keeps part',
      () async {
        respond = () async => {
          'code': 0,
          'data': [
            {
              'cid': 11,
              'dimension': {'width': 1080, 'height': 1920},
            },
            {'cid': 22},
          ],
        };
        final page = await SearchHttp.ab2cWithDimension(
          bvid: 'BV-test',
          prefetch: true,
        );
        expect(page!.cid, 11);
        expect(page.dimension!.height, 1920);
        expect(request.extra['playUrlPrefetch'], isTrue);
        expect(request.cancelToken!.isCancelled, isTrue);
        expect(
          (await SearchHttp.ab2cWithDimension(bvid: 'BV-test', part: 2))!.cid,
          22,
        );
        expect(request.extra['playUrlPrefetch'], isNull);
      },
    );
    test(
      'failure and timeout stay optional and cancel their request',
      () async {
        respond = () async => {'code': -404, 'message': 'unavailable'};
        expect(
          await SearchHttp.ab2cWithDimension(bvid: 'BV-test', prefetch: true),
          isNull,
        );
        final delayed = Completer<Map<String, dynamic>>();
        respond = () => delayed.future;
        expect(
          await SearchHttp.ab2cWithDimension(bvid: 'BV-test', prefetch: true),
          isNull,
        );
        expect(request.cancelToken!.isCancelled, isTrue);
        delayed.complete({
          'code': 0,
          'data': [
            {'cid': 99},
          ],
        });
        await Future<void>.delayed(Duration.zero);
      },
    );
  });
}
