import 'package:PiliPlus/http/recommendation_client.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/play_url_prefetch.dart';
import 'package:PiliPlus/http/preload_queue.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/home/rcmd/result.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models/pgc_lcf.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models/video/play/selection.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:PiliPlus/models_new/pgc/pgc_rank/pgc_rank_item_model.dart';
import 'package:PiliPlus/models_new/popular/popular_precious/data.dart';
import 'package:PiliPlus/models_new/popular/popular_series_list/list.dart';
import 'package:PiliPlus/models_new/popular/popular_series_one/data.dart';
import 'package:PiliPlus/models_new/triple/triple_result.dart';
import 'package:PiliPlus/models_new/video/video_ai_conclusion/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_note_list/data.dart';
import 'package:PiliPlus/models_new/video/video_play_info/data.dart';
import 'package:PiliPlus/models_new/video/video_relation/data.dart';
import 'package:PiliPlus/models_new/video/video_shot/data.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/app_sign.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:PiliPlus/utils/request_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/subtitle_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:dio/dio.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint, kDebugMode;
import 'package:protobuf/protobuf.dart';

/// view层根据 status 判断渲染逻辑
abstract final class VideoHttp {
  static const _playbackCacheKey = 'officialRecentPlayback';
  static DateTime? _lastPlaybackSave;
  static final _prefetch = PlayUrlPrefetch(
    readPlayback: (account) {
      try {
        final stored = GStorage.localCache.get(_playbackCacheKey);
        if (stored is Map && stored['account'] == (account as Account).mid) {
          return stored['rows'];
        }
      } catch (error) {
        if (kDebugMode) {
          debugPrint('Read playback history: ${error.runtimeType}');
        }
      }
      return null;
    },
    writePlayback: (account, rows) => GStorage.localCache.put(
      _playbackCacheKey,
      {'account': (account as Account).mid, 'rows': rows},
    ),
    onAccountChanged: () {
      _lastPlaybackSave = null;
      preloadQueue.clearReturns();
      OfficialPlayer.invalidatePreloads(
        cacheScope: switch (Accounts.video) {
          LoginAccount(:final mid) => 'account_$mid',
          AnonymousAccount() => 'anonymous',
          _ => null,
        },
      );
    },
  );
  static final PreloadQueue preloadQueue = PreloadQueue(
    load: (item, position) => prefetchVideoUrl(
      item.bvid,
      item.cid,
      initialPosition: position,
      resumeLatestPart: !preloadQueue.isReturnCandidate(item),
    ),
    enable: (enabled, candidates, priorityCount) {
      final resolved = {
        for (final item in candidates)
          '${item.bvid}:${preloadQueue.isReturnCandidate(item) ? item.cid : recentVideoPlayback(item.bvid)?.cid ?? item.cid}',
      }.toList();
      return OfficialPlayer.enablePreloads(
        enabled,
        candidates: resolved,
        priorityCount: priorityCount.clamp(0, resolved.length),
      );
    },
  );

  static bool get prefetchEnabled =>
      Platform.isAndroid && Pref.officialAudioBackend && Pref.preInitPlayer;

  static Future<bool> _preloadWiFi() async {
    try {
      return (await Connectivity().checkConnectivity()).contains(
        ConnectivityResult.wifi,
      );
    } catch (_) {
      return false;
    }
  }

  static Future<String> prefetchVideoUrl(
    String bvid,
    int cid, {
    int? initialPosition,
    bool resumeLatestPart = true,
  }) async {
    if (!prefetchEnabled) return 'disabled';
    if (!await _preloadWiFi() || !prefetchEnabled) return 'retry';
    final account = Accounts.video;
    if (resumeLatestPart) {
      if (recentVideoPlayback(bvid) case final played?) {
        cid = played.cid;
        initialPosition = played.position;
      }
    }
    final key = _preloadKey(account, bvid, cid);
    final retained = await _prefetch.retain(
      account,
      key,
      initialPosition: initialPosition,
    );
    if (!identical(account, Accounts.video)) return 'retry';
    if (retained != null) {
      if (const bool.fromEnvironment('PILI_PRELOAD_TRACE')) {
        debugPrint(
          'PiliSnapshot bvid=$bvid cid=$cid token=${retained.officialPreloadToken} retained=true',
        );
      }
      return _preloadMedia(retained, account, '$bvid:$cid');
    }
    await _fetchPlayUrl(account, key);
    if (!identical(account, Accounts.video)) return 'retry';
    final cached = await _prefetch.retain(
      account,
      key,
      initialPosition: initialPosition,
    );
    if (const bool.fromEnvironment('PILI_PRELOAD_TRACE')) {
      debugPrint(
        'PiliSnapshot bvid=$bvid cid=$cid token=${cached?.officialPreloadToken} retained=false',
      );
    }
    return cached == null
        ? 'retry'
        : _preloadMedia(cached, account, '$bvid:$cid');
  }

  // The caller has just checked Wi-Fi and the fresh stationary home viewport.
  static void primeHomeAddresses(Iterable<PreloadCandidate> visible) {
    if (!prefetchEnabled) return;
    final account = Accounts.video;
    for (final item in visible.take(2)) {
      final cid = recentVideoPlayback(item.bvid)?.cid ?? item.cid;
      _fetchPlayUrl(account, _preloadKey(account, item.bvid, cid)).ignore();
    }
  }

