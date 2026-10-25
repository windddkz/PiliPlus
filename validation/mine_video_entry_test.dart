import 'dart:io';

import 'package:PiliPlus/models_new/history/history.dart';
import 'package:PiliPlus/models_new/history/list.dart';
import 'package:PiliPlus/models_new/later/list.dart';
import 'package:PiliPlus/pages/mine/widgets/history_item.dart';
import 'package:PiliPlus/pages/mine/widgets/later_item.dart';
import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/router/video_route_app.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('pili-mine-entry-');
    Hive.init(temp.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('cache');
    GStorage.video = await Hive.openBox('video');
    await GStorage.setting.put(SettingBoxKey.buvid, 'fixture-buvid');
  });
  tearDown(Get.reset);
  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });

  for (final history in [true, false]) {
    for (final disabled in [false, true]) {
      testWidgets('mine preview history=$history disabled=$disabled', (
        tester,
      ) async {
        final transition = disabled
            ? Transition.noTransition
            : Transition.rightToLeft;
        await tester.runAsync(
          () => GStorage.setting.put(
            SettingBoxKey.pageTransition,
            transition.index,
          ),
        );
        final item = history
            ? MineHistoryItem(
                item: HistoryItemModel(
                  title: 'preview',
                  cover: '',
                  history: History(
                    oid: 170001,
                    bvid: 'BV17x411w7KC',
                    cid: 123,
                    business: 'archive',
                  ),
                  progress: 12,
                  duration: 60,
                ),
                onPop: () {},
              )
            : MineLaterItem(
                item: LaterItemModel(
                  aid: 170001,
                  bvid: 'BV17x411w7KC',
                  cid: 123,
                  title: 'preview',
                  pic: '',
                  duration: 60,
                ),
                onPop: () {},
              );
        await tester.pumpWidget(
          VideoRouteApp(
            defaultTransition: transition,
            initialRoute: '/',
            getPages: [
              GetPage(
                name: '/',
                page: () => Scaffold(body: SizedBox(width: 180, child: item)),
              ),
              GetPage(
                name: '/videoV',
                page: () => const Scaffold(body: Text('playing')),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(' preview'));
        await tester.pumpAndSettle();
        final arguments = Get.arguments as Map;
        expect(arguments['bvid'], 'BV17x411w7KC');
        expect(arguments['cid'], 123);
        if (history) {
          expect(arguments['progress'], 12000);
        } else {
          expect(arguments['viewLater'], isTrue);
        }
        final snapshot = arguments['videoEntry'] as VideoEntrySnapshot?;
        if (disabled) {
          expect(snapshot, isNull);
        } else {
          expect(snapshot, isNotNull);
          expect(snapshot!.image, isNotNull);
          expect(snapshot.rect.size, const Size(180, 110));
        }
        Get.back<void>();
        await tester.pumpAndSettle();
        expect(find.text(' preview'), findsOneWidget);
        expect(snapshot?.image, isNull);
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }
  }
}
