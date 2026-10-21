import 'dart:io';

import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _Detail extends VideoDetailController {
  final heights = <double>[];

  @override
  bool get isFullScreen => false;

  @override
  void refreshPage() => heights.add(animHeight);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('pili-geometry-test-');
    Hive.init(temp.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('cache');
    GStorage.watchProgress = await Hive.openBox<int>('watchProgress');
    Accounts.accountMode[AccountType.video.index] = AnonymousAccount();
  });
  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });

  for (final (portrait, offset, shouldExpand) in [
    (true, 0.0, false),
    (true, 200.0, false),
    (true, 349.05, false),
    (true, 353.5, false),
    (true, 353.500001, false),
    (true, 450.0, true),
    (false, 0.0, false),
    (false, 100.0, true),
  ]) {
    testWidgets('resume preserves a visible player: $portrait/$offset', (
      tester,
    ) async {
      final detail = _Detail()
        ..isVertical = portrait.obs
        ..minVideoHeight = 225
        ..maxVideoHeight = 578.5
        ..videoHeight = portrait ? 578.5 : 225
        ..animHeight = portrait ? 578.5 : 225;
      await tester.pumpWidget(
        MaterialApp(
          home: ListView(
            controller: detail.scrollCtr,
            children: const [SizedBox(height: 2000)],
          ),
        ),
      );
      addTearDown(() async {
        detail.animController?.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        detail.scrollCtr.dispose();
      });
      detail.scrollCtr.jumpTo(offset);
      detail.ensurePlayingVideoVisible();
      expect(detail.isExpanding, shouldExpand);
      await tester.pumpAndSettle();
      if (!shouldExpand) expect(detail.scrollCtr.offset, offset);
      detail
        ..isExpanding = false
        ..ensurePlayingVideoVisible();
      expect(detail.isExpanding, shouldExpand);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  for (final (portrait, offset) in [
    (false, 0.0),
    (false, 100.0),
    (true, 0.0),
    (true, 400.0),
    (true, 353.5),
  ]) {
    testWidgets('metadata resize starts at current height: $portrait/$offset', (
      tester,
    ) async {
      final detail = _Detail()
        ..cid = 1.obs
        ..isVertical = portrait.obs
        ..minVideoHeight = 225
        ..maxVideoHeight = 578.5
        ..videoHeight = portrait ? 578.5 : 225;
      await tester.pumpWidget(
        MaterialApp(
          home: ListView(
            controller: detail.scrollCtr,
            children: const [SizedBox(height: 2000)],
          ),
        ),
      );
      addTearDown(() async {
        detail.animController?.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        detail.scrollCtr.dispose();
      });

      detail.scrollCtr.jumpTo(offset);
      final from = detail.videoHeight - offset;
      final to = portrait ? 225.0 : 578.5;
      // File and online metadata use the same private height update method.
      detail.initFileSource(
        BiliDownloadEntryInfo(
          isCompleted: true,
          totalBytes: 0,
          downloadedBytes: 0,
          title: 'portrait',
          cover: '',
          preferedVideoQuality: 80,
          guessedTotalBytes: 0,
          totalTimeMilli: 100000,
          danmakuCount: 0,
          avid: 1,
          bvid: 'BV-test',
          pageData: PageInfo(
            cid: 1,
            page: 1,
            hasAlias: false,
            tid: 1,
            width: portrait ? 1920 : 1080,
            height: portrait ? 1080 : 1920,
          ),
        ),
      );
      if (detail.heights.isEmpty) await tester.pump();
      expect(detail.heights, isNotEmpty);
      expect(detail.heights.first, closeTo(from, .001));
      await tester.pumpAndSettle();
      expect(detail.heights.last, closeTo(to, .001));
      for (var i = 1; i < detail.heights.length; i++) {
        expect(
          detail.heights[i],
          to >= from
              ? greaterThanOrEqualTo(detail.heights[i - 1])
              : lessThanOrEqualTo(detail.heights[i - 1]),
        );
      }
      expect(tester.takeException(), isNull);
    });
  }
}