  static PlayUrlKey _preloadKey(Account account, String bvid, int cid) => (
    bvid: bvid,
    cid: cid,
    tryLook: !account.isLogin && Pref.p1080,
    voiceBalance:
        Pref.audioNormalization != '0' ||
        const {'normal', 'high_dynamic'}.contains(Pref.officialLoudnessMode),
  );

  static Future<void> _fetchPlayUrl(Account account, PlayUrlKey key) =>
      _prefetch.preload(account, key, () async {
        final cancel = CancelToken();
        try {
          final result =
              await videoUrl(
                bvid: key.bvid,
                cid: key.cid,
                qn: VideoQuality.hdrVivid.code,
                tryLook: key.tryLook,
                voiceBalance: key.voiceBalance,
                videoType: .ugc,
                prefetchAccount: account,
                cancelToken: cancel,
              ).timeout(
                const Duration(seconds: 2),
                onTimeout: () {
                  cancel.cancel('prefetch expired');
                  return const Error('prefetch expired');
                },
              );
          return result;
        } finally {
          cancel.cancel('prefetch finished');
        }
      });

  static Future<String> _preloadMedia(
    PlayUrlModel response,
    Account account,
    String candidate,
  ) async {
    try {
      if (!prefetchEnabled || !identical(account, Accounts.video)) {
        return 'retry';
      }
      if (Pref.officialCodecDefault() &&
          OfficialPlayer.preferredVideoCodecs == null) {
        await OfficialPlayer.warmUpWhenIdle();
      }
      if (!prefetchEnabled || !identical(account, Accounts.video)) {
        return 'retry';
      }
      final selected = DashSelection.select(
        response,
        videoQuality: Pref.defaultVideoQa,
        audioQuality: Pref.defaultAudioQa,
        preferredCodecs: Pref.playbackCodecs(),
      );
      final audio = selected.audio;
      if (audio == null) return 'retry';
      final videoUrl = VideoUtils.getCdnUrl(selected.video.playUrls);
      final audioUrl = VideoUtils.getCdnUrl(audio.playUrls, isAudio: true);
      final token = response.officialPreloadToken;
      if (token == null) return 'retry';
      response.officialPreloadVideos ??= List.unmodifiable(
        response.dash!.video!,
      );
      final videoTrack = DashTrack(
        source: videoUrl,
        id: selected.video.id,
        bandwidth: selected.video.bandWidth,
        codecs: selected.video.codecs,
        urls: selected.video.playUrls,
      );
      final ladder = DashSelection.videoLadder(response, videoTrack);
      final windowMaximum =
          Pref.officialWindowQuality && DashSelection.supportsAutomatic(ladder)
          ? DashSelection.windowMaximum(
              selected.video,
              loggedIn: account.isLogin,
            )
          : 0;
      final source = NetworkSource(
        videoSource: videoUrl,
        audioSource: audioUrl,
        officialPreloadToken: token,
        videoTrack: videoTrack,
        videoTracks: ladder,
        automaticVideo:
            (windowMaximum > 0 || Pref.officialAutoVideo) &&
            DashSelection.supportsAutomatic(ladder),
        windowMaxQuality: windowMaximum,
        audioTrack: DashTrack(
          source: audioUrl,
          id: audio.id,
          bandwidth: audio.bandWidth,
          urls: audio.playUrls,
        ),
      );
      return await preloadPlaybackSource(
        account,
        candidate,
        () => (
          source: source,
          position: Duration(milliseconds: response.lastPlayTime),
        ),
      );
    } catch (error) {
      // A failed optional preload must not delay or discard the playurl response.
      if (kDebugMode) {
        debugPrint('Official media preload skipped: ${error.runtimeType}');
      }
    }
    return 'retry';
  }

  static Future<String> preloadPlaybackSource(
    Account account,
    String candidate,
    ({NetworkSource source, Duration position})? Function() read,
  ) async {
    if (!prefetchEnabled ||
        !await _preloadWiFi() ||
        !prefetchEnabled ||
        !identical(account, Accounts.video)) {
      return 'retry';
    }
    final playback = read();
    if (playback == null) return 'retry';
    return OfficialPlayer.preloadWhenIdle(
      playback.source,
      candidate: candidate,
      position: playback.position,
      userAgent: BrowserUa.pc,
      referer: HttpString.baseUrl,
    );
  }

  static Future<PlayUrlModel?> takePrefetchedVideoUrl(PlayUrlKey key) async {
    if (!prefetchEnabled) return null;
    final account = Accounts.video;
    final response = await _prefetch.take(account, key);
    if (!identical(account, Accounts.video) || !prefetchEnabled) return null;
    if (response != null && kDebugMode) {
      debugPrint('PlayUrlPrefetch: reused response snapshot');
    }
    return response;
  }

  static ({int width, int height})? cachedVideoDimensions(
    String bvid,
    int cid,
  ) => _prefetch.dimensions(Accounts.video, bvid, cid);

  static int? recentPlaybackPosition(String bvid, int cid) =>
      _prefetch.playbackPosition(Accounts.video, bvid, cid);

