import 'dart:io';

import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';
import 'package:PiliPlus/pages/search_panel/all/widgets/user.dart';
import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/router/video_route_app.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('pili-search-entry-');
    Hive.init(temp.path);
    GStorage.setting = await Hive.openBox('setting');
  });
  tearDown(Get.reset);
  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });

  testWidgets('UP preview supplies its own cover to the video route', (
    tester,
  ) async {
    final video =
        SearchVideoItemModel.fromJson({
            'aid': 170001,
            'bvid': 'BV17x411w7KC',
            'title': 'preview video',
            'pic': '',
            'duration': '1:00',
            'pubdate': 1700000000,
            'play': 1,
            'danmaku': 0,
          })
          ..cid = 123
          ..dimension = Dimension(width: 640, height: 360);
    await tester.pumpWidget(
      VideoRouteApp(
        initialRoute: '/',
        getPages: [
          GetPage(
            name: '/',
            page: () => Scaffold(
              body: SearchAllUserItem(
                item: SearchUser(
                  mid: 1,
                  uname: 'UP preview',
                  level: 0,
                  fans: 1,
                  videos: 1,
                  res: [video],
                ),
              ),
            ),
          ),
          GetPage(
            name: '/videoV',
            page: () => const Scaffold(body: Text('playing')),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('preview video'));
    await tester.pumpAndSettle();
    final arguments = Get.arguments as Map;
    expect(arguments['bvid'], video.bvid);
    expect(arguments['cid'], 123);
    final entry = arguments['videoEntry'] as VideoEntrySnapshot?;
    expect(entry, isNotNull);
    expect(entry!.image, isNotNull);
    Get.back<void>();
    await tester.pumpAndSettle();
    expect(find.text('preview video'), findsOneWidget);
    expect(entry.image, isNull);
  });
}
