import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/models/common/video/audio_quality.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/common/video/video_quality.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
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
import 'package:media_kit/media_kit.dart' show PlayerState, PlatformPlayer;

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
  Future<void> updatePlayer({
    int? videoQuality,
    bool? automatic,
    NetworkSource? source,
  }) async {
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

class _QualityPlayer implements OfficialPlayer {
  @override
  final state = PlayerState();
  int smoothCalls = 0;
  late void Function(int?) onSwitch;
  @override
  Future<void> setVideoQuality(int? quality) async {
    smoothCalls++;
    onSwitch(quality);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QualityController implements PlPlayerController {
  @override
  final _QualityPlayer videoPlayerController = _QualityPlayer();
  @override
  late DataSource dataSource;
  @override
  PlayerStatus playerStatus = PlayerStatus.completed;
  @override
  final isBuffering = false.obs;
  @override
  final buffered = 0.obs;
  @override
  final backendRevision = 0.obs;
  @override
  final onlyPlayAudio = false.obs;
  @override
  final dataStatus = DataStatus.loaded.obs;
  @override
  bool cacheAutomaticVideo = false;
  Duration? initialSeek;
  @override
  int? cacheVideoQa;
  @override
  bool get tempPlayerConf => true;
  @override
  bool get enableBlock => false;
  @override
  bool get showDmChart => false;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #setDataSource) {
      dataSource = invocation.positionalArguments.single as DataSource;
      initialSeek = invocation.namedArguments[#seekTo] as Duration?;
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

class _QualityDetail extends VideoDetailController {
  final _controller = _QualityController();
  @override
  _QualityController get plPlayerController => _controller;
  int opens = 0;
  Duration? reopenedPosition;
  bool? reopenedPlaying;
  @override
  Future<void> playerInit({
    bool? autoplay,
    bool autoFullScreenFlag = false,
    bool? automatic,
    NetworkSource? source,
  }) async {
    opens++;
    reopenedPosition = playedTime;
    reopenedPlaying = autoplay;
    await super.playerInit(
      autoplay: autoplay,
      autoFullScreenFlag: autoFullScreenFlag,
      automatic: automatic,
      source: source,
    );
  }

  @override
  void onClose() {}
}

class _PgcSkipConfig with BlockConfigMixin {}

class _ColdPgcDetail extends _QualityDetail {
  @override
  final blockConfig = _PgcSkipConfig();
  @override
  PlatformPlayer? get player => null;
  @override
  bool get preInitPlayer => false;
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

  for (final fromHistory in [false, true]) {
    test('initial position validates duration, history=$fromHistory', () async {
      final c = _ColdPgcDetail()
        ..args = {}
        ..aid = 1
        ..heroTag = 'resume-bounds'
        ..isVertical = false.obs
        ..bvid = 'BV-resume-bounds'
        ..cid = 1.obs
        ..isFileSource = false
        ..videoType = VideoType.ugc
        ..autoPlay = false
        ..data = PlayUrlModel.fromJson({
          ...response([80]),
          'timelength': 154180,
        })
        ..currentDecodeFormats = VideoDecodeFormatType.HEVC
        ..preferCodecs = [VideoDecodeFormatType.HEVC];
      c.currentVideoQa.value = VideoQuality.fromCode(80);
      c.firstVideo = c.findVideoByQa(80);
      c.videoUrl = c.firstVideo.baseUrl;
      c.vttSubtitlesIndex.value = 0;
      for (final milliseconds in [-1, 0, 150000, 154180, 271000]) {
        final position = Duration(milliseconds: milliseconds);
        c
          ..defaultST = fromHistory ? null : position
          ..playedTime = fromHistory ? position : null;
        await c.playerInit(autoplay: false);
        expect(
          c.plPlayerController.initialSeek ?? Duration.zero,
          Duration(
            milliseconds: milliseconds > 0 && milliseconds < 154180
                ? milliseconds
                : 0,
          ),
        );
      }
      c.onDelete();
    });
  }

  for (final mode in [
    SkipType.skipOnce,
    SkipType.alwaysSkip,
    SkipType.skipManually,
  ]) {
    for (final seconds in [0, 60, 141, 200, 1250]) {
      test('PGC cold start $seconds seconds with ${mode.name}', () async {
        await GStorage.setting.put(SettingBoxKey.pgcSkipType, mode.index);
        await GStorage.setting.put(SettingBoxKey.blockToast, false);
        addTearDown(() async {
          await GStorage.setting.delete(SettingBoxKey.pgcSkipType);
          await GStorage.setting.delete(SettingBoxKey.blockToast);
        });
        final c = _ColdPgcDetail()
          ..args = {}
          ..aid = 1
          ..heroTag = 'pgc-cold-start'
          ..isVertical = false.obs
          ..bvid = 'BV-pgc-skip'
          ..cid = 1.obs
          ..isFileSource = false
          ..videoType = VideoType.pgc
          ..autoPlay = false
          ..data = PlayUrlModel.fromJson({
            ...response([80]),
            'timelength': 1327253,
          })
          ..currentDecodeFormats = VideoDecodeFormatType.HEVC
          ..preferCodecs = [VideoDecodeFormatType.HEVC]
          ..defaultST = Duration(seconds: seconds);
        c.currentVideoQa.value = VideoQuality.fromCode(80);
        c.firstVideo = c.findVideoByQa(80);
        c.videoUrl = c.firstVideo.baseUrl;
        c.vttSubtitlesIndex.value = 0;
        // The initial player does not exist when playview supplies its clips.
        await c.handleSBData([
          SegmentItemModel.fromPgcJson({
            'clip_type': 1,
            'start': 0,
            'end': 141,
          }, 1327253)!,
          SegmentItemModel.fromPgcJson({
            'clip_type': 2,
            'start': 1201,
            'end': 1289,
          }, 1327253)!,
        ]);
        await c.playerInit(autoplay: false);
        final automatic = mode != SkipType.skipManually;
        final expected = automatic && seconds < 141
            ? 141
            : automatic && seconds >= 1201 && seconds < 1289
            ? 1289
            : seconds;
        expect(
          c.plPlayerController.initialSeek ?? Duration.zero,
          Duration(seconds: expected),
        );
        // Reopening a source must retain the once-only choice for this episode.
        c.defaultST = const Duration(seconds: 60);
        await c.playerInit(autoplay: false);
        expect(
          c.plPlayerController.initialSeek,
          Duration(
            seconds:
                mode == SkipType.alwaysSkip ||
                    (mode == SkipType.skipOnce && seconds >= 141)
                ? 141
                : 60,
          ),
        );
        c.resetBlock();
        c.onDelete();
      });
    }
  }

  for (final phase in [
    'paused',
    'completed',
    'completes-during-switch',
    'replaced-source',
  ]) {
    final completed = phase == 'completed';
    final reopens = completed || phase == 'completes-during-switch';
    for (final quality in [80, null]) {
      testWidgets('quality selection $phase target=$quality', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            builder: FlutterSmartDialog.init(),
            home: const SizedBox(),
          ),
        );
        final raw = response([120, 80]);
        final dash = raw['dash'] as Map;
        for (final track in dash['video'] as List) {
          track['bandwidth'] = track['id'] == 120 ? 4000 : 1000;
        }
        dash['audio'] = [
          {
            'id': 30280,
            'base_url': 'https://media.invalid/audio',
            'bandwidth': 128,
          },
        ];
        final c = _QualityDetail()
          ..args = {}
          ..aid = 1
          ..heroTag = 'quality-test'
          ..isVertical = false.obs
          ..bvid = 'BV-quality-eof'
          ..cid = 1.obs
          ..isFileSource = false
          ..videoType = VideoType.ugc
          ..data = PlayUrlModel.fromJson(raw, retainSnapshot: true)
          ..currentAudioQa = AudioQuality.fromCode(30280)
          ..currentDecodeFormats = VideoDecodeFormatType.HEVC
          ..preferCodecs = [VideoDecodeFormatType.HEVC];
        c.currentVideoQa.value = VideoQuality.fromCode(120);
        c.vttSubtitlesIndex.value = 0;
        final controller = c.plPlayerController;
        final player = controller.videoPlayerController;
        player.state
          ..completed = completed
          ..position = const Duration(seconds: 60)
          ..duration = const Duration(seconds: 60);
        controller.playerStatus = completed
            ? PlayerStatus.completed
            : PlayerStatus.paused;
        await c.updatePlayer(videoQuality: 120, automatic: false);
        c.opens = 0;
        final old = controller.dataSource as NetworkSource;
        DashTrack freshTrack(DashTrack track) => DashTrack(
          source: '${track.source}?fresh=1',
          id: track.id,
          bandwidth: track.bandwidth,
          codecs: track.codecs,
          urls: ['${track.source}?fresh=1', '${track.source}?backup=1'],
        );
        final ladder = old.videoTracks.map(freshTrack).toList();
        final audio = freshTrack(old.audioTrack!);
        final fresh = NetworkSource(
          videoSource: ladder.first.source,
          audioSource: audio.source,
          videoTrack: ladder.first,
          audioTrack: audio,
          videoTracks: ladder,
          officialPreloadToken: old.officialPreloadToken,
          onRefreshed: old.onRefreshed,
          refresh: old.refresh,
          onVideoQuality: old.onVideoQuality,
        );
        old.onRefreshed!(old, fresh);
        player.onSwitch = (target) {
          if (phase == 'completes-during-switch' ||
              phase == 'replaced-source') {
            player.state.completed = true;
            if (phase == 'replaced-source') {
              controller.dataSource = (controller.dataSource as NetworkSource)
                  .withVideoSelection(120);
            }
            throw StateError('Playback completed during switch');
          }
          controller.dataSource = (controller.dataSource as NetworkSource)
              .withVideoSelection(target);
        };
        await tester.runAsync(() => c.selectVideoQuality(quality));
        expect(player.smoothCalls, completed ? 0 : 1);
        expect(c.opens, reopens ? 1 : 0);
        if (reopens) {
          expect(c.reopenedPosition, Duration.zero);
          expect(c.reopenedPlaying, false);
        }
        final source = controller.dataSource as NetworkSource;
        expect(
          source.automaticVideo,
          phase != 'replaced-source' && quality == null,
        );
        if (phase == 'replaced-source') {
          expect(source.videoTrack!.id, 120);
        } else if (quality != null) {
          expect(source.videoTrack!.id, quality);
        }
        expect(source.audioTrack!.id, 30280);
        expect(source.audioSource, audio.source);
        expect(source.videoTracks, orderedEquals(ladder));
        if (reopens) {
          final returned = c.networkSource(automatic: quality == null);
          expect(returned.videoSource, source.videoSource);
          expect(returned.audioSource, source.audioSource);
          expect(returned.videoTracks, orderedEquals(ladder));
        }
        expect(c.qualityChanging.value, false);
        c.onDelete();
        await tester.pumpAndSettle();
      });
    }
  }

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