  static ({int cid, int position})? recentVideoPlayback(String bvid) =>
      prefetchEnabled && Pref.continuePlayingPart
      ? _prefetch.latestPlayback(Accounts.video, bvid)
      : null;

  static void rememberPlaybackResponse(
    Account account,
    PlayUrlKey key,
    PlayUrlModel response,
  ) {
    if (prefetchEnabled && identical(account, Accounts.video)) {
      _prefetch.remember(account, key, response);
    }
  }

  static void rememberPlaybackPosition(
    String? token,
    Duration position, {
    bool completed = false,
  }) {
    if (prefetchEnabled && token != null) {
      _prefetch.recordPosition(
        Accounts.video,
        token,
        position.inMilliseconds,
        completed: completed,
        persist: !Pref.historyPause,
      );
      persistPlayback(force: completed);
    }
  }

  static void persistPlayback({bool force = false}) {
    if (!prefetchEnabled || Pref.historyPause) return;
    final now = DateTime.now();
    if (!force &&
        _lastPlaybackSave != null &&
        now.difference(_lastPlaybackSave!) < const Duration(seconds: 5)) {
      return;
    }
    _lastPlaybackSave = now;
    unawaited(
      _prefetch.flushPlayback(Accounts.video).catchError((Object error) {
        if (kDebugMode) {
          debugPrint('Save playback history: ${error.runtimeType}');
        }
      }),
    );
  }

  static RegExp zoneRegExp = RegExp(Pref.banWordForZone, caseSensitive: false);
  static bool enableFilter = zoneRegExp.pattern.isNotEmpty;

  // 首页推荐视频
  static Future<LoadingState<List<RcmdVideoItemModel>>> rcmdVideoList({
    required int ps,
    required int freshIdx,
  }) async {
    final res = await Request().get(
      Api.recommendListWeb,
      queryParameters: await WbiSign.makSign({
        'version': 1,
        'feed_version': 'V8',
        'homepage_ver': 1,
        'ps': ps,
        'fresh_idx': freshIdx,
        'brush': freshIdx,
        'fresh_type': 4,
      }),
    );
    if (res.data['code'] == 0) {
      List<RcmdVideoItemModel> list = <RcmdVideoItemModel>[];
      for (final i in res.data['data']['item']) {
        //过滤掉live与ad，以及拉黑用户
        if (_filterWebRcmd(i)) continue;
        final videoItem = RcmdVideoItemModel.fromJson(i);
        if (!RecommendFilter.filterWithExempt(videoItem)) {
          list.add(videoItem);
        }
      }
      return Success(list);
    } else {
      return Error(res.data['message']);
    }
  }

  static bool _filterWebRcmd(dynamic i) {
    if (i['goto'] != 'av') return true;
    if (i['owner'] != null &&
        GlobalData().blackMids.contains(i['owner']['mid'])) {
      return true;
    }
    return false;
  }

  static bool _filterAppRcmd(dynamic i) {
    if (i['card_goto'] == 'ad_av' ||
        i['card_goto'] == 'ad_web_s' ||
        i['ad_info'] != null ||
        i['can_play'] != 1) {
      return true;
    }
    if (i['args'] != null &&
        GlobalData().blackMids.contains(i['args']['up_id'])) {
      return true;
    }
    if (enableFilter &&
        i['args']?['tname'] != null &&
        zoneRegExp.hasMatch(i['args']['tname'])) {
      return true;
    }
    return false;
  }

  static Future<LoadingState<AppRecommendationPage>> rcmdVideoListApp({
    required int idx,
    required int flush,
    required int column,
    required int loginEvent,
    required String openEvent,
    required int rawWindowType,
  }) async {
    final client = await RecommendationClient.prepare();
    final res = await Request().get(
      Api.recommendListApp,
      queryParameters: {
        'build': RecommendationClient.build,
        'mobi_app': 'android',
        'platform': 'android',
        'device': 'phone',
        'channel': 'master',
        'c_locale': 'zh_CN',
        's_locale': client.systemLocale,
        'statistics': RecommendationClient.statistics,
        'column': column,
        'login_event': loginEvent,
        'open_event': openEvent,
        'window_size_type': (column - 1).clamp(1, 3),
        'raw_window_size_type': rawWindowType,
        'interest_id': 0,
        'splash_creative_id': 0,
        'device_name': client.model,
        'network': client.network,
        'idx': idx,
        'flush': flush,
        'pull': flush == 8 ? 'false' : 'true',
        'device_type': 0,
        'guidance': 0,
        'disable_rcmd': 0,
        'recsys_mode': 0,
        'autoplay_card': 0,
        'inline_sound': 1,
        'inline_sound_cold_state': 0,
        'auto_refresh_state': 2,
        'video_mode': -1,
        'column_timestamp': 0,
        'autoplay_timestamp': 0,
        'volume_balance': Pref.audioNormalization != '0' ? 1 : 0,
        'inline_danmu': 1,
        'https_url_req': 1,
        'force_host': 2,
        'fnval': 4048,
        'fnver': 0,
        'fourk': 1,
        'qn': client.quality,
      },
      options: client.options,
    );
    if (res.data['code'] == 0) {
      final list = <RcmdVideoItemAppModel>[];
      final raw = (res.data['data']['items'] as List?) ?? [];
      for (final i in raw) {
        // 屏蔽推广和拉黑用户
        if (_filterAppRcmd(i)) continue;
        final videoItem = RcmdVideoItemAppModel.fromJson(i);
        if (!RecommendFilter.filterWithExempt(videoItem)) {
          list.add(videoItem);
        }
      }
      return Success(
        AppRecommendationPage(
          list,
          raw.isEmpty ? null : int.tryParse('${raw.first['idx']}'),
          raw.isEmpty ? null : int.tryParse('${raw.last['idx']}'),
        ),
      );
    } else {
      return Error(res.data['message']);
    }
  }

