import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' show min;
import 'dart:ui';

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/common/widgets/progress_bar/segment_progress_bar.dart';
import 'package:PiliPlus/common/widgets/scaffold/mini_scaffold.dart';
import 'package:PiliPlus/grpc/bilibili/app/listener/v1.pbenum.dart'
    show PlaylistSource;
import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/fav.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/play_url_prefetch.dart' show PlayUrlKey;
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/post_segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/source_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/video/play/selection.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/media_list/media_list.dart';
import 'package:PiliPlus/models_new/pgc/pgc_info_model/result.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart' as ugc;
import 'package:PiliPlus/models_new/video/video_pbp/data.dart';
import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/models_new/video/video_stein_edgeinfo/data.dart';
import 'package:PiliPlus/pages/audio/view.dart';
import 'package:PiliPlus/pages/common/publish/publish_route.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/pages/video/download_panel/view.dart';
import 'package:PiliPlus/pages/video/introduction/pgc/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/pages/video/medialist/view.dart';
import 'package:PiliPlus/pages/video/note/view.dart';
import 'package:PiliPlus/pages/video/post_panel/view.dart';
import 'package:PiliPlus/pages/video/send_danmaku/view.dart';
import 'package:PiliPlus/pages/video/widgets/header_control.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/connectivity_utils.dart';
import 'package:PiliPlus/utils/extension/context_ext.dart';
import 'package:PiliPlus/utils/extension/nested_scroll_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/extension/size_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/reply_scheme_helper.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:collection/collection.dart';
import 'package:dio/dio.dart' show Options;
import 'package:extended_nested_scroll_view/extended_nested_scroll_view.dart'
    show ExtendedNestedScrollViewState;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' hide Subtitle;

