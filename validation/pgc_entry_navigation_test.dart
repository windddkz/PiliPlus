import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/router/video_route_app.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late Completer<Map<String, Object?>> response;
  late Completer<void> requested;
  late Map<String, dynamic> query;
  final episode = {
    'aid': 170001,
    'bvid': 'BV17x411w7KC',
    'cid': 123,
    'id': 7,
    'ep_id': 7,
    'cover': '',
    'title': 'sample',
  };
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('pili-pgc-entry-');
    Hive.init(temp.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('cache');
    Request();
    Request.dio.interceptors.clear();
    Request.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) async {
          expect([Api.pgcInfo, Api.pugvInfo], contains(o.path));
          query = o.queryParameters;
          requested.complete();
          h.resolve(
            Response(
              requestOptions: o,
              statusCode: 200,
              data: await response.future,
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
  setUp(() {
    response = Completer();
    requested = Completer();
  });
  tearDown(Get.reset);

  Future<GlobalKey> mount(WidgetTester tester, {bool disabled = false}) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      VideoRouteApp(
        initialRoute: '/',
        builder: FlutterSmartDialog.init(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: disabled),
            child: child!,
          ),
        ),
        getPages: [
          GetPage(
            name: '/',
            page: () => Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: key,
                  child: const SizedBox(
                    width: 90,
                    height: 120,
                    child: ColoredBox(color: Colors.blue),
                  ),
                ),
              ),
            ),
          ),
          GetPage(
            name: '/videoV',
            page: () => const Scaffold(body: Text('playing')),
          ),
          GetPage(
            name: '/other',
            page: () => const Scaffold(body: Text('other')),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    return key;
  }

  void reply({bool pugv = false, bool section = false}) => response.complete({
    'code': 0,
    pugv ? 'data' : 'result': {
      'season_id': 42,
      'type': 1,
      if (section)
        'section': [
          {
            'episodes': [episode],
          },
        ]
      else
        'episodes': [episode],
    },
  });

  for (final kind in ['pgc', 'section', 'pugv', 'uri-pgc', 'uri-pugv']) {
    testWidgets('$kind keeps source image and playback identity', (
      tester,
    ) async {
      final key = await mount(tester);
      final pugv = kind.contains('pugv');
      Future<void>? work;
      await tester.runAsync(() async {
        if (kind.startsWith('uri')) {
          expect(
            PageUtils.viewPgcFromUri(
              'bilibili://bangumi/play/ep7',
              isPgc: !pugv,
              progress: 12000,
              entryCoverKey: key,
            ),
            isTrue,
          );
        } else if (pugv) {
          work = PageUtils.viewPugv(
            seasonId: 42,
            epId: 7,
            progress: 12000,
            entryCoverKey: key,
          );
        } else {
          work = PageUtils.viewPgc(
            seasonId: 42,
            epId: 7,
            progress: 12000,
            entryCoverKey: key,
          );
        }
        await requested.future.timeout(const Duration(seconds: 3));
      });
      expect(requested.isCompleted, isTrue);
      expect(query['ep_id'].toString(), '7');
      await tester.runAsync(() async {
        reply(pugv: pugv, section: kind == 'section');
        if (work != null) await work;
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      final args = Get.arguments as Map;
      expect(args['cid'], 123);
      expect(args['progress'], 12000);
      expect(
        args['videoType'],
        pugv
            ? VideoType.pugv
            : kind == 'section'
            ? VideoType.ugc
            : VideoType.pgc,
      );
      final entry = args['videoEntry'] as VideoEntrySnapshot;
      expect(entry.rect.size, const Size(90, 120));
      expect(entry.image, isNotNull);
      entry.dispose();
      Get.back<void>();
      await tester.pumpAndSettle();
      expect(key.currentContext, isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final pugv in [false, true]) {
    for (final leave in ['covered', 'removed']) {
      testWidgets(
        'late ${pugv ? 'pugv' : 'pgc'} response after source $leave does not navigate',
        (tester) async {
          final key = await mount(tester);
          late Future<void> work;
          await tester.runAsync(() async {
            work = pugv
                ? PageUtils.viewPugv(epId: 7, entryCoverKey: key)
                : PageUtils.viewPgc(epId: 7, entryCoverKey: key);
            await requested.future.timeout(const Duration(seconds: 3));
          });
          expect(requested.isCompleted, isTrue);
          if (leave == 'removed') {
            Get.offNamed<void>('/other');
          } else {
            Get.toNamed<void>('/other');
          }
          await tester.pump(const Duration(seconds: 1));
          await tester.runAsync(() async {
            reply(pugv: pugv);
            await work;
            await Future<void>.delayed(Duration.zero);
          });
          // SmartDialog's close delay runs in the real I/O zone used above.
          await tester.runAsync(
            () => Future<void>.delayed(
              SmartDialog.config.loading.animationTime,
            ),
          );
          await tester.pumpAndSettle();
          expect(SmartDialog.config.loading.isExist, isFalse);
          expect(Get.currentRoute, '/other');
          expect(find.text('playing'), findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }
  for (final mode in ['disabled', 'missing-key', 'invalid-key']) {
    testWidgets('$mode opens without a source snapshot', (tester) async {
      final key = await mount(tester, disabled: mode == 'disabled');
      late Future<void> work;
      await tester.runAsync(() async {
        work = PageUtils.viewPgc(
          epId: 7,
          entryCoverKey: switch (mode) {
            'missing-key' => null,
            'invalid-key' => GlobalKey(),
            _ => key,
          },
        );
        await requested.future.timeout(const Duration(seconds: 3));
        reply();
        await work;
      });
      await tester.pumpAndSettle();
      expect((Get.arguments as Map)['videoEntry'], isNull);
      expect(find.text('playing'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