  static bool _filterHotAndRank(dynamic i) {
    if (GlobalData().blackMids.contains(i['owner']['mid'])) return false;
    if (RecommendFilter.filterTitle(i['title'])) return false;
    if (RecommendFilter.filterLikeRatio(i['stat']['like'], i['stat']['view'])) {
      return false;
    }
    if (enableFilter && i['tname'] != null && zoneRegExp.hasMatch(i['tname'])) {
      return false;
    }
    return true;
  }

  // 最热视频
  static Future<LoadingState<List<HotVideoItemModel>>> hotVideoList({
    required int pn,
    required int ps,
  }) async {
    final res = await Request().get(
      Api.hotList,
      queryParameters: {'pn': pn, 'ps': ps},
    );
    if (res.data['code'] == 0) {
      return Success(
        (res.data['data']['list'] as List)
            .where(_filterHotAndRank)
            .map((e) => HotVideoItemModel.fromJson(e))
            .toList(),
      );
    } else {
      return Error(res.data['message']);
    }
  }

  // 视频流
  @pragma('vm:notify-debugger-on-exception')
  static Future<LoadingState<PlayUrlModel>> videoUrl({
    int? avid,
    String? bvid,
    required int cid,
    required int qn,
    dynamic epid,
    dynamic seasonId,
    required bool tryLook,
    required VideoType videoType,
    String? language,
    bool voiceBalance = false,
    Account? prefetchAccount,
    CancelToken? cancelToken,
    bool fallback = false,
  }) async {
    final dmImgStr = Utils.base64EncodeRandomString(16, 64);
    final dmCoverImgStr = Utils.base64EncodeRandomString(32, 128);
    final params = await WbiSign.makSign({
      'avid': ?avid,
      'bvid': ?bvid,
      'ep_id': ?epid,
      'season_id': ?seasonId,
      'cid': cid,
      'qn': qn,
      // 获取所有格式的视频
      'fnval': 4048,
      'fourk': 1,
      'fnver': 0,
      'voice_balance': voiceBalance ? 1 : 0,
      'gaia_source': 'pre-load',
      'isGaiaAvoided': true,
      'web_location': 1315873,
      if (videoType != .ugc && !fallback) ...{
        'biz_type': ?videoType.bizType,
        'scene': 'normal',
        'from_client': 'BROWSER',
        'drm_tech_type': 0,
        'app_id': 100,
      },
      // 免登录查看1080p
      if (tryLook) 'try_look': 1,
      'dm_img_list': '[]',
      'dm_img_str': dmImgStr,
      'dm_cover_img_str': dmCoverImgStr,
      'dm_img_inter': '{"ds":[],"wh":[0,0,0],"of":[0,0,0]}',
      'cur_language': ?language,
    });

    try {
      final res = await Request().get(
        fallback ? videoType.fallbackApi : videoType.api,
        queryParameters: params,
        cancelToken: cancelToken,
        options: Options(
          extra: prefetchAccount == null
              ? null
              : {
                  'account': prefetchAccount,
                  'playUrlPrefetch': true,
                },
        ),
      );

      if (res.data['code'] == 0) {
        late PlayUrlModel data;
        switch (videoType) {
          case .ugc:
            data = PlayUrlModel.fromJson(
              res.data['data'],
              retainSnapshot: prefetchEnabled && language == null,
            );

          // ogv
          case .pgc || .pugv when !fallback:
            final result = res.data['data'];
            final videoInfo = result['video_info'];
            if (videoInfo != null) {
              data = PlayUrlModel.fromPlayView(result);
            } else if (result['arc']?['is_drm'] == true) {
              return await videoUrl(
                avid: avid,
                bvid: bvid,
                cid: cid,
                qn: qn,
                epid: epid,
                seasonId: seasonId,
                tryLook: tryLook,
                videoType: videoType,
                language: language,
                voiceBalance: voiceBalance,
                fallback: true,
                prefetchAccount: prefetchAccount,
                cancelToken: cancelToken,
              );
            } else {
              final reason = result['not_playable_reason'];
              if (reason != null) {
                return Error(_parseVideoErr(reason['code'], reason['message']));
              } else {
                return Error(result.toString());
              }
            }

          case .pgc:
            final result = res.data['result'];
            data = PlayUrlModel.fromJson(result['video_info'])
              ..lastPlayTime =
                  result['play_view_business_info']?['user_status']?['watch_progress']?['current_watch_progress'];

          case .pugv:
            final result = res.data['data'];
            data = PlayUrlModel.fromJson(result)
              ..lastPlayTime =
                  result['play_view_business_info']?['user_status']?['watch_progress']?['current_watch_progress'];
        }
        return Success(data);
      } else if (epid != null && videoType == .ugc) {
        return await videoUrl(
          avid: avid,
          bvid: bvid,
          cid: cid,
          qn: qn,
          epid: epid,
          seasonId: seasonId,
          tryLook: tryLook,
          videoType: .pgc,
          language: language,
          voiceBalance: voiceBalance,
          prefetchAccount: prefetchAccount,
          cancelToken: cancelToken,
          fallback: fallback,
        );
      }
      return Error(_parseVideoErr(res.data['code'], res.data['message']));
    } catch (e, s) {
      return Error('$e\n\n$s');
    }
  }

