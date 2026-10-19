import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/common/video/video_quality.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> response(List<int> qualities) => {
  'quality': qualities.first,
  'accept_quality': [120, 80],
  'support_formats': [
    for (final qa in [120, 80]) {'quality': qa},
  ],
  'dash': {
    'video': [
      for (final qa in qualities)
        {
          'id': qa,
          'codecs': 'hev1.1',
          'codecid': 12,
          'base_url': 'https://media.invalid/$qa',
        },
    ],
  },
};

// Exercise the real request/selection lifecycle; only native playback is replaced.
class _Detail extends VideoDetailController {
  int switches = 0;
  @override
  Future<void> updatePlayer({int? videoQuality, bool? automatic}) async {
    switches++;
    final video = findVideoByQa(videoQuality!);
    plPlayerController
      ..dataSource = NetworkSource(
        audioSource: null,
        videoSource: video.baseUrl!,
        videoTrack: DashTrack(
          source: video.baseUrl!,
          id: videoQuality,
          bandwidth: null,
          urls: [video.baseUrl!],
        ),
      )
      ..dataStatus.value = DataStatus.loaded;
  }

  @override
  void onClose() {} // No page was mounted and no native player was created.
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late Future<Map<String, Object?>> Function() reply;
  late Completer<void> requested;
  final queries = <int>[];

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('pili-quality-test-');
    Hive.init(temp.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('cache');
    await GStorage.setting.put(SettingBoxKey.tempPlayerConf, true);
    await GStorage.localCache.putAll({
      LocalCacheKey.mixinKey: '0123456789abcdef0123456789abcdef',
      LocalCacheKey.timeStamp: DateTime.now().millisecondsSinceEpoch,
    });
    VideoUtils.cdnService = CDNService.baseUrl;
    VideoUtils.disableAudioCDN = false;
    Request();
    Request.dio.interceptors.clear();
    Request.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) async {
          if (o.path != Api.ugcUrl && o.path != Api.ogvUrl) {
            h.reject(
              DioException(
                requestOptions: o,
                error: 'Unexpected network request',
              ),
            );
            return;
          }
          queries.add(
            (o.queryParameters['qn'] ?? o.data['video_param']['qn']) as int,
          );
          if (!requested.isCompleted) requested.complete();
          h.resolve(
            Response(requestOptions: o, statusCode: 200, data: await reply()),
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
    requested = Completer<void>();
    queries.clear();
    Accounts.accountMode[AccountType.video.index] = AnonymousAccount();
    reply = () async => {
      'code': 0,
      'data': response([120, 80]),
    };
  });

  for (final scenario in ['request-error', 'manual-play']) {
    testWidgets('entry cover yields to $scenario', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: RepaintBoundary(
            key: key,
            child: const ColoredBox(color: Colors.orange),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final snapshot = VideoEntrySnapshot.capture(key)!;
      final c = _Detail()
        ..args = {'videoEntry': snapshot}
        ..bvid = 'BV-entry-error'
        ..cid = 1.obs
        ..isFileSource = false
        ..videoType = VideoType.ugc;
      c.plPlayerController.cacheVideoQa = 80;
      expect(snapshot.videoReady, isFalse);
      if (scenario == 'request-error') {
        reply = () async => {'code': -404, 'message': 'Test unavailable'};
        await tester.runAsync(c.queryVideoUrl);
        expect(c.isQuerying, isFalse);
        expect(c.videoState.value, isFalse);
      } else {
        // No native player or auto-play is needed to expose the play button.
        expect(c.initPlayerIfNeeded(false), isNull);
      }
      expect(snapshot.videoReady, isTrue);
      snapshot.dispose();
      c.onDelete();
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  test('PGC playview retains episode 196 intro and outro ranges', () async {
    reply = () async => {
      'code': 0,
      'data': {
        'video_info': {
          ...response([120, 80]),
          'timelength': 1290000,
        },
        'video_extra': {
          'clip_info': [
            {'start': 30, 'end': 151, 'clip_type': 1},
            {'start': 1201, 'end': 1289, 'clip_type': 2},
          ],
        },
        'watch_progress': {'current_watch_progress': 364962},
      },
    };
    final result = await VideoHttp.videoUrl(
      bvid: 'BV-pgc-test',
      cid: 1,
      qn: 129,
      epid: 3854820,
      tryLook: false,
      videoType: VideoType.pgc,
    );
    final model = result.data;
    expect(model.clipInfoList?.map((c) => c.category), ['intro', 'outro']);
    expect(model.clipInfoList?.map((c) => c.segment), [
      [30000, 151000],
      [1201000, 1289000],
    ]);
    expect(model.lastPlayTime, 364962);
  });

  for (final scenario in [
    'recover',
    'denied',
    'error',
    'closed',
    'account',
    'source',
    'queued-account',
  ]) {
    testWidgets('quality retry: $scenario', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: const SizedBox(),
        ),
      );
      final c = _Detail()
        ..bvid = 'BV-test'
        ..cid = 1.obs
        ..isFileSource = false
        ..videoType = VideoType.ugc
        ..data = PlayUrlModel.fromJson(response([80]), retainSnapshot: true)
        ..currentDecodeFormats = VideoDecodeFormatType.HEVC
        ..preferCodecs = [VideoDecodeFormatType.HEVC];
      c.currentVideoQa.value = VideoQuality.fromCode(80);
      final source = NetworkSource(
        audioSource: null,
        videoSource: 'https://media.invalid/80',
      );
      c.plPlayerController.dataSource = source;
      final previous = c.data;
      await tester.runAsync(() async {
        final release = Completer<Map<String, Object?>>();
        reply = () => release.future;
        final pending = c.selectVideoQuality(120);
        await requested.future.timeout(const Duration(seconds: 3));
        expect(c.switches, 0);
        expect(c.plPlayerController.dataSource, same(source));
        Future<void>? queued;
        if (scenario == 'queued-account') queued = c.selectVideoQuality(120);
        if (scenario == 'closed') c.onDelete();
        if (scenario == 'account' || scenario == 'queued-account') {
          Accounts.accountMode[AccountType.video.index] = LoginAccount(
            BiliCookieJar.fromJson({'DedeUserID': '123', 'bili_jct': 'test'}),
            null,
            null,
          );
        }
        if (scenario == 'source') {
          c.plPlayerController.dataSource = NetworkSource(
            audioSource: null,
            videoSource: 'https://media.invalid/other',
          );
        }
        release.complete(
          scenario == 'error'
              ? {'code': -1, 'message': 'test request failure'}
              : {
                  'code': 0,
                  'data': response(scenario == 'denied' ? [80] : [120, 80]),
                },
        );
        await pending.timeout(const Duration(seconds: 5));
        if (queued != null) await queued.timeout(const Duration(seconds: 5));
      });
      expect(queries, [120]);
      if (scenario == 'recover') {
        expect(c.switches, 1);
        expect(c.data.dash!.video!.availableVideoQualities, contains(120));
        expect(c.data.lastPlayTime, 0);
        expect(c.currentVideoQa.value?.code, 120);
      } else {
        expect(c.switches, 0);
        expect(c.data, same(previous));
        expect(c.currentVideoQa.value?.code, 80);
      }
      unawaited(SmartDialog.dismiss(status: SmartStatus.allToast));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
    });
  }
}