class VideoDetailController extends GetxController
    with GetTickerProviderStateMixin, BlockMixin {
  /// 路由传参
  late final Map args;
  late String bvid;
  late int aid;
  late final RxInt cid;
  int? epId;
  int? seasonId;
  int? pgcType;
  late final String heroTag;
  late final RxString cover;

  // 视频类型 默认投稿视频
  late final VideoType videoType;
  @override
  late final isUgc = videoType == VideoType.ugc;
  VideoType? _actualVideoType;
  late final ugcIntroCtr = Get.find<UgcIntroController>(tag: heroTag);
  late final pgcIntroCtr = Get.find<PgcIntroController>(tag: heroTag);

  // 页面来源 稍后再看 收藏夹
  late bool isPlayAll;
  late SourceType sourceType;
  late BiliDownloadEntryInfo entry;
  @override
  late bool isFileSource;
  late bool _mediaDesc = false;
  late final RxList<MediaListItemModel> mediaList = <MediaListItemModel>[].obs;
  late String watchLaterTitle;

  /// tabs相关配置
  late TabController tabCtr;

  // 请求返回的视频信息
  late PlayUrlModel data;
  final RxBool videoState = false.obs;
  String get frameKey => '$heroTag/$bvid/${cid.value}';

  /// 播放器配置 画质 音质 解码格式
  final Rxn<VideoQuality> currentVideoQa = Rxn<VideoQuality>();
  final automaticVideo = false.obs;
  final actualVideoQa = Rxn<VideoQuality>();
  final qualityChanging = false.obs;
  Future<void> _qualitySelectionTail = Future<void>.value();

  bool get isAutomaticVideo =>
      automaticVideo.value &&
      plPlayerController.videoPlayerController is OfficialPlayer;

  String videoQualityLabel({bool short = false}) {
    final automatic = isAutomaticVideo;
    final qa = automatic ? actualVideoQa.value : currentVideoQa.value;
    if (qa == null) return automatic ? '自动' : '';
    return '${automatic ? '自动 · ' : ''}${short ? qa.shortDesc : qa.desc}';
  }

  bool get canSelectAutomaticVideo {
    // Register backend changes for the reactive player menu.
    plPlayerController.backendRevision.value;
    final source = plPlayerController.dataSource;
    return plPlayerController.videoPlayerController is OfficialPlayer &&
        !isFileSource &&
        !plPlayerController.onlyPlayAudio.value &&
        source is NetworkSource &&
        DashSelection.supportsAutomatic(source.videoTracks);
  }

  void _acceptVideoQuality(NetworkSource source, int? quality, bool automatic) {
    if (isClosed || !identical(plPlayerController.dataSource, source)) return;
    final qa = quality != null && quality > 0
        ? VideoQuality.fromFormat(quality, data.supportFormats)
        : null;
    actualVideoQa.value = qa;
    if (qa != null) currentVideoQa.value = qa;
    automaticVideo.value = automatic;
  }

  Future<void> selectVideoQuality(int? quality) {
    final request = _videoUrlRequest;
    final account = Accounts.video;
    final result = _qualitySelectionTail.then(
      (_) => identical(account, Accounts.video)
          ? _selectVideoQuality(quality, request)
          : Future<void>.value(),
    );
    _qualitySelectionTail = result.catchError((Object _) {});
    return result;
  }

  Future<void> _selectVideoQuality(int? quality, int request) async {
    if (!_isCurrentVideoUrl(request)) return;
    final account = Accounts.video;
    bool current() =>
        _isCurrentVideoUrl(request) && identical(account, Accounts.video);
    qualityChanging.value = true;
    try {
      final isWiFi = await ConnectivityUtils.isWiFi;
      if (!current()) return;
      final player = plPlayerController.videoPlayerController;
      final source = plPlayerController.dataSource;
      if (quality == null && !canSelectAutomaticVideo) {
        throw StateError('Automatic quality unavailable');
      }
      if (isFileSource) {
        throw StateError('Requested quality unavailable');
      }
      if (quality != null &&
          data.dash?.video?.any((track) => track.id == quality) != true) {
        final previous = data;
        final result = await _getVideoUrl(quality);
        if (!current() ||
            !identical(previous, data) ||
            !identical(source, plPlayerController.dataSource) ||
            !identical(player, plPlayerController.videoPlayerController)) {
          return;
        }
        final response = result.dataOrNull;
        if (response == null) {
          SmartDialog.showToast('重新获取画质失败，当前播放保持不变');
          return;
        }
        if (response.dash?.video?.any((track) => track.id == quality) != true) {
          SmartDialog.showToast('服务器未提供该画质，请检查视频取流账号或稍后重试');
          return;
        }
        response.lastPlayTime = plPlayerController.positionInMilliseconds;
        if (_cacheablePlayUrl) {
          VideoHttp.rememberPlaybackResponse(account, _playUrlKey, response);
        }
        data = response;
        volume = response.volume;
      }
      var reopen = true;
      if (player is OfficialPlayer &&
          !player.state.completed &&
          source is NetworkSource &&
          (quality == null ||
              source.videoTracks.any((track) => track.id == quality))) {
        try {
          await player.setVideoQuality(quality);
          reopen = false;
        } catch (_) {
          if (!current() ||
              !identical(player, plPlayerController.videoPlayerController) ||
              !identical(source, plPlayerController.dataSource) ||
              !player.state.completed) {
            rethrow;
          }
        }
      }
      if (reopen) {
        await updatePlayer(
          videoQuality: quality,
          automatic: quality == null,
          source:
              player is OfficialPlayer &&
                  player.state.completed &&
                  source is NetworkSource &&
                  (quality == null ||
                      source.videoTracks.any((track) => track.id == quality))
              ? source.withVideoSelection(quality)
              : null,
        );
        if (plPlayerController.dataStatus.value != .loaded ||
            plPlayerController.dataSource is! NetworkSource ||
            (quality != null &&
                (plPlayerController.dataSource as NetworkSource)
                        .videoTrack
                        ?.id !=
                    quality)) {
          throw StateError('Quality reopen failed');
        }
      }
      if (!current()) return;
      final applied = plPlayerController.dataSource;
      if (applied is! NetworkSource ||
          applied.automaticVideo != (quality == null) ||
          (quality != null && applied.videoTrack?.id != quality)) {
        throw StateError('Quality source changed');
      }
      plPlayerController.cacheAutomaticVideo = quality == null;
      automaticVideo.value = quality == null;
      if (quality != null) {
        plPlayerController.cacheVideoQa = quality;
        currentVideoQa.value = VideoQuality.fromFormat(
          quality,
          data.supportFormats,
        );
        firstVideo = findVideoByQa(quality, setCodecs: true);
      }
      if (!plPlayerController.tempPlayerConf) {
        try {
          await setting.putAll({
            (isWiFi
                    ? SettingBoxKey.officialAutoVideo
                    : SettingBoxKey.officialAutoVideoCellular):
                quality == null,
            (isWiFi
                    ? SettingBoxKey.defaultVideoQa
                    : SettingBoxKey.defaultVideoQaCellular):
                ?quality,
          });
        } catch (_) {
          if (current()) {
            SmartDialog.showToast('画质已切换，但设置未能保存');
          }
          return;
        }
      }
      if (current()) {
        SmartDialog.showToast(
          quality == null
              ? '已开启自动画质'
              : '画质已变为：${VideoQuality.fromCode(quality).desc}',
        );
      }
    } catch (error) {
      if (current()) {
        SmartDialog.showToast('画质切换失败：${OfficialPlayer.failureCode(error)}');
      }
    } finally {
      if (!isClosed) qualityChanging.value = false;
    }
  }

  AudioQuality? currentAudioQa;
  late VideoDecodeFormatType currentDecodeFormats;

  // 是否开始自动播放 存在多p的情况下，第二p需要为true
  final RxBool _autoPlay = Pref.autoPlayEnable.obs;

  final videoPlayerKey = GlobalKey();
  final childKey = GlobalKey<MiniScaffoldState>();

  final plPlayerController = PlPlayerController.getInstance()
    ..brightness.value = -1;
  bool get setSystemBrightness => plPlayerController.setSystemBrightness;
  bool get removeSafeArea => plPlayerController.removeSafeArea;
  double get uiScale => plPlayerController.uiScale;

  late VideoItem firstVideo;
  String? videoUrl;
  String? audioUrl;
  DashTrack? _videoTrack;
  DashTrack? _audioTrack;
  NetworkSource? _acceptedSource;
  int _windowMaxQuality = 0;
  Duration? defaultST;
  Duration? playedTime;
  String playedTimePos(bool hasParams) {
    final pos = playedTime?.inMilliseconds;
    if (pos != null && pos > 0) {
      return '${hasParams ? '&' : '?'}t=${pos / 1000}';
    }
    return '';
  }

  // 亮度
  double? brightness;

  int? _rotate = PlatformUtils.isDesktop ? 0 : null;
  int calcRotate(int value) => (_rotate! + value) % 360;
  set rotate(int value) {
    if (_rotate == value) return;
    final player = plPlayerController.videoPlayerController;
    if (player is! NativePlayer) return;
    _rotate = value;
    player.setProperty('video-rotate', _rotate.toString());
  }

  late final headerCtrKey = GlobalKey<TimeBatteryMixin>();

  Box setting = GStorage.setting;

  // 预设的解码格式
  late List<VideoDecodeFormatType> preferCodecs = Pref.preferCodecs;
  bool _codecCellular = false;

  bool get showReply => isFileSource
      ? false
      : isUgc
      ? plPlayerController.showVideoReply
      : plPlayerController.showBangumiReply;

  bool get showRelatedVideo =>
      isFileSource ? false : plPlayerController.showRelatedVideo;

  ScrollController? introScrollCtr;
  ScrollController get effectiveIntroScrollCtr =>
      introScrollCtr ??= ScrollController();

  PlayerStatus? playerStatus;

  late final scrollKey = GlobalKey<ExtendedNestedScrollViewState>();
  late final RxBool isVertical;
  late final RxDouble scrollRatio = 0.0.obs;

  ScrollController? _scrollCtr;
  ScrollController get scrollCtr => _scrollCtr ??= ScrollController();

  late bool isExpanding = false;
  late bool isCollapsing = false;

  late double minVideoHeight;
  late double maxVideoHeight;
  late double videoHeight;
  late double animHeight;

  AnimationController? animController;
  AnimationController get animationController =>
      animController ??= (AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 200),
      )..addListener(_animListener));

  void refreshPage() {
    scrollKey.currentState?.refresh();
  }

  void ensurePlayingVideoVisible() {
    if (_scrollCtr?.hasClients != true) return;
    // Resuming an already visible portrait player must preserve the list offset.
    if (!isExpanding &&
        (videoHeight - scrollCtr.offset).toPrecision(2) <
            minVideoHeight.toPrecision(2) &&
        !animationController.isAnimating) {
      isExpanding = true;
      animationController.forward(from: 1 - scrollCtr.offset / videoHeight);
    } else {
      refreshPage();
    }
  }

  void _animListener() {
    if (animationController.isForwardOrCompleted) {
      _calcAnimHeight();
      refreshPage();
    }
  }

  void _calcAnimHeight() {
    if (isExpanding) {
      animHeight = clampDouble(
        videoHeight * animationController.value,
        kToolbarHeight,
        videoHeight,
      );
    } else if (isCollapsing) {
      animHeight = clampDouble(
        maxVideoHeight -
            (maxVideoHeight - minVideoHeight) * animationController.value,
        minVideoHeight,
        maxVideoHeight,
      );
    }
  }

  void animToTop() {
    scrollKey.currentState?.animToTop();
  }

  bool _needAnimOnDimensionChanged(bool isVertical) {
    if (isFullScreen) {
      if (PlatformUtils.isMobile) {
        plPlayerController.changeOrientation(isVertical: isVertical);
      }
      return false;
    }
    return true;
  }

  @pragma('vm:notify-debugger-on-exception')
  void _setVideoHeight() {
    try {
      var width = firstVideo.width;
      var height = firstVideo.height;
      if (width == null || height == null) {
        if (isUgc && !isFileSource) {
          final cid = this.cid.value;
          final part = ugcIntroCtr.videoDetail.value.pages?.firstWhereOrNull(
            (e) => e.cid == cid,
          );
          if (part != null) {
            final dimension = part.dimension!;
            width = dimension.width!;
            height = dimension.height!;
          } else {
            return;
          }
        } else {
          return;
        }
      }
      final isVertical = height > width;
      if (_scrollCtr?.hasClients != true) {
        videoHeight = isVertical ? maxVideoHeight : minVideoHeight;
        if (this.isVertical.value != isVertical) {
          this.isVertical.value = isVertical;
          _needAnimOnDimensionChanged(isVertical);
        }
        return;
      }
      if (this.isVertical.value != isVertical) {
        this.isVertical.value = isVertical;
        double videoHeight = isVertical ? maxVideoHeight : minVideoHeight;
        if (this.videoHeight != videoHeight) {
          final expanding = videoHeight > this.videoHeight;
          // forward(from:) notifies height listeners synchronously.
          this.videoHeight = videoHeight;
          if (expanding) {
            // current minVideoHeight
            if (_needAnimOnDimensionChanged(isVertical)) {
              isExpanding = true;
              animationController.forward(
                from: (minVideoHeight - scrollCtr.offset) / maxVideoHeight,
              );
            }
          } else {
            // current maxVideoHeight
            final currentHeight = (maxVideoHeight - scrollCtr.offset)
                .toPrecision(2);
            double minVideoHeightPrecise = minVideoHeight.toPrecision(2);
            if (currentHeight == minVideoHeightPrecise) {
              if (_needAnimOnDimensionChanged(isVertical)) {
                isExpanding = true;
                animationController.forward(from: 1);
              }
            } else if (currentHeight < minVideoHeightPrecise) {
              // expand
              if (_needAnimOnDimensionChanged(isVertical)) {
                isExpanding = true;
                animationController.forward(
                  from: currentHeight / minVideoHeight,
                );
              }
            } else {
              // collapse
              if (_needAnimOnDimensionChanged(isVertical)) {
                isCollapsing = true;
                animationController.forward(
                  from: scrollCtr.offset / (maxVideoHeight - minVideoHeight),
                );
              }
            }
          }
        }
      } else {
        if (scrollCtr.offset != 0) {
          isExpanding = true;
          animationController.forward(from: 1 - scrollCtr.offset / videoHeight);
        }
      }
    } catch (_) {}
  }

  final isLoginVideo = Accounts.get(AccountType.video).isLogin;

  late final watchProgress = GStorage.watchProgress;
  void cacheLocalProgress() {
    if (plPlayerController.playerStatus.isCompleted) {
      watchProgress.put(cid.value.toString(), entry.totalTimeMilli);
    } else if (playedTime case final playedTime?) {
      watchProgress.put(cid.value.toString(), playedTime.inMilliseconds);
    }
  }

  void _initLocalSkipIfNeeded() {
    if (plPlayerController.enableBlock) {
      resetBlock();
      if (entry.segments case final list? when list.isNotEmpty) {
        handleSBData(list);
      }
    }
  }

  void initFileSource(BiliDownloadEntryInfo entry) {
    this.entry = entry;
    _initLocalSkipIfNeeded();
    firstVideo = VideoItem(
      id: entry.preferedVideoQuality,
      quality: VideoQuality.fromCode(entry.preferedVideoQuality),
      width: entry.ep?.width ?? entry.pageData?.width ?? 1,
      height: entry.ep?.height ?? entry.pageData?.height ?? 1,
    );
    if (watchProgress.get(cid.value.toString()) case final int progress?) {
      if (progress >= entry.totalTimeMilli - 400) {
        defaultST = Duration.zero;
      } else {
        defaultST = Duration(milliseconds: progress);
      }
    } else {
      defaultST = Duration.zero;
    }
    data = PlayUrlModel(timeLength: entry.totalTimeMilli);
    _setVideoHeight();
  }

  @override
  void onInit() {
    super.onInit();
    args = Get.arguments;
    videoType = args['videoType'];
    if (videoType == VideoType.pgc) {
      if (!isLoginVideo) {
        _actualVideoType = VideoType.ugc;
      }
    }

    bvid = args['bvid'];
    aid = args['aid'];
    cid = RxInt(args['cid']);
    epId = args['epId'];
    seasonId = args['seasonId'];
    pgcType = args['pgcType'];
    heroTag = args['heroTag'];
    cover = RxString(args['cover'] ?? '');
    isVertical = RxBool(args['isVertical'] ?? false);

    sourceType = args['sourceType'] ?? SourceType.normal;
    isFileSource = sourceType == SourceType.file;
    isPlayAll = sourceType != SourceType.normal && !isFileSource;
    if (isFileSource) {
      initFileSource(args['entry']);
    } else if (isPlayAll) {
      watchLaterTitle = args['favTitle'];
      _mediaDesc = args['desc'];
      getMediaList();
    }

    tabCtr = TabController(
      length: 2,
      vsync: this,
      initialIndex: Pref.defaultShowComment || args.containsKey(rootRpIdKey)
          ? 1
          : 0,
    );
  }

  Future<void> getMediaList({
    bool isReverse = false,
    bool isLoadPrevious = false,
  }) async {
    final count = args['count'];
    if (!isReverse && count != null && mediaList.length >= count) {
      return;
    }
    final res = await UserHttp.getMediaList(
      type: args['mediaType'] ?? sourceType.mediaType,
      bizId: args['mediaId'] ?? -1,
      ps: 20,
      direction: isLoadPrevious ? true : false,
      oid: isReverse
          ? null
          : mediaList.isEmpty
          ? args['isContinuePlaying'] == true
                ? args['oid']
                : null
          : isLoadPrevious
          ? mediaList.first.aid
          : mediaList.last.aid,
      otype: isReverse
          ? null
          : mediaList.isEmpty
          ? null
          : isLoadPrevious
          ? mediaList.first.type
          : mediaList.last.type,
      desc: _mediaDesc,
      sortField: args['sortField'] ?? 1,
      withCurrent: mediaList.isEmpty && args['isContinuePlaying'] == true
          ? true
          : false,
    );
    if (res case Success(:final response)) {
      if (response.mediaList.isNotEmpty) {
        if (isReverse) {
          mediaList.value = response.mediaList;
          for (final item in mediaList) {
            if (item.cid != null) {
              try {
                ugcIntroCtr.onChangeEpisode(item);
              } catch (_) {}
              break;
            }
          }
        } else if (isLoadPrevious) {
          mediaList.insertAll(0, response.mediaList);
        } else {
          mediaList.addAll(response.mediaList);
        }
      }
    } else {
      res.toast();
    }
  }

  void showMediaListPanel(BuildContext context) {
    if (mediaList.isNotEmpty) {
      Widget panel() => MediaListPanel(
        mediaList: mediaList,
        onChangeEpisode: (episode) {
          try {
            ugcIntroCtr.onChangeEpisode(episode);
          } catch (_) {}
        },
        panelTitle: watchLaterTitle,
        bvid: bvid,
        count: args['count'],
        loadMoreMedia: getMediaList,
        desc: _mediaDesc,
        onReverse: () {
          _mediaDesc = !_mediaDesc;
          getMediaList(isReverse: true);
        },
        loadPrevious: args['isContinuePlaying'] == true
            ? () => getMediaList(isLoadPrevious: true)
            : null,
        onDelete:
            sourceType == SourceType.watchLater ||
                (sourceType == SourceType.fav && args['isOwner'] == true)
            ? (item, index) async {
                if (sourceType == SourceType.watchLater) {
                  final res = await UserHttp.toViewDel(aids: item.aid!);
                  if (res.isSuccess) {
                    mediaList.removeAt(index);
                  }
                } else {
                  final res = await FavHttp.favVideo(
                    resources: '${item.aid}:${item.type}',
                    delIds: '${args['mediaId']}',
                  );
                  if (res.isSuccess) {
                    mediaList.removeAt(index);
                    SmartDialog.showToast('取消收藏');
                  } else {
                    res.toast();
                  }
                }
              }
            : null,
      );
      if (plPlayerController.isFullScreen.value || showVideoSheet) {
        PageUtils.showVideoBottomSheet(
          context,
          child: plPlayerController.darkVideoPage
              ? Theme(data: ThemeUtils.darkTheme, child: panel())
              : panel(),
        );
      } else {
        childKey.currentState?.showBottomSheet(
          constraints: const BoxConstraints(),
          (context) => panel(),
        );
      }
    } else {
      getMediaList();
    }
  }

  bool isPortrait = true;

  bool get horizontalScreen => plPlayerController.horizontalScreen;

  bool get showVideoSheet =>
      (!horizontalScreen && !isPortrait) || plPlayerController.isDesktopPip;

  @override
  late final RxString videoLabel = ''.obs;
  @override
  int? get timeLength => data.timeLength;
  @override
  BlockConfigMixin get blockConfig => plPlayerController;
  @override
  PlatformPlayer? get player => plPlayerController.videoPlayerController;
  @override
  bool get isFullScreen => plPlayerController.isFullScreen.value;
  @override
  bool get autoPlay => _autoPlay.value;
  set autoPlay(bool value) => _autoPlay.value = value;
  @override
  bool get preInitPlayer => plPlayerController.preInitPlayer;
  @override
  int get currPosInMilliseconds =>
      defaultST?.inMilliseconds ?? plPlayerController.positionInMilliseconds;
  @override
  Future<void> seekTo(Duration duration, {required bool isSeek}) =>
      plPlayerController.seekTo(duration, isSeek: isSeek);

  @override
  Widget buildItem(Object item, Animation<double> animation) {
    final theme = ThemeUtils.theme;
    return Align(
      alignment: Alignment.centerLeft,
      child: SlideTransition(
        position: animation.drive(
          Tween<Offset>(
            begin: const Offset(-1.0, 0.0),
            end: Offset.zero,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: GestureDetector(
            onHorizontalDragUpdate: (DragUpdateDetails details) {
              if (details.delta.dx < 0) {
                onRemoveItem(listData.indexOf(item), item);
              }
            },
            child: SearchText(
              bgColor: theme.colorScheme.secondaryContainer.withValues(
                alpha: 0.8,
              ),
              textColor: theme.colorScheme.onSecondaryContainer,
              padding: const .symmetric(horizontal: 8, vertical: 4),
              fontSize: 14,
              text: item is SegmentModel
                  ? '跳过: ${item.segmentType.shortTitle}'
                  : '上次看到第${(item as int) + 1}P，点击跳转',
              onTap: (_) {
                if (item is int) {
                  try {
                    final part = ugcIntroCtr.videoDetail.value.pages![item];
                    ugcIntroCtr.onChangeEpisode(part);
                    SmartDialog.showToast('已跳至第${item + 1}P');
                  } catch (e) {
                    if (kDebugMode) debugPrint('$e');
                    SmartDialog.showToast('跳转失败');
                  }
                  onRemoveItem(listData.indexOf(item), item);
                } else if (item is SegmentModel) {
                  onSkip(item, isSeek: false);
                  onRemoveItem(listData.indexOf(item), item);
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  ({int mode, int fontSize, Color color})? dmConfig;
  String? savedDanmaku;

  /// 发送弹幕
  Future<void> showShootDanmakuSheet() async {
    if (plPlayerController.dmState.contains(cid.value)) {
      SmartDialog.showToast('UP主已关闭弹幕');
      return;
    }
    final isPlaying =
        _autoPlay.value && plPlayerController.playerStatus.isPlaying;
    if (isPlaying) {
      await plPlayerController.pause();
    }
    await Get.key.currentState!.push(
      PublishRoute(
        pageBuilder: (buildContext, animation, secondaryAnimation) {
          final child = SendDanmakuPanel(
            cid: cid.value,
            bvid: bvid,
            progress: plPlayerController.positionInMilliseconds,
            initialValue: savedDanmaku,
            onSave: (danmaku) => savedDanmaku = danmaku,
            onSuccess: (danmakuModel) {
              savedDanmaku = null;
              plPlayerController.danmakuController?.addDanmaku(danmakuModel);
            },
            dmConfig: dmConfig,
            onSaveDmConfig: (dmConfig) => this.dmConfig = dmConfig,
          );
          if (plPlayerController.darkVideoPage) {
            return Theme(data: ThemeUtils.darkTheme, child: child);
          }
          return child;
        },
      ),
    );
    if (isPlaying) {
      plPlayerController.play();
    }
  }

  VideoItem findVideoByQa(int qa, {bool setCodecs = false}) {
    /// 根据currentVideoQa和currentDecodeFormats 重新设置videoUrl
    final videoList = data.dash!.video!.where((i) => i.id == qa).toList();

    final currentCodes = currentDecodeFormats.codes;
    VideoItem? bestVideo;
    int bestIndex = preferCodecs.length;
    for (final video in videoList) {
      final codecs = video.codecs!;
      if (currentCodes.any(codecs.startsWith)) {
        return video;
      }
      for (int i = 0; i < bestIndex; i++) {
        if (preferCodecs[i].codes.any(codecs.startsWith)) {
          bestIndex = i;
          bestVideo = video;
          break;
        }
      }
    }

    if (setCodecs) {
      if (bestIndex < preferCodecs.length) {
        currentDecodeFormats = preferCodecs[bestIndex];
      } else {
        currentDecodeFormats = VideoDecodeFormatType.fromString(
          videoList.first.codecs!,
        );
      }
    }

    return bestVideo ?? videoList.first;
  }

  /// 更新画质、音质
  Future<void> updatePlayer({
    int? videoQuality,
    bool? automatic,
    NetworkSource? source,
  }) async {
    final quality = videoQuality ?? currentVideoQa.value?.code;
    if (quality == null) return;
    final player = plPlayerController.videoPlayerController;
    final completed = player is OfficialPlayer && player.state.completed;
    final shouldPlay =
        !completed &&
        (audioSessionHandler?.wantsPlayback(plPlayerController) ??
            plPlayerController.playerStatus.isPlaying);
    // This flag also keeps the player controls mounted while playback is paused.
    _autoPlay.value = true;
    // A completed stream has no future boundary for a smooth quality switch.
    playedTime = completed ? Duration.zero : player?.state.position;
    plPlayerController
      ..isBuffering.value = false
      ..buffered.value = 0;

    firstVideo = findVideoByQa(quality, setCodecs: true);
    videoUrl = VideoUtils.getCdnUrl(firstVideo.playUrls);
    _videoTrack = DashTrack(
      source: videoUrl!,
      id: firstVideo.id,
      bandwidth: firstVideo.bandWidth,
      codecs: firstVideo.codecs,
      urls: firstVideo.playUrls,
    );

    _audioTrack = null;

    /// 根据currentAudioQa 重新设置audioUrl
    final audioList = data.dash?.audio;
    if (currentAudioQa != null && audioList != null && audioList.isNotEmpty) {
      final firstAudio = audioList.firstWhere(
        (i) => i.id == currentAudioQa!.code,
        orElse: () => audioList.first,
      );
      currentAudioQa = AudioQuality.fromCode(firstAudio.id);
      audioUrl = VideoUtils.getCdnUrl(firstAudio.playUrls, isAudio: true);
      _audioTrack = DashTrack(
        source: audioUrl!,
        id: firstAudio.id,
        bandwidth: firstAudio.bandWidth,
        urls: firstAudio.playUrls,
      );
    } else {
      currentAudioQa = null;
      audioUrl = '';
    }

    await playerInit(
      autoplay: shouldPlay,
      automatic: automatic,
      source: source,
    );
  }

  Worker? _entryStatusWorker;

  void _releaseCurrentOutputFrame() {
    final player = plPlayerController.videoPlayerController;
    if (player is OfficialPlayer && player.windowKey == heroTag) {
      if (player.frameKey case final key?) {
        unawaited(OfficialPlayer.releaseVideoFrame(key));
      }
    }
  }

  Future<void>? initPlayerIfNeeded(bool autoFullScreenFlag) {
    if (!_autoPlay.value) {
      (args['videoEntry'] as VideoEntrySnapshot?)?.revealVideo();
    }
    if (_autoPlay.value ||
        (plPlayerController.preInitPlayer && !plPlayerController.processing) &&
            (isFileSource
                ? true
                : videoPlayerKey.currentState?.mounted == true)) {
      return playerInit(
        autoFullScreenFlag: autoFullScreenFlag && _autoPlay.value,
      );
    }
    _releaseCurrentOutputFrame();
    return null;
  }

  NetworkSource networkSource({bool? automatic}) {
    final accepted = _acceptedSource;
    final ladder = !isFileSource && _videoTrack != null && _audioTrack != null
        ? accepted != null &&
                  identical(accepted.videoTrack, _videoTrack) &&
                  identical(accepted.audioTrack, _audioTrack)
              ? accepted.videoTracks
              : DashSelection.videoLadder(data, _videoTrack!)
        : const <DashTrack>[];
    return NetworkSource(
      videoSource: videoUrl!,
      audioSource: audioUrl,
      officialPreloadToken: data.officialPreloadToken,
      videoTrack: _videoTrack,
      audioTrack: _audioTrack,
      videoTracks: ladder,
      automaticVideo:
          (automatic ?? plPlayerController.cacheAutomaticVideo) &&
          DashSelection.supportsAutomatic(ladder),
      windowMaxQuality:
          accepted != null &&
              identical(accepted.videoTrack, _videoTrack) &&
              identical(accepted.audioTrack, _audioTrack)
          ? accepted.windowMaxQuality
          : _windowMaxQuality,
      onVideoQuality: _acceptVideoQuality,
      refresh: _refreshOfficialSource,
      onRefreshed: _acceptRefreshedSource,
    );
  }

  int _filePlaybackRevision = 0;
  final _entryFrameReady = Completer<void>();
  Future<void> get entryFrameReady => _entryFrameReady.future;

  void _revealEntryVideo() {
    if (!_entryFrameReady.isCompleted) _entryFrameReady.complete();
    (args['videoEntry'] as VideoEntrySnapshot?)?.revealVideo();
  }

  void _acceptFilePosition(int revision, int sourceCid, Duration position) {
    if (!isClosed &&
        isFileSource &&
        revision == _filePlaybackRevision &&
        cid.value == sourceCid) {
      playedTime = position;
    }
  }

  Future<void> playerInit({
    bool? autoplay,
    bool autoFullScreenFlag = false,
    bool? automatic,
    NetworkSource? source,
  }) async {
    final entrySnapshot = args['videoEntry'] as VideoEntrySnapshot?;
    if (!_entryFrameReady.isCompleted || entrySnapshot?.image != null) {
      _entryStatusWorker ??= everAll(
        [
          plPlayerController.dataStatus,
          plPlayerController.onlyPlayAudio,
          plPlayerController.backendRevision,
        ],
        (_) {
          if (plPlayerController.dataStatus.value == .error ||
              plPlayerController.onlyPlayAudio.value ||
              (plPlayerController.dataStatus.value == .loaded &&
                  plPlayerController.videoPlayerController is NativePlayer)) {
            _revealEntryVideo();
          }
        },
      );
    }
    automaticVideo.value = false;
    actualVideoQa.value = null;
    Duration? seek = Duration(
      milliseconds: data.normalizeStartPosition(
        (defaultST ?? playedTime)?.inMilliseconds ?? 0,
      ),
    );
    if (seek == .zero) seek = null;
    seek = getFirstSegment(seek?.inMilliseconds ?? 0) ?? seek;
    final fileRevision = ++_filePlaybackRevision;
    final sourceCid = cid.value;
    final playbackSource = isFileSource
        ? FileSource(
            dir: args['dirPath'],
            onPositionCheckpoint: (position) =>
                _acceptFilePosition(fileRevision, sourceCid, position),
            typeTag: entry.typeTag!,
            isMp4: entry.mediaType == 1,
            hasDashAudio: entry.hasDashAudio,
          )
        : source ?? networkSource(automatic: automatic);
    await plPlayerController.setDataSource(
      playbackSource,
      seekTo: seek,
      duration: data.timeLength == null
          ? null
          : Duration(milliseconds: data.timeLength!),
      isVertical: isVertical.value,
      aid: aid,
      bvid: bvid,
      cid: cid.value,
      autoplay: autoplay ?? _autoPlay.value,
      epid: isUgc ? null : epId,
      seasonId: isUgc ? null : seasonId,
      pgcType: isUgc ? null : pgcType,
      videoType: videoType,
      onFirstVideoFrame: _revealEntryVideo,
      onRetainedVideoPreview: entrySnapshot?.revealVideo,
      frameKey: frameKey,
      windowKey: heroTag,
      onInit: () {
        if (plPlayerController.videoPlayerController is! OfficialPlayer ||
            plPlayerController.onlyPlayAudio.value ||
            !(autoplay ?? _autoPlay.value)) {
          _revealEntryVideo();
        }
        videoState.value = true;
        setSubtitle(vttSubtitlesIndex.value);
      },
      width: firstVideo.width,
      height: firstVideo.height,
      volume: isFileSource ? null : volume,
      autoFullScreenFlag: autoFullScreenFlag,
      rotate: _rotate,
    );

    if (isClosed) return;
    if (playbackSource is NetworkSource &&
        identical(plPlayerController.dataSource, playbackSource) &&
        plPlayerController.dataStatus.value == .loaded) {
      // Return preparation follows the accepted source, including later window expansion.
      _acceptRefreshedSource(playbackSource, playbackSource);
    }

    if (plPlayerController.enableBlock) {
      initSkip();
    }

    if (!isFileSource) {
      if (vttSubtitlesIndex.value == -1) {
        _queryPlayInfo();
      }

      if (plPlayerController.showDmChart && dmTrend.value == null) {
        _getDmTrend();
      }
    }

    defaultST = null;
  }

  bool isQuerying = false;
  int _videoUrlRequest = 0;

  void _invalidateVideoUrl() {
    ++_videoUrlRequest;
    isQuerying = false;
  }

  bool _isCurrentVideoUrl(int request) =>
      !isClosed && request == _videoUrlRequest;

  bool get _cacheablePlayUrl =>
      (_actualVideoType ?? videoType) == VideoType.ugc &&
      epId == null &&
      seasonId == null &&
      currLang.value == null;

  PlayUrlKey get _playUrlKey => (
    bvid: bvid,
    cid: cid.value,
    tryLook: plPlayerController.tryLook,
    voiceBalance: plPlayerController.requestLoudnessMetadata,
  );

  final languages = Rxn<List<LanguageItem>>();
  final currLang = Rxn<String>();
  void setLanguage(String language) {
    if (currLang.value == language) return;
    if (!isLoginVideo) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    currLang.value = language;
    queryVideoUrl(fromReset: true);
  }

  Future<LoadingState<PlayUrlModel>> _getVideoUrl(int quality) {
    return VideoHttp.videoUrl(
      cid: cid.value,
      bvid: bvid,
      qn: quality,
      epid: epId,
      seasonId: seasonId,
      tryLook: plPlayerController.tryLook,
      videoType: _actualVideoType ?? videoType,
      language: currLang.value,
      voiceBalance: plPlayerController.requestLoudnessMetadata,
    );
  }

  Future<NetworkSource?> _refreshOfficialSource(NetworkSource source) async {
    final request = _videoUrlRequest;
    final account = Accounts.video;
    final videoTrack = source.videoTrack;
    final audioTrack = source.audioTrack;
    final codec = firstVideo.codecid;
    final player = plPlayerController.videoPlayerController;
    bool current() =>
        _isCurrentVideoUrl(request) &&
        identical(account, Accounts.video) &&
        identical(plPlayerController.dataSource, source) &&
        identical(plPlayerController.videoPlayerController, player);
    if (!current() || videoTrack == null) return null;
    final quality = source.videoTracks.fold(
      videoTrack.id,
      (highest, track) => track.id > highest ? track.id : highest,
    );
    final result = await _getVideoUrl(quality);
    if (!current()) return null;
    if (result case Success(:final response)) {
      if (source.videoTracks.isNotEmpty && response.dash != null) {
        await _supplementVideoQualities(response);
        if (!current()) return null;
      }
      final ladder = DashSelection.refreshVideoLadder(
        response,
        source.videoTracks,
      );
      if (ladder == null) return null;
      final video = response.dash?.video
          ?.where(
            (item) =>
                item.id == videoTrack.id &&
                (videoTrack.codecs != null
                    ? item.codecs == videoTrack.codecs
                    : item.codecid == codec),
          )
          .firstOrNull;
      final audio = response.dash?.audio
          ?.where(
            (item) => item.id == audioTrack?.id,
          )
          .firstOrNull;
      if (video == null || (audioTrack != null && audio == null)) return null;
      final videoUrl = VideoUtils.getCdnUrl(video.playUrls);
      final audioUrl = audio == null
          ? null
          : VideoUtils.getCdnUrl(audio.playUrls, isAudio: true);
      final next = NetworkSource(
        videoSource: videoUrl,
        audioSource: audioUrl,
        officialPreloadToken: source.officialPreloadToken,
        videoTracks: ladder,
        automaticVideo: source.automaticVideo,
        windowMaxQuality: source.windowMaxQuality,
        videoTrack: ladder.isNotEmpty
            ? ladder.firstWhere((track) => track.id == videoTrack.id)
            : DashTrack(
                source: videoUrl,
                id: video.id,
                bandwidth: video.bandWidth,
                codecs: video.codecs,
                urls: video.playUrls,
              ),
        audioTrack: audio == null
            ? null
            : DashTrack(
                source: audioUrl!,
                id: audio.id,
                bandwidth: audio.bandWidth,
                urls: audio.playUrls,
              ),
        refresh: _refreshOfficialSource,
        onRefreshed: _acceptRefreshedSource,
        onVideoQuality: _acceptVideoQuality,
      );
      return next;
    }
    return null;
  }

  void _acceptRefreshedSource(NetworkSource previous, NetworkSource next) {
    if (isClosed || !identical(plPlayerController.dataSource, previous)) return;
    videoUrl = next.videoSource;
    audioUrl = next.audioSource;
    _videoTrack = next.videoTrack;
    _audioTrack = next.audioTrack;
    // Return preparation must keep refreshed URLs for every allowed quality.
    _acceptedSource = next;
    plPlayerController.dataSource = next;
  }

  Future<void> _supplementVideoQualities(PlayUrlModel resource) async {
    final quality = resource.missingVideoQualityBelowHighest;
    if (quality == -1) return;
    final result = await _getVideoUrl(quality);
    if (result case Success(:final response)) {
      resource.dash!.video!.merge(response.dash?.video);
    }
  }

  Volume? volume;

  // 视频链接
  /// TODO: merge [DownloadHttp.getVideoUrl].
  Future<void> queryVideoUrl({
    bool fromReset = false,
    bool autoFullScreenFlag = false,
  }) async {
    if (isClosed) return;
    if (isFileSource) {
      return initPlayerIfNeeded(autoFullScreenFlag);
    }
    if (isQuerying && !fromReset) return;
    // Optional warm-up must not fail the independent URL request.
    final warmup = plPlayerController.warmUpOfficialRuntime().catchError(
      (Object _) {},
    );
    final request = ++_videoUrlRequest;
    isQuerying = true;
    try {
      await _queryVideoUrl(fromReset, autoFullScreenFlag, request, warmup);
    } catch (_) {
      if (_isCurrentVideoUrl(request)) _releaseCurrentOutputFrame();
      rethrow;
    } finally {
      if (_isCurrentVideoUrl(request)) {
        isQuerying = false;
        if (!videoState.value) {
          _releaseCurrentOutputFrame();
          (args['videoEntry'] as VideoEntrySnapshot?)?.revealVideo();
        }
      }
    }
  }

  @pragma('vm:prefer-inline')
  Future<void> _queryVideoUrl(
    bool fromReset,
    bool autoFullScreenFlag,
    int request,
    Future<void> warmup,
  ) async {
    if (plPlayerController.enableSponsorBlock && isBlock && !fromReset) {
      querySponsorBlock(bvid: bvid, cid: cid.value);
    }
    if (PlatformUtils.isMobile || Platform.isLinux) {
      final isWiFi = await ConnectivityUtils.isWiFi;
      if (!_isCurrentVideoUrl(request)) return;
      plPlayerController
        ..cacheVideoQa = isWiFi
            ? Pref.defaultVideoQa
            : Pref.defaultVideoQaCellular
        ..cacheAudioQa = isWiFi
            ? Pref.defaultAudioQa
            : Pref.defaultAudioQaCellular
        ..cacheAutomaticVideo = isWiFi
            ? Pref.officialAutoVideo
            : Pref.officialAutoVideoCellular;
      _codecCellular = !isWiFi;
    }

    final playbackAccount = Accounts.video;
    final cacheable = _cacheablePlayUrl;
    final cacheKey = _playUrlKey;
    final prefetched = !fromReset && cacheable
        ? await VideoHttp.takePrefetchedVideoUrl(cacheKey)
        : null;
    if (!_isCurrentVideoUrl(request)) return;
    final result = prefetched == null
        ? await _getVideoUrl(VideoQuality.hdrVivid.code)
        : Success(prefetched);
    if (!_isCurrentVideoUrl(request)) return;

    if (result case Success(:final response)) {
      if (cacheable && prefetched == null) {
        VideoHttp.rememberPlaybackResponse(playbackAccount, cacheKey, response);
      }
      // Keep all response mutations local until this request is still current.
      if (response.dash != null) await _supplementVideoQualities(response);
      if (response.dash != null &&
          Pref.officialCodecDefault(cellular: _codecCellular)) {
        await warmup;
      }
      if (!_isCurrentVideoUrl(request)) return;
      preferCodecs = Pref.playbackCodecs(cellular: _codecCellular);
      data = response;

      languages.value = data.language?.items;
      currLang.value = data.curLanguage;

      volume = data.volume;

      if (!fromReset) {
        final progress = args.remove('progress');
        if (progress != null) {
          defaultST = Duration(milliseconds: progress);
        } else {
          defaultST = Duration(milliseconds: data.lastPlayTime);
        }
      }

      if (!isUgc && !fromReset && plPlayerController.enablePgcSkip) {
        if (data.clipInfoList case final clipInfoList?) {
          resetBlock();
          handleSBData(clipInfoList);
        }
      }

      if (data.acceptDesc?.contains('试看') == true) {
        SmartDialog.showToast(
          '该视频为专属视频，仅提供试看',
          displayTime: const Duration(seconds: 3),
        );
      }
      final dash = data.dash;
      if (dash == null) {
        if (data.durl case final durl?) {
          // it will cause all files to be opened simultaneously
          if (durl.length > 1) {
            // TODO: refa
            final sb = StringBuffer('edl://!no_chapters;');
            for (var i in durl) {
              final video = VideoUtils.getCdnUrl(i.playUrls);
              sb.write('%${video.length}%$video,length=${i.length! / 1000};');
            }
            videoUrl = sb.toString();
          } else {
            videoUrl = VideoUtils.getCdnUrl(durl.single.playUrls);
          }

          audioUrl = '';

          // 实际为FLV/MP4格式，但已被淘汰，这里仅做兜底处理
          final videoQuality = VideoQuality.fromFormat(
            data.quality!,
            data.supportFormats,
          );
          firstVideo = VideoItem(
            id: data.quality!,
            baseUrl: videoUrl,
            codecs: 'avc1',
            quality: videoQuality,
          );
          _setVideoHeight();
          currentDecodeFormats = VideoDecodeFormatType.AVC;
          currentVideoQa.value = videoQuality;
          await initPlayerIfNeeded(autoFullScreenFlag);
          return;
        } else {
          SmartDialog.showToast('视频资源不存在');
          _autoPlay.value = false;
          videoState.value = false;
          if (plPlayerController.isFullScreen.value) {
            plPlayerController.triggerFullScreen(status: false);
          }
          return;
        }
      }

      final selection = DashSelection.select(
        data,
        videoQuality: plPlayerController.cacheVideoQa!,
        audioQuality: plPlayerController.cacheAudioQa,
        preferredCodecs: preferCodecs,
      );
      firstVideo = selection.video;
      currentVideoQa.value = firstVideo.quality;
      currentDecodeFormats = selection.codec;
      _setVideoHeight();
      videoUrl = VideoUtils.getCdnUrl(firstVideo.playUrls);
      _videoTrack = DashTrack(
        source: videoUrl!,
        id: firstVideo.id,
        bandwidth: firstVideo.bandWidth,
        codecs: firstVideo.codecs,
        urls: firstVideo.playUrls,
      );

      /// 优先顺序 设置中指定质量 -> 当前可选的最高质量
      _audioTrack = null;
      final firstAudio = selection.audio;
      if (firstAudio != null) {
        audioUrl = VideoUtils.getCdnUrl(firstAudio.playUrls, isAudio: true);
        _audioTrack = DashTrack(
          source: audioUrl!,
          id: firstAudio.id,
          bandwidth: firstAudio.bandWidth,
          urls: firstAudio.playUrls,
        );
        currentAudioQa = AudioQuality.fromCode(firstAudio.id);
      } else {
        audioUrl = '';
      }
      _windowMaxQuality =
          Platform.isAndroid &&
              Pref.officialAudioBackend &&
              Pref.officialWindowQuality &&
              _audioTrack != null &&
              DashSelection.supportsAutomatic(
                DashSelection.videoLadder(data, _videoTrack!),
              )
          ? DashSelection.windowMaximum(
              firstVideo,
              loggedIn: playbackAccount.isLogin,
            )
          : 0;
      if (_windowMaxQuality > 0) plPlayerController.cacheAutomaticVideo = true;
      await initPlayerIfNeeded(autoFullScreenFlag);
    } else {
      _autoPlay.value = false;
      videoState.value = false;
      if (plPlayerController.isFullScreen.value) {
        plPlayerController.triggerFullScreen(status: false);
      }
      result.toast();
    }
  }

  late final List<PostSegmentModel> postList = <PostSegmentModel>[];
  void onBlock(BuildContext context) {
    if (postList.isEmpty) {
      postList.add(
        PostSegmentModel(
          segment: Pair(
            first: 0,
            second: plPlayerController.positionInMilliseconds / 1000,
          ),
          category: SegmentType.sponsor,
          actionType: ActionType.skip,
        ),
      );
    }
    if (plPlayerController.isFullScreen.value || showVideoSheet) {
      final child = PostPanel(
        enableSlide: false,
        videoDetailController: this,
        plPlayerController: plPlayerController,
      );
      PageUtils.showVideoBottomSheet(
        context,
        child: plPlayerController.darkVideoPage
            ? Theme(data: ThemeUtils.darkTheme, child: child)
            : child,
      );
    } else {
      childKey.currentState?.showBottomSheet(
        constraints: const BoxConstraints(),
        (context) => PostPanel(
          videoDetailController: this,
          plPlayerController: plPlayerController,
        ),
      );
    }
  }

  RxList<Subtitle> subtitles = RxList<Subtitle>();
  final Map<int, ({bool isData, String id})> vttSubtitles = {};
  late final vttSubtitlesIndex = (-1).obs;
  late final showVP = true.obs;
  late final viewPointList = <ViewPointSegment>[].obs;

  int _subtitleRequest = 0;

  // 设定字幕轨道
  Future<void> setSubtitle(int index) async {
    final request = ++_subtitleRequest;
    final player = plPlayerController.videoPlayerController;
    final videoCid = cid.value;
    bool current() =>
        !isClosed &&
        request == _subtitleRequest &&
        cid.value == videoCid &&
        identical(player, plPlayerController.videoPlayerController);
    if (index <= 0) {
      await player?.setSubtitleTrack(.no());
      if (current()) vttSubtitlesIndex.value = index;
      return;
    }
    if (index > subtitles.length) return;
    final sub = subtitles[index - 1];
    try {
      var subtitle = vttSubtitles[index - 1];
      if (subtitle == null) {
        final result = await VideoHttp.getSubtitles(sub.subtitleUrl!);
        if (!current() || result == null) return;
        subtitle = (isData: true, id: result);
        vttSubtitles[index - 1] = subtitle;
      }
      if (!current()) return;
      final uri = subtitle.isData ? 'memory://${subtitle.id}' : subtitle.id;
      await player?.setSubtitleTrack(
        SubtitleTrack(uri, sub.lanDoc, sub.lan, uri: true),
      );
      if (current()) vttSubtitlesIndex.value = index;
    } catch (_) {
      if (current()) SmartDialog.showToast('字幕加载失败，请尝试 VTT 或 SRT 字幕');
    }
  }

  // interactive video
  int? graphVersion;
  EdgeInfoData? steinEdgeInfo;
  late final RxBool showSteinEdgeInfo = false.obs;

  Future<void> getSteinEdgeInfo([int? edgeId]) async {
    steinEdgeInfo = null;
    try {
      final res = await Request().get(
        '/x/stein/edgeinfo_v2',
        queryParameters: {
          'bvid': bvid,
          'graph_version': graphVersion,
          'edge_id': ?edgeId,
        },
      );
      if (res.data['code'] == 0) {
        steinEdgeInfo = EdgeInfoData.fromJson(res.data['data']);
      } else {
        if (kDebugMode) {
          debugPrint('getSteinEdgeInfo error: ${res.data['message']}');
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('getSteinEdgeInfo: $e');
    }
  }

  late bool continuePlayingPart = Pref.continuePlayingPart;

  Future<void> _queryPlayInfo() async {
    final request = _videoUrlRequest;
    final videoCid = cid.value;
    final videoBvid = bvid;
    bool current() =>
        _isCurrentVideoUrl(request) &&
        cid.value == videoCid &&
        bvid == videoBvid;
    ++_subtitleRequest;
    vttSubtitles.clear();
    vttSubtitlesIndex.value = 0;
    if (plPlayerController.showViewPoints) {
      viewPointList.clear();
    }
    final res = await VideoHttp.playInfo(
      bvid: bvid,
      cid: cid.value,
      seasonId: seasonId,
      epId: epId,
    );
    if (!current()) return;
    if (res case Success(:final response)) {
      // interactive video
      if (isUgc && graphVersion == null) {
        try {
          if (ugcIntroCtr.videoDetail.value.rights?.isSteinGate == 1) {
            graphVersion = response.interaction?.graphVersion;
            getSteinEdgeInfo();
          }
        } catch (e) {
          if (kDebugMode) debugPrint('handle stein: $e');
        }
      }

      if (isUgc && continuePlayingPart) {
        continuePlayingPart = false;
        final lastCid =
            VideoHttp.recentVideoPlayback(bvid)?.cid ?? response.lastPlayCid;
        if (lastCid != null && lastCid != 0 && lastCid != cid.value) {
          try {
            final pages = ugcIntroCtr.videoDetail.value.pages;
            if (pages != null && pages.length > 1) {
              final index = pages.indexWhere((item) => item.cid == lastCid);
              if (index != -1) {
                onAddItem(index);
              }
            }
          } catch (_) {}
        }
      }

      if (plPlayerController.showViewPoints &&
          response.viewPoints?.firstOrNull?.type == 2) {
        try {
          viewPointList.value = response.viewPoints!.map((item) {
            final end = (item.to! / (data.timeLength! / 1000)).clamp(0.0, 1.0);
            return ViewPointSegment(
              end: end,
              title: item.content,
              url: item.imgUrl,
              from: item.from,
              to: item.to,
            );
          }).toList();
        } catch (_) {}
      }

      if (response.subtitle?.subtitles case final sub? when (sub.isNotEmpty)) {
        _setSubtitle(sub);
      } else if (!Accounts.main.isLogin) {
        final res = await DmGrpc.dmView(aid, cid.value);
        if (!current()) return;
        if (res case Success(:final response)) {
          if (response.hasSubtitle() &&
              response.subtitle.subtitles.isNotEmpty) {
            _setSubtitle(
              response.subtitle.subtitles
                  .map(
                    (i) => Subtitle(
                      lan: i.lan,
                      lanDoc: i.lanDoc,
                      subtitleUrl: i.subtitleUrl.replaceFirst(
                        RegExp('^https?:'),
                        '',
                      ),
                      isAi: i.type == .AI,
                    ),
                  )
                  .toList()
                ..sort(),
            );
          }
        } else {
          res.toast();
        }
      }
    }
  }

  Future<void> _setSubtitle(List<Subtitle> sub) async {
    subtitles.value = sub;
    final idx = switch (Pref.subtitlePreferenceV2) {
      .off => 0,
      .on => 1,
      .withoutAi => sub.first.lan.startsWith('ai') ? 0 : 1,
      .auto =>
        !sub.first.lan.startsWith('ai') ||
                (PlatformUtils.isMobile &&
                    (await FlutterVolumeController.getVolume() ?? 0.0) <= 0.0)
            ? 1
            : 0,
    };
    await setSubtitle(idx);
  }

  void updateMediaListHistory(int aid) {
    if (args['sortField'] != null) {
      VideoHttp.medialistHistory(
        desc: _mediaDesc ? 1 : 0,
        oid: aid,
        upperMid: args['mediaId'],
      );
    }
  }

  void makeHeartBeat() {
    if (plPlayerController.enableHeart &&
        !plPlayerController.playerStatus.isCompleted &&
        playedTime != null) {
      try {
        plPlayerController.makeHeartBeat(
          data.timeLength != null
              ? (data.timeLength! - playedTime!.inMilliseconds).abs() <= 1000
                    ? -1
                    : playedTime!.inSeconds
              : playedTime!.inSeconds,
          type: HeartBeatType.completed,
          isManual: true,
          aid: aid,
          bvid: bvid,
          cid: cid.value,
          epid: isUgc ? null : epId,
          seasonId: isUgc ? null : seasonId,
          pgcType: isUgc ? null : pgcType,
          videoType: videoType,
        );
      } catch (_) {}
    }
  }

  @override
  void onClose() {
    _entryStatusWorker?.dispose();
    _invalidateVideoUrl();
    _releaseCurrentOutputFrame();
    cid.close();
    if (isFileSource) {
      cacheLocalProgress();
    }
    introScrollCtr?.dispose();
    introScrollCtr = null;
    tabCtr.dispose();
    _scrollCtr?.dispose();
    animController
      ?..removeListener(_animListener)
      ..dispose();
    subtitles.clear();
    ++_subtitleRequest;
    vttSubtitles.clear();
    super.onClose();
  }

  Future<bool> onReset({bool isStein = false}) async {
    _invalidateVideoUrl();
    final request = _videoUrlRequest;
    final player = plPlayerController.videoPlayerController;
    if (player is OfficialPlayer && player.windowKey == heroTag) {
      if (player.frameKey case final key?) {
        // Capture before new media metadata changes the old output's geometry.
        await player.retainVideoFrame(key);
      }
    }
    if (!_isCurrentVideoUrl(request)) return false;
    (args['videoEntry'] as VideoEntrySnapshot?)?.revealVideo();
    if (isFileSource) {
      cacheLocalProgress();
    }

    playedTime = null;
    defaultST = null;
    videoUrl = null;
    audioUrl = null;
    _videoTrack = null;
    _audioTrack = null;
    _acceptedSource = null;
    _windowMaxQuality = 0;
    volume = null;

    // danmaku
    savedDanmaku = null;

    // subtitle
    subtitles.clear();
    vttSubtitlesIndex.value = -1;
    ++_subtitleRequest;
    vttSubtitles.clear();

    // sponsor block
    if (blockConfig.enableBlock) {
      resetBlock();
    }

    if (!isFileSource) {
      // language
      languages.value = null;
      currLang.value = null;

      // dm trend
      if (plPlayerController.showDmChart) {
        dmTrend.value = null;
      }

      // view point
      if (plPlayerController.showViewPoints) {
        viewPointList.clear();
      }

      // interactive video
      if (!isStein) {
        graphVersion = null;
      }
      steinEdgeInfo = null;
      showSteinEdgeInfo.value = false;
    }
    return true;
  }

  late final Rx<LoadingState<List<double>>?> dmTrend =
      Rx<LoadingState<List<double>>?>(null);
  late final RxBool showDmTrendChart = true.obs;

  Future<void> _getDmTrend() async {
    dmTrend.value = LoadingState<List<double>>.loading();
    try {
      final res = await Request().get(
        'https://bvc.bilivideo.com/pbp/data',
        queryParameters: {
          'aid': aid,
          'bvid': bvid,
          'cid': cid.value,
          'r': 'loader',
        },
        options: Options(
          headers: {
            'user-agent': BrowserUa.pc,
            'origin': 'https://www.bilibili.com',
            'referer': 'https://www.bilibili.com/video/$bvid',
          },
        ),
      );
      dynamic json;
      try {
        json = (res.data['modules'] as List).first['params']['data'];
      } catch (_) {
        json = res.data;
      }
      final data = PbpData.fromJson(json);
      final stepSec = data.stepSec ?? 0;
      if (stepSec != 0 && data.events?.eDefault?.isNotEmpty == true) {
        dmTrend.value = Success(data.events!.eDefault!);
        return;
      }
      dmTrend.value = const Error(null);
    } catch (e) {
      dmTrend.value = const Error(null);
      if (kDebugMode) debugPrint('_getDmTrend: $e');
    }
  }

  void showNoteList(BuildContext context) {
    String? title;
    try {
      title = ugcIntroCtr.videoDetail.value.title;
    } catch (_) {}
    if (plPlayerController.isFullScreen.value || showVideoSheet) {
      final child = NoteListPage(
        oid: aid,
        enableSlide: false,
        heroTag: heroTag,
        isStein: graphVersion != null,
        title: title,
      );
      PageUtils.showVideoBottomSheet(
        context,
        child: plPlayerController.darkVideoPage
            ? Theme(data: ThemeUtils.darkTheme, child: child)
            : child,
      );
    } else {
      childKey.currentState?.showBottomSheet(
        constraints: const BoxConstraints(),
        (context) => NoteListPage(
          oid: aid,
          heroTag: heroTag,
          isStein: graphVersion != null,
          title: title,
        ),
      );
    }
  }

  @pragma('vm:notify-debugger-on-exception')
  bool onSkipSegment() {
    try {
      if (plPlayerController.enableBlock) {
        if (listData.lastOrNull case final SegmentModel item) {
          onSkip(item, isSeek: false);
          onRemoveItem(listData.indexOf(item), item);
          return true;
        }
      }
    } catch (e, s) {
      Utils.reportError(e, s);
    }
    return false;
  }

  void toAudioPage() {
    int? id;
    int? extraId;
    PlaylistSource from = PlaylistSource.UP_ARCHIVE;
    if (isPlayAll) {
      id = args['mediaId'];
      extraId = sourceType.extraId;
      from = sourceType.playlistSource!;
    } else if (isUgc) {
      try {
        id = ugcIntroCtr.videoDetail.value.ugcSeason?.id;
        if (id != null) {
          extraId = 8;
          from = PlaylistSource.MEDIA_LIST;
        }
      } catch (_) {}
    }
    AudioPage.toAudioPage(
      itemType: 1,
      id: id,
      oid: aid,
      subId: [cid.value],
      from: from,
      heroTag: _autoPlay.value ? heroTag : null,
      start: playedTime,
      audioUrl: audioUrl,
      audioTrack: _audioTrack,
      volume: volume,
      extraId: extraId,
    );
  }

  Future<void> onDownload(BuildContext context) async {
    VideoDetailData? videoDetail;
    List<ugc.BaseEpisodeItem>? episodes;
    PgcInfoModel? pgcItem;
    if (isUgc) {
      try {
        videoDetail = ugcIntroCtr.videoDetail.value;
        if (videoDetail.ugcSeason?.sections case final sections?) {
          episodes = <ugc.BaseEpisodeItem>[];
          for (final i in sections) {
            if (i.episodes case final e?) {
              episodes.addAll(e);
            }
          }
        } else {
          episodes = videoDetail.pages;
        }
      } catch (e, s) {
        if (kDebugMode) {
          debugPrint('download ugc: $e\n\n$s');
        }
      }
    } else {
      try {
        pgcItem = pgcIntroCtr.pgcItem;
        episodes = pgcItem.episodes;
      } catch (e, s) {
        if (kDebugMode) {
          debugPrint('download pgc: $e\n\n$s');
        }
      }
    }
    if (episodes != null && episodes.isNotEmpty) {
      final downloadService = Get.find<DownloadService>();
      await downloadService.waitForInitialization;
      if (!context.mounted) {
        return;
      }
      final Set<int> cidSet = downloadService.downloadList
          .followedBy(downloadService.waitDownloadQueue)
          .map((e) => e.cid)
          .toSet();
      final targetCid = isUgc ? ugcIntroCtr.seasonCid ?? cid.value : cid.value;
      final index = episodes.indexWhere((e) => e.cid == targetCid);

      showModalBottomSheet(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        constraints: BoxConstraints(
          maxWidth: min(640, context.mediaQueryShortestSide),
        ),
        builder: (context) {
          final maxChildSize =
              PlatformUtils.isMobile && !context.mediaQuerySize.isPortrait
              ? 1.0
              : 0.7;
          return DraggableScrollableSheet(
            snap: true,
            expand: false,
            minChildSize: 0,
            snapSizes: [maxChildSize],
            maxChildSize: maxChildSize,
            initialChildSize: maxChildSize,
            builder: (context, scrollController) => DownloadPanel(
              index: index,
              videoDetail: videoDetail,
              pgcItem: pgcItem,
              episodes: episodes!,
              scrollController: scrollController,
              videoDetailController: this,
              heroTag: heroTag,
              ugcIntroController: isUgc ? ugcIntroCtr : null,
              cidSet: cidSet,
            ),
          );
        },
      );
    }
  }

  void editPlayUrl() {
    String videoUrl = this.videoUrl ?? '';
    String audioUrl = this.audioUrl ?? '';
    Widget textField({
      required String label,
      required String initialValue,
      required ValueChanged<String> onChanged,
    }) => TextFormField(
      minLines: 1,
      maxLines: 3,
      onChanged: onChanged,
      initialValue: initialValue,
      decoration: InputDecoration(
        label: Text(label),
        border: const OutlineInputBorder(),
      ),
    );
    showDialog(
      context: Get.context!,
      builder: (context) => AlertDialog(
        constraints: Style.dialogFixedConstraints,
        title: const Text('播放地址'),
        content: Column(
          spacing: 20,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            textField(
              label: 'Video Url',
              initialValue: videoUrl,
              onChanged: (value) => videoUrl = value,
            ),
            textField(
              label: 'Audio Url',
              initialValue: audioUrl,
              onChanged: (value) => audioUrl = value,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Get.back();
              if (videoUrl != this.videoUrl || audioUrl != this.audioUrl) {
                volume = null;
              }
              _invalidateVideoUrl();
              this.videoUrl = videoUrl;
              this.audioUrl = audioUrl;
              playerInit();
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  @pragma('vm:notify-debugger-on-exception')
  Future<void> onCast() async {
    SmartDialog.showLoading();
    final res = await VideoHttp.tvPlayUrl(
      cid: cid.value,
      objectId: epId ?? aid,
      playurlType: epId != null ? 2 : 1,
      qn: currentVideoQa.value?.code,
    );
    SmartDialog.dismiss();
    if (res case Success(:final response)) {
      final first = response.durl?.firstOrNull;
      if (first == null || first.playUrls.isEmpty) {
        SmartDialog.showToast('不支持投屏');
        return;
      }
      final url = VideoUtils.getCdnUrl(first.playUrls);

      String? title;
      try {
        if (isUgc) {
          title = Get.find<UgcIntroController>(
            tag: heroTag,
          ).videoDetail.value.title;
        } else {
          title = Get.find<PgcIntroController>(
            tag: heroTag,
          ).videoDetail.value.title;
        }
      } catch (_) {}
      if (kDebugMode) {
        debugPrint(title);
      }
      Get.toNamed(
        '/dlna',
        parameters: {
          'url': url,
          'title': ?title,
        },
      );
    } else {
      res.toast();
    }
  }
}