  static String _parseVideoErr(int? code, String? msg) {
    return switch (code) {
      -404 => '视频不存在或已被删除',
      87008 => '当前视频可能是专属视频，可能需包月充电观看($msg})',
      _ => '错误($code): $msg',
    };
  }

  // 视频信息 标题、简介
  static Future<LoadingState<VideoDetailData>> videoIntro({
    required String bvid,
  }) async {
    final res = await Request().get(
      Api.videoIntro,
      queryParameters: await WbiSign.makSign({'bvid': bvid}),
    );
    if (res.data['code'] == 0) {
      return Success(VideoDetailData.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<VideoRelation>> videoRelation({
    required String bvid,
  }) async {
    final res = await Request().get(
      Api.videoRelation,
      queryParameters: {'aid': IdUtils.bv2av(bvid), 'bvid': bvid},
    );
    if (res.data['code'] == 0) {
      return Success(VideoRelation.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  // 相关视频
  static Future<LoadingState<List<HotVideoItemModel>?>> relatedVideoList({
    required String bvid,
  }) async {
    final res = await Request().get(
      Api.relatedList,
      queryParameters: {'bvid': bvid},
    );
    if (res.data['code'] == 0) {
      final items = (res.data['data'] as List?)
          ?.whereNotBlocked((e) => e['owner']?['mid'])
          .map((i) => HotVideoItemModel.fromJson(i));
      final list = RecommendFilter.applyFilterToRelatedVideos
          ? items?.where((i) => !RecommendFilter.filterAll(i)).toList()
          : items?.toList();
      return Success(list);
    } else {
      return Error(res.data['message']);
    }
  }

  // 获取点赞/投币/收藏状态 pgc
  static Future<LoadingState<PgcLCF>> pgcLikeCoinFav({
    required Object epId,
  }) async {
    final res = await Request().get(
      Api.pgcLikeCoinFav,
      queryParameters: {'ep_id': epId},
    );
    if (res.data['code'] == 0) {
      return Success(PgcLCF.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  // 投币
  static Future<LoadingState<void>> coinVideo({
    required String bvid,
    required int multiply,
    int selectLike = 0,
  }) async {
    final res = await Request().post(
      Api.coinVideo,
      data: {
        'aid': IdUtils.bv2av(bvid).toString(),
        // 'bvid': bvid,
        'multiply': multiply.toString(),
        'select_like': selectLike.toString(),
        // 'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<TripleResult>> pgcTriple({
    required int epId,
    String? trackId,
  }) => _postTriple(Api.pgcTriple, {
    'ep_id': epId,
    'is_follow': 0,
    'track_id': ?trackId,
  }, TripleResult.fromPgc);

  static Future<LoadingState<TripleResult>> ugcTriple({
    required int aid,
    required Map<String, String> context,
    String? token,
  }) => _postTriple(Api.ugcTriple, {
    'aid': aid,
    'from': context['from'] ?? '',
    'from_spmid': context['from_spmid'] ?? '',
    'spmid': 'main.ugc-video-detail.0.0',
    'track_id': context['trackid'] ?? '',
    'goto': '',
    'source': 'view_vvoucher',
    'token': token ?? '',
    'action_id': '',
  }, TripleResult.fromUgc);

  static Future<LoadingState<TripleResult>> _postTriple(
    String path,
    Map<String, dynamic> form,
    TripleResult Function(Map<String, dynamic>) parse,
  ) async {
    final account = Accounts.main;
    if (account.accessKey.isNullOrEmpty) {
      return const Error('请使用支持手机客户端授权的方式重新登录');
    }
    final res = await Request().request(
      path,
      data: form,
      options: Options(
        method: 'POST',
        contentType: Headers.formUrlEncodedContentType,
        followRedirects: false,
        extra: {'noReplay': true, 'account': account},
      ),
    );
    final body = res.data;
    if (body is Map &&
        body['code'] == 0 &&
        body['data'] is Map<String, dynamic>) {
      return Success(parse(body['data']));
    }
    final code = body is Map ? body['code'] : null;
    final message = body is Map ? body['message'] : null;
    return Error(
      message is String && message.isNotEmpty ? message : '三连结果未确认',
      code: code is int && code != 0 ? code : res.statusCode,
    );
  }

  // （取消）点赞
  static Future<LoadingState<String>> likeVideo({
    required String bvid,
    required bool type,
  }) async {
    final res = await Request().post(
      Api.likeVideo,
      data: {'aid': IdUtils.bv2av(bvid).toString(), 'like': type ? '0' : '1'},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return Success(res.data['data']['toast']);
    } else {
      return Error(res.data['message']);
    }
  }

  // （取消）点踩
  static Future<LoadingState<void>> dislikeVideo({
    required String bvid,
    required bool type,
  }) async {
    if (Accounts.main.accessKey.isNullOrEmpty) {
      return const Error('请退出账号后重新登录');
    }
    final res = await Request().post(
      Api.dislikeVideo,
      data: {
        'aid': IdUtils.bv2av(bvid).toString(),
        'dislike': type ? '0' : '1',
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data is! String && res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data is String ? res.data : res.data['message']);
    }
  }

  // 推送不感兴趣反馈
  static Future<LoadingState<void>> feedDislike({
    required String goto,
    required int id,
    int? reasonId,
    int? feedbackId,
  }) async {
    if (Accounts.get(AccountType.recommend).accessKey.isNullOrEmpty) {
      return const Error('请退出账号后重新登录');
    }
    assert((reasonId != null) ^ (feedbackId != null));
    final res = await Request().get(
      Api.feedDislike,
      queryParameters: {
        'goto': goto,
        'id': id,
        'reason_id': ?reasonId,
        'feedback_id': ?feedbackId,
        'build': 1,
        'mobi_app': 'android',
      },
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  // 推送不感兴趣取消
  static Future<LoadingState<void>> feedDislikeCancel({
    required String goto,
    required int id,
    int? reasonId,
    int? feedbackId,
  }) async {
    if (Accounts.get(AccountType.recommend).accessKey.isNullOrEmpty) {
      return const Error('请退出账号后重新登录');
    }
    final res = await Request().get(
      Api.feedDislikeCancel,
      queryParameters: {
        'goto': goto,
        'id': id,
        'reason_id': ?reasonId,
        'feedback_id': ?feedbackId,
        'build': 1,
        'mobi_app': 'android',
      },
    );
    if (res.data['code'] == 0) {
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  // 发表评论 replyAdd

  // type	num	评论区类型代码	必要	类型代码见表
  // oid	num	目标评论区id	必要
  // root	num	根评论rpid	非必要	二级评论以上使用
  // parent	num	父评论rpid	非必要	二级评论同根评论id 大于二级评论为要回复的评论id
  // message	str	发送评论内容	必要	最大1000字符
  // plat	num	发送平台标识	非必要	1：web端 2：安卓客户端  3：ios客户端  4：wp客户端
  static Future<LoadingState<ReplyInfo?>> replyAdd({
    required int type,
    required int oid,
    required String message,
    int? root,
    int? parent,
    List? pictures,
    bool syncToDynamic = false,
    Map<String, int>? atNameToMid,
  }) async {
    final data = {
      'type': type,
      'oid': oid,
      if (root != null && root != 0) 'root': root,
      if (parent != null && parent != 0) 'parent': parent,
      'message': message,
      if (atNameToMid?.isNotEmpty == true)
        'at_name_to_mid': jsonEncode(atNameToMid), // {"name":uid}
      if (pictures != null) 'pictures': jsonEncode(pictures),
      if (syncToDynamic) 'sync_to_dynamic': 1,
      'csrf': Accounts.main.csrf,
    };
    final res = await Request().post(
      Api.replyAdd,
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      try {
        final replyInfo = RequestUtils.replyCast(res.data['data']['reply']);
        GStorage.reply?.put(
          replyInfo.id.toString(),
          (replyInfo.deepCopy()
                ..unknownFields.clear()
                ..clearTrackInfo())
              .writeToBuffer(),
        );
        return Success(replyInfo);
      } catch (e, s) {
        Utils.reportError(e, s);
        return const Success(null);
      }
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<void>> replyDel({
    required int type, //replyType
    required int oid,
    required int rpid,
  }) async {
    final res = await Request().post(
      Api.replyDel,
      data: {
        'type': type, //type.index
        'oid': oid,
        'rpid': rpid,
        'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      GStorage.reply?.delete(rpid.toString());
      return const Success(null);
    } else {
      return const Error('请退出账号后重新登录');
    }
  }

  // 操作用户关系
  static Future<LoadingState<void>> relationMod({
    required int mid,
    required int act,
    required int reSrc,
  }) async {
    final isBlock = act == 5;
    if (isBlock && !Accounts.main.isLogin) {
      Pref.setBlackMid(mid);
      return const Success(null);
    }
    final res = await Request().post(
      Api.relationMod,
      queryParameters: {
        'statistics': '{"appId":100,"platform":5}',
        'x-bili-device-req-json':
            '{"platform":"web","device":"pc","spmid":"333.1387"}',
      },
      data: {
        'fid': mid,
        'act': act,
        're_src': reSrc,
        'gaia_source': 'web_main',
        'spmid': '333.1387',
        'extend_content': jsonEncode({
          "entity": "user",
          "entity_id": mid,
          'fp': BrowserUa.pc,
        }),
        'csrf': Accounts.main.csrf,
      },
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: {
          'origin': 'https://space.bilibili.com',
          'referer': 'https://space.bilibili.com/$mid/dynamic',
          'user-agent': BrowserUa.pc,
        },
      ),
    );
    if (res.data['code'] == 0) {
      if (isBlock) {
        // block
        Pref.setBlackMid(mid);
      } else if (act == 6) {
        // unblock
        Pref.removeBlackMid(mid);
      }
      return const Success(null);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<void> roomEntryAction({required Object roomId}) {
    return Request().post(
      Api.roomEntryAction,
      queryParameters: {'csrf': Accounts.heartbeat.csrf},
      data: {'room_id': roomId, 'platform': 'pc'},
    );
  }

  static Future<void> historyReport({
    required Object aid,
    required Object type,
  }) {
    return Request().post(
      Api.historyReport,
      data: {'aid': aid, 'type': type, 'csrf': Accounts.heartbeat.csrf},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  // 视频播放进度
  static Future<void> heartBeat({
    Object? aid,
    Object? bvid,
    required Object cid,
    required Object progress,
    Object? epid,
    Object? seasonId,
    Object? subType,
    required VideoType videoType,
  }) {
    final isPugv = videoType == VideoType.pugv;
    return Request().post(
      Api.heartBeat,
      data: {
        if (isPugv) 'aid': ?aid else 'bvid': ?bvid,
        'cid': cid,
        'epid': ?epid,
        'sid': ?seasonId,
        'type': videoType.type,
        'sub_type': ?subType,
        'played_time': progress,
        'csrf': Accounts.heartbeat.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  static Future<void> medialistHistory({
    required int desc,
    required Object oid,
    required Object upperMid,
  }) {
    return Request().post(
      Api.mediaListHistory,
      data: {
        'desc': desc,
        'oid': oid,
        'upper_mid': upperMid,
        'csrf': Accounts.heartbeat.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  // 添加追番
  static Future<LoadingState<String>> pgcAdd({int? seasonId}) async {
    final res = await Request().post(
      Api.pgcAdd,
      data: {'season_id': seasonId, 'csrf': Accounts.main.csrf},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return Success(res.data['result']['toast']);
    } else {
      return Error(res.data['message']);
    }
  }

  // 取消追番
  static Future<LoadingState<String>> pgcDel({int? seasonId}) async {
    final res = await Request().post(
      Api.pgcDel,
      data: {'season_id': seasonId, 'csrf': Accounts.main.csrf},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return Success(res.data['result']['toast']);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<String>> pgcUpdate({
    required String seasonId,
    required int status,
  }) async {
    final res = await Request().post(
      Api.pgcUpdate,
      data: {
        'season_id': seasonId,
        'status': status,
        'csrf': Accounts.main.csrf,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    if (res.data['code'] == 0) {
      return Success(res.data['result']['toast']);
    } else {
      return Error(res.data['message']);
    }
  }

  // 查看视频同时在看人数
  static Future<LoadingState<String>> onlineTotal({
    int? aid,
    String? bvid,
    required int cid,
  }) async {
    assert(aid != null || bvid != null);
    final res = await Request().get(
      Api.onlineTotal,
      queryParameters: {'aid': aid, 'bvid': bvid, 'cid': cid},
    );
    if (res.data['code'] == 0) {
      return Success(res.data['data']['total']);
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<AiConclusionData>> aiConclusion({
    required String bvid,
    required int cid,
    int? upMid,
  }) async {
    final params = await WbiSign.makSign({
      'bvid': bvid,
      'cid': cid,
      'up_mid': ?upMid,
    });
    final res = await Request().get(Api.aiConclusion, queryParameters: params);
    final int? code = res.data['code'];
    if (code == 0) {
      final int? dataCode = res.data['data']?['code'];
      if (dataCode == 0) {
        return Success(AiConclusionData.fromJson(res.data['data']));
      } else {
        return Error(null, code: dataCode);
      }
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<PlayInfoData>> playInfo({
    String? aid,
    String? bvid,
    required int cid,
    dynamic seasonId,
    dynamic epId,
  }) async {
    assert(aid != null || bvid != null);
    final res = await Request().get(
      Api.playInfo,
      queryParameters: await WbiSign.makSign({
        'aid': ?aid,
        'bvid': ?bvid,
        'cid': cid,
        'season_id': ?seasonId,
        'ep_id': ?epId,
      }),
    );
    if (res.data['code'] == 0) {
      return Success(PlayInfoData.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<String?> getSubtitles(
    String subtitleUrl, {
    SubtitleFormat format = .vtt,
  }) async {
    final res = await Request().get("https:$subtitleUrl");
    if (res.data?['body'] case List list) {
      switch (format) {
        case .json:
          throw UnimplementedError();
        case .vtt:
          return compute<List, String>(SubtitleUtils.json2Vtt, list);
        case .srt:
          return compute<List, String>(SubtitleUtils.json2Srt, list);
      }
    }
    return null;
  }

  // 视频排行
  static Future<LoadingState<List<HotVideoItemModel>>> getRankVideoList(
    int rid,
  ) async {
    final res = await Request().get(
      Api.getRankApi,
      queryParameters: await WbiSign.makSign({'rid': rid, 'type': 'all'}),
    );
    if (res.data['code'] == 0) {
      return Success(
        (res.data['data']['list'] as List)
            .where(_filterHotAndRank)
            .map((e) => HotVideoItemModel.fromJson(e))
            .toList(),
      );
    } else {
      return Error(res.data['message']);
    }
  }

  // pgc 排行
  static Future<LoadingState<List<PgcRankItemModel>?>> pgcRankList({
    int day = 3,
    required int seasonType,
  }) async {
    final res = await Request().get(
      Api.pgcRank,
      queryParameters: await WbiSign.makSign({
        'day': day,
        'season_type': seasonType,
      }),
    );
    if (res.data['code'] == 0) {
      return Success(
        (res.data['result']?['list'] as List?)
            ?.map((e) => PgcRankItemModel.fromJson(e))
            .toList(),
      );
    } else {
      return Error(res.data['message']);
    }
  }

  // pgc season 排行
  static Future<LoadingState<List<PgcRankItemModel>?>> pgcSeasonRankList({
    int day = 3,
    required int seasonType,
  }) async {
    final res = await Request().get(
      Api.pgcSeasonRank,
      queryParameters: await WbiSign.makSign({
        'day': day,
        'season_type': seasonType,
      }),
    );
    if (res.data['code'] == 0) {
      return Success(
        (res.data['data']?['list'] as List?)
            ?.map((e) => PgcRankItemModel.fromJson(e))
            .toList(),
      );
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<VideoNoteData>> getVideoNoteList({
    dynamic oid,
    dynamic uperMid,
    required int page,
  }) async {
    final res = await Request().get(
      Api.archiveNoteList,
      queryParameters: {
        'csrf': Accounts.main.csrf,
        'oid': oid,
        'oid_type': 0,
        'pn': page,
        'ps': 10,
        'uper_mid': ?uperMid,
      },
    );
    if (res.data['code'] == 0) {
      return Success(VideoNoteData.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<List<PopularSeriesListItem>?>>
  popularSeriesList() async {
    final res = await Request().get(
      Api.popularSeriesList,
      queryParameters: await WbiSign.makSign({'web_location': 333.934}),
      options: Options(
        headers: const {
          'user-agent': BrowserUa.pc,
          'origin': HttpString.baseUrl,
          'referer': 'https://www.bilibili.com/v/popular/weekly',
        },
      ),
    );
    if (res.data['code'] == 0) {
      return Success(
        (res.data['data']?['list'] as List<dynamic>?)
            ?.map(
              (e) => PopularSeriesListItem.fromJson(e as Map<String, dynamic>),
            )
            .toList(),
      );
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<PopularSeriesOneData>> popularSeriesOne({
    required int number,
  }) async {
    final res = await Request().get(
      Api.popularSeriesOne,
      queryParameters: await WbiSign.makSign({
        'number': number,
        'web_location': 333.934,
      }),
      options: Options(
        headers: {
          'user-agent': BrowserUa.pc,
          'origin': HttpString.baseUrl,
          'referer': 'https://www.bilibili.com/v/popular/weekly?num=$number',
        },
      ),
    );
    if (res.data['code'] == 0) {
      return Success(PopularSeriesOneData.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<PopularPreciousData>> popularPrecious({
    required int page,
  }) async {
    final res = await Request().get(
      Api.popularPrecious,
      queryParameters: await WbiSign.makSign({
        'page_size': 100,
        'page': page,
        'web_location': 333.934,
      }),
      options: Options(
        headers: const {
          'user-agent': BrowserUa.pc,
          'origin': HttpString.baseUrl,
          'referer': 'https://www.bilibili.com/v/popular/history',
        },
      ),
    );
    if (res.data['code'] == 0) {
      return Success(PopularPreciousData.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<PlayUrlModel>> tvPlayUrl({
    required int cid,
    required int objectId, // aid, epid
    required int playurlType, // ugc 1, pgc 2
    int? qn,
  }) async {
    final accessKey = Accounts.get(AccountType.video).accessKey;
    final params = {
      'access_key': ?accessKey,
      'actionKey': 'appkey',
      'cid': cid,
      'fourk': 1,
      'is_proj': 1,
      'mobile_access_key': ?accessKey,
      'object_id': objectId,
      'mobi_app': 'android',
      'platform': 'android',
      'playurl_type': playurlType,
      'protocol': 0,
      'qn': qn ?? 80,
    };
    AppSign.appSign(params);
    final res = await Request().get(Api.tvPlayUrl, queryParameters: params);
    if (res.data['code'] == 0) {
      return Success(PlayUrlModel.fromJson(res.data['data']));
    } else {
      return Error(res.data['message']);
    }
  }

  static Future<LoadingState<VideoShotData>> videoshot({
    required String bvid,
    required int cid,
  }) async {
    final res = await Request().get(
      Api.videoshot,
      queryParameters: {
        // 'aid': IdUtils.bv2av(_bvid),
        'bvid': bvid,
        'cid': cid,
        'index': 1,
      },
      options: Options(
        headers: {
          'user-agent': BrowserUa.pc,
          'referer': 'https://www.bilibili.com/video/$bvid',
        },
      ),
    );
    if (res.data['code'] == 0) {
      final data = VideoShotData.fromJson(res.data['data']);
      if (data.index.isNotEmpty) {
        return Success(data);
      } else {
        return const Error(null);
      }
    }
    return Error(res.data['message']);
  }
}
