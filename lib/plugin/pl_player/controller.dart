import 'dart:async' show StreamSubscription, Timer, unawaited;
import 'dart:convert' show ascii, utf8;
import 'dart:io' show Platform;
import 'dart:math' show max, min;
import 'dart:ui' as ui;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/audio_normalization.dart';
import 'package:PiliPlus/models/common/super_resolution_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/video/video_shot/data.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/double_tap_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/duration.dart';
import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/seek_display.dart';
import 'package:PiliPlus/plugin/pl_player/models/video_fit_type.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/services/playback_focus.dart';
import 'package:PiliPlus/plugin/pl_player/audio_ducking.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/asset_utils.dart';
import 'package:PiliPlus/utils/desktop/window_controller.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/box_ext.dart';
import 'package:PiliPlus/utils/extension/native_geometry_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/ios/pip_helper.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, KeyDownEvent, PlatformException;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi show Size, Rectangle;
import 'package:path/path.dart' as path;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

typedef PlayCallback = Future<void>? Function();
typedef PlayOwner = ({String tag, Type? type});

class PlPlayerController
    with BlockConfigMixin, AudioNormalizationMixin
    implements AudioFocusClient {
  final _audioDucking = AudioDucking();
  @override
  bool get audioFocusAvailable =>
      _playerCount > 0 && _videoPlayerController != null;
  @override
  bool get audioFocusPlaying => _videoPlayerController?.state.playing ?? false;
  @override
  Future<void> setAudioDucked(bool ducked) =>
      _audioDucking.apply(_videoPlayerController, ducked);
  @override
  Future<void> playForAudioFocus() async {
    final revision = _sourceRevision;
    await _fallback;
    await _officialCrashRecovery;
    await restoreOfficialPlayer(retryResource: true);
    if (!_currentSource(revision) ||
        !audioFocusAvailable ||
        !(audioSessionHandler?.wantsPlayback(this) ?? true)) {
      return;
    }
    final player = _videoPlayerController;
    if (player is OfficialPlayer && player.resourceUnavailable) {
      throw PlatformException(code: 'resource_unavailable');
    }
    try {
      await player?.play();
    } catch (error) {
      if (player is! OfficialPlayer ||
          !OfficialPlayer.isProcessFailure(error)) {
        rethrow;
      }
      if (!_currentSource(revision)) return;
      // Keep focus intent while the failed start joins the existing recovery.
      if (_officialRecovery != null) {
        await _officialRecovery;
      } else if (player.processReclaimed) {
        await restoreOfficialPlayer();
      } else {
        await _recoverOfficialCrash(player);
      }
      if (!_currentSource(revision) ||
          !audioFocusAvailable ||
          !(audioSessionHandler?.wantsPlayback(this) ?? true)) {
        return;
      }
      final replacement = _videoPlayerController;
      if (identical(replacement, player)) rethrow;
      if (!replacement!.state.playing) await replacement.play();
    }
    if (_currentSource(revision) && audioFocusAvailable) {
      playerStatus = .playing;
    }
  }

  @override
  Future<void> pauseForAudioFocus() async {
    await _fallback;
    if (!audioFocusAvailable) return;
    await _videoPlayerController?.pause();
    playerStatus = .paused;
  }

  PlatformPlayer? _videoPlayerController;
  // Idle runtime must not expose playback UI before a source exists.
  OfficialPlayer? _warmedOfficial;
  static Future<void>? _pendingOfficialDisposal;
  final backendRevision = 0.obs;
  String? _officialFallbackReason;
  bool _forceMpv = false;
  Volume? _sourceVolume;
  bool get requestLoudnessMetadata =>
      enableAudioNormalization ||
      (Platform.isAndroid &&
          Pref.officialAudioBackend &&
          const {'normal', 'high_dynamic'}.contains(Pref.officialLoudnessMode));
  Future<PlatformPlayer>? _fallback;
  Future<void> _playerCommands = Future.value();
  Future<void>? _backendDisposal;
  Future<void>? _officialRecovery;
  int _officialRecoveryRevision = -1;
  int _officialCrashRecoveryRevision = -1;
  Future<void>? _officialCrashRecovery;
  int _sourceRevision = 0;

  Future<T> _enqueuePlayer<T>(Future<T> Function() action) {
    final result = _playerCommands.then((_) => action());
    _playerCommands = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  bool _currentSource(int revision) =>
      _playerCount > 0 && revision == _sourceRevision;

  Future<void> _disposeBackend(PlatformPlayer player) {
    final disposal = _backendDisposal = player.dispose();
    unawaited(
      disposal.catchError((Object error) {
        debugPrint('Player disposal failed: $error');
      }),
    );
    return disposal;
  }

  Future<void>? _cancelPreparingOfficial() {
    final player = _videoPlayerController;
    if (player is! OfficialPlayer ||
        (!player.isPreparing && !player.processReclaimed)) {
      return null;
    }
    // Unblock the current queue item before waiting for the next one.
    _removeListeners();
    _videoPlayerController = null;
    _videoController = null;
    return _disposeBackend(player);
  }

  Future<void> suspendForAudioPage() {
    final revision = ++_sourceRevision;
    _cancelSubForSeek();
    _seekDisplay.reset();
    unawaited(audioSessionHandler?.release(this));
    final stopping = _cancelPreparingOfficial();
    return _enqueuePlayer(() async {
      await stopping;
      final warmed = _warmedOfficial;
      _warmedOfficial = null;
      if (warmed != null) await _disposeBackend(warmed);
      if (_currentSource(revision)) _processing = false;
      if (stopping != null) backendRevision.value++;
      final player = _videoPlayerController;
      if (player is! OfficialPlayer) {
        await player?.pause();
        return;
      }
      _removeListeners();
      await _disposeBackend(player);
      _videoPlayerController = null;
      _videoController = null;
      backendRevision.value++;
    });
  }

  bool get hasVideoOutput {
    backendRevision.value;
    return _videoController != null || _videoPlayerController is OfficialPlayer;
  }

  bool get needsOfficialVideoSurface =>
      _videoPlayerController is OfficialPlayer && !onlyPlayAudio.value;

  String get backendDescription => _videoPlayerController is OfficialPlayer
      ? '官方 IJK · 9.14.0'
      : _officialFallbackReason == null
      ? 'mpv'
      : 'mpv（回退：$_officialFallbackReason）';
  VideoController? _videoController;

  static PlPlayerController? _instance;

  PlayerStatus playerStatus = .paused;

  final Rx<DataStatus> dataStatus = Rx(.none);

  Duration? seekToPos;
  bool hasToasted = false;
  final RxBool isSeeking = false.obs;

  final RxInt position = RxInt(0);
  final RxInt seekPosition = RxInt(0);
  final _seekDisplay = SeekDisplay();
  int get progress => isSeeking.value && hoverDx == null
      ? seekPosition.value
      : _seekDisplay.target.value?.inSeconds ?? position.value;

  int get positionInMilliseconds =>
      videoPlayerController?.state.position.inMilliseconds ?? 0;

  final RxInt buffered = RxInt(0);

  final RxInt duration = RxInt(0);

  int durationInMilliseconds = 0;

  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
  }

  int _playerCount = 0;

  double? _longPressRestoreSpeed;
  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;
  late final RxDouble _longPressSpeed = Pref.longPressSpeedDefault.obs;

  final RxDouble volume = RxDouble(
    PlatformUtils.isDesktop ? Pref.desktopVolume : 1.0,
  );
  final setSystemBrightness = Pref.setSystemBrightness;

  final RxDouble brightness = (-1.0).obs;

  final RxBool showControls = false.obs;

  final RxBool showBrightnessStatus = false.obs;

  final RxBool longPressStatus = false.obs;

  final RxBool controlsLock = false.obs;

  final RxBool isFullScreen = false.obs;
  bool isLive = false;

  bool _isVertical = false;

  final Rx<VideoFitType> videoFit = Rx(.contain);

  late final RxBool continuePlayInBackground =
      Pref.continuePlayInBackground.obs;

  bool _autoPlay = false;

  // 记录历史记录
  int? _aid;
  String? _bvid;
  int? cid;
  int? _epid;
  int? _seasonId;
  int? _pgcType;
  VideoType _videoType = VideoType.ugc;
  int _heartDuration = 0;
  int? width;
  int? height;

  late final tryLook = !Accounts.get(AccountType.video).isLogin && Pref.p1080;

  late DataSource dataSource;

  Timer? _timer;
  StreamSubscription? _subForSeek;

  Box setting = GStorage.setting;

  // final Durations durations;

  String get bvid => _bvid!;

  /// 视频播放速度
  double get playbackSpeed => _playbackSpeed.value;

  // 长按倍速
  double get longPressSpeed => _longPressSpeed.value;

  /// [videoPlayerController] instance of Player
  PlatformPlayer? get videoPlayerController => _videoPlayerController;

  /// [videoController] instance of Player
  VideoController? get videoController => _videoController;

  bool isMuted = false;

  /// 听视频
  late final RxBool onlyPlayAudio = false.obs;

  /// 镜像
  late final RxBool flipX = false.obs;

  late final RxBool flipY = false.obs;

  Future<void> toggleVideoMirror(bool horizontal) => _enqueuePlayer(() async {
    final x = horizontal ? !flipX.value : flipX.value;
    final y = horizontal ? flipY.value : !flipY.value;
    try {
      if (_videoPlayerController case final OfficialPlayer player) {
        await player.setMirror(x, y);
      }
      flipX.value = x;
      flipY.value = y;
    } catch (error) {
      SmartDialog.showToast('画面翻转失败：${OfficialPlayer.failureCode(error)}');
    }
  });

  final RxBool isBuffering = true.obs;

  /// 全屏方向
  // ignore: unnecessary_getters_setters
  bool get isVertical => _isVertical;

  set isVertical(bool value) {
    _isVertical = value;
  }

  /// 弹幕开关
  late final RxBool enableShowDanmaku = Pref.enableShowDanmaku.obs;
  late final RxBool enableShowLiveDanmaku = Pref.enableShowLiveDanmaku.obs;
  RxBool get enableShowDanmakuAdaptive =>
      isLive ? enableShowLiveDanmaku : enableShowDanmaku;

  late final bool autoPiP = Pref.autoPiP;
  bool get isPipMode =>
      (Platform.isAndroid && AndroidHelper.isPipMode) ||
      (PlatformUtils.isDesktop && isDesktopPip);
  late bool isDesktopPip = false;
  late nativeapi.Rectangle _lastWindowBounds;
  static nativeapi.Rectangle? _lastPipBounds;

  nativeapi.Rectangle _adjustPipBounds(
    nativeapi.Rectangle lastRect,
    nativeapi.Size size,
    double aspectRatio,
  ) {
    final lastSize = lastRect.size;
    final lastOrientation = lastSize.orientation;
    final orientation = size.orientation;

    if (lastOrientation != orientation) {
      final double width, height;
      switch (orientation) {
        case .portrait:
          if (lastSize.width > size.height) {
            height = min(lastSize.width, _lastWindowBounds.size.height);
            width = height * aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
        case .landscape:
          if (lastSize.height > size.width) {
            width = lastSize.height;
            height = width / aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
      }

      return _lastPipBounds = nativeapi.Rectangle(
        x: lastRect.x,
        y: lastRect.y,
        width: width,
        height: height,
      );
    }
    return _lastPipBounds = nativeapi.Rectangle(
      x: lastRect.x,
      y: lastRect.y,
      width: lastSize.width,
      height: lastSize.width / aspectRatio,
    );
  }

  bool updatePipBounds(Window window) {
    if (isDesktopPip) {
      _lastPipBounds = window.bounds;
      return true;
    }
    return false;
  }

  late final showWindowTitleBar = Pref.showWindowTitleBar;
  late final RxBool isAlwaysOnTop = false.obs;
  void setAlwaysOnTop(bool value, {Window? window}) {
    window ??= WindowController.instance.window;
    if (window == null) return;

    isAlwaysOnTop.value = value;
    window.isAlwaysOnTop = value;
  }

  void exitDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    isDesktopPip = false;
    if (showWindowTitleBar) window.titleBarStyle = .normal;
    window
      ..minimumSize = DeviceUtils.desktopMinSize
      ..bounds = _lastWindowBounds
      ..aspectRatio = 0;
    setAlwaysOnTop(false, window: window);
  }

  void enterDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    if (isFullScreen.value) return;

    isDesktopPip = true;

    _lastWindowBounds = window.bounds;

    if (showWindowTitleBar) window.titleBarStyle = .hidden;

    const shortSide = 280.0;
    const minShortSide = 160.0;
    final nativeapi.Size size;
    final nativeapi.Size minimumSize;
    final state = videoPlayerController!.state;
    int width = state.width;
    int height = state.height;
    if (width == 0) width = this.width ?? 16;
    if (height == 0) height = this.height ?? 9;
    final aspectRatio = width / height;
    if (height > width) {
      size = nativeapi.Size(width: shortSide, height: shortSide / aspectRatio);
      minimumSize = nativeapi.Size(
        width: minShortSide,
        height: minShortSide / aspectRatio,
      );
    } else {
      size = nativeapi.Size(width: shortSide * aspectRatio, height: shortSide);
      minimumSize = nativeapi.Size(
        width: minShortSide * aspectRatio,
        height: minShortSide,
      );
    }

    window.minimumSize = minimumSize;
    setAlwaysOnTop(true, window: window);
    if (_lastPipBounds != null) {
      window.bounds = _adjustPipBounds(_lastPipBounds!, size, aspectRatio);
    } else {
      window.contentSize = size;
    }
    window.aspectRatio = aspectRatio;
  }

  void toggleDesktopPip() {
    if (isDesktopPip) {
      exitDesktopPip();
    } else {
      enterDesktopPip();
    }
  }

  late bool _isAutoEnterPip = false;
  bool get isAutoEnterPip => _isAutoEnterPip;

  static bool get _isCurrVideoPage {
    final routing = Get.routing;
    if (routing.route is! GetPageRoute) {
      return false;
    }
    return _isVideoPage(routing.current);
  }

  static bool _isVideoPage(String routeName) {
    return routeName == '/videoV' || routeName == '/liveRoom';
  }

  void enterPip({bool autoEnter = false}) {
    if (videoPlayerController case PlatformPlayer(:final state)) {
      if (Platform.isIOS) {
        if (videoController?.id.value case final textureId?) {
          IOSPipHelper.enter(
            textureId,
            width: state.width == 0 ? width : state.width,
            height: state.height == 0 ? height : state.height,
            autoEnter: autoEnter,
            state: _iosPipState(state),
          );
        }
        return;
      }
      PageUtils.enterPip(
        autoEnter: autoEnter,
        width: state.width == 0 ? width : state.width,
        height: state.height == 0 ? height : state.height,
        isLive: isLive,
        isPlaying: playerStatus.isPlaying,
      );
    }
  }

  void _disableAutoEnterPip() {
    if (_isAutoEnterPip) {
      if (Platform.isIOS) {
        IOSPipHelper.disableAutoEnter();
      } else {
        PiliAndroidHelper.disableAutoEnterPip();
      }
    }
  }

  Map<String, Object> _iosPipState(PlayerState state, [Duration? position]) {
    return {
      'isPlaying': playerStatus.isPlaying,
      'isBuffering': isBuffering.value,
      'isLive': isLive,
      'position': (position ?? state.position).inMilliseconds,
      'duration': durationInMilliseconds,
      'speed': state.rate,
    };
  }

  void _updateIOSPip([Duration? position]) {
    if (Platform.isIOS && IOSPipHelper.needsUpdate) {
      if (_videoPlayerController case final player?) {
        IOSPipHelper.update(_iosPipState(player.state, position));
      }
    }
  }

  // 弹幕相关配置
  late final enableTapDm = PlatformUtils.isMobile && Pref.enableTapDm;
  late RuleFilter filters = Pref.danmakuFilterRule;
  // 关联弹幕控制器
  DanmakuController<DanmakuExtra>? danmakuController;
  bool showDanmaku = true;
  Set<int> dmState = <int>{};
  late final mergeDanmaku = Pref.mergeDanmaku;
  late final String midHash = getCrc32(
    ascii.encode(Accounts.main.mid.toString()),
    0,
  ).toRadixString(16);
  late final RxDouble danmakuOpacity = Pref.danmakuOpacity.obs;

  late List<double> speedList = Pref.speedList;
  late bool enableAutoLongPressSpeed = Pref.enableAutoLongPressSpeed;
  late final showControlDuration = Pref.enableLongShowControl
      ? const Duration(seconds: 30)
      : const Duration(seconds: 3);
  // 字幕
  late double subtitleFontScale = Pref.subtitleFontScale;
  late double subtitleFontScaleFS = Pref.subtitleFontScaleFS;
  late int subtitlePaddingH = Pref.subtitlePaddingH;
  int? tmpSubtitlePaddingB;
  late int subtitlePaddingB = Pref.subtitlePaddingB;
  late double subtitleBgOpacity = Pref.subtitleBgOpacity;
  final bool showVipDanmaku = Pref.showVipDanmaku; // loop unswitching
  late double subtitleStrokeWidth = Pref.subtitleStrokeWidth;
  late int subtitleFontWeight = Pref.subtitleFontWeight;

  // settings
  late final showFSActionItem = Pref.showFSActionItem;
  late final enableShrinkVideoSize = Pref.enableShrinkVideoSize;
  late final darkVideoPage = Pref.darkVideoPage;
  late final enableSlideVolumeBrightness = Pref.enableSlideVolumeBrightness;
  late final enableSlideFS = Pref.enableSlideFS;
  late final enableScrollVolume = Pref.enableScrollVolume;
  late final enableDragSubtitle = Pref.enableDragSubtitle;
  late final fastForBackwardInSeconds = Pref.fastForBackwardDuration;
  late final fastForBackwardDuration = Duration(
    seconds: fastForBackwardInSeconds,
  );

  late final horizontalSeasonPanel = Pref.horizontalSeasonPanel;
  late final preInitPlayer = Pref.preInitPlayer;
  late final showRelatedVideo = Pref.showRelatedVideo;
  late final showVideoReply = Pref.showVideoReply;
  late final showBangumiReply = Pref.showBangumiReply;
  late final reverseFromFirst = Pref.reverseFromFirst;
  late final horizontalPreview = Pref.horizontalPreview;
  late final showDmChart = Pref.showDmChart;
  late final showViewPoints = Pref.showViewPoints;
  late final showFsScreenshotBtn = Pref.showFsScreenshotBtn;
  late final showFsLockBtn = Pref.showFsLockBtn;
  late final keyboardControl = Pref.keyboardControl;
  late final uiScale = Pref.uiScale;

  late final bool autoEnterFullScreen = Pref.autoEnterFullScreen;
  late final bool autoExitFullscreen = Pref.autoExitFullscreen;
  late final bool autoPlayEnable = Pref.autoPlayEnable;
  late final bool enableVerticalExpand = Pref.enableVerticalExpand;
  late final bool pipNoDanmaku = Pref.pipNoDanmaku;

  late final bool tempPlayerConf = Pref.tempPlayerConf;

  late int? cacheVideoQa = PlatformUtils.isMobile || Platform.isLinux
      ? null
      : Pref.defaultVideoQa;
  late int cacheAudioQa = Pref.defaultAudioQa;
  late bool cacheAutomaticVideo = Pref.officialAutoVideo;
  bool enableHeart = true;
  late final String? hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;

  late final progressType = Pref.btmProgressBehavior;
  late final enableQuickDouble = Pref.enableQuickDouble;
  late final fullScreenGestureReverse = Pref.fullScreenGestureReverse;

  late final isRelative = Pref.useRelativeSlide;
  late final offset = isRelative
      ? Pref.sliderDuration / 100
      : Pref.sliderDuration * 1000;

  num get sliderScale => isRelative ? durationInMilliseconds * offset : offset;

  // 播放顺序相关
  late PlayRepeat playRepeat = Pref.playRepeat;

  TextStyle get subTitleStyle => TextStyle(
    height: 1.5,
    fontSize:
        16 * (isFullScreen.value ? subtitleFontScaleFS : subtitleFontScale),
    letterSpacing: 0.1,
    wordSpacing: 0.1,
    color: Colors.white,
    fontWeight: FontWeight.values[subtitleFontWeight],
    backgroundColor: subtitleBgOpacity == 0
        ? null
        : Colors.black.withValues(alpha: subtitleBgOpacity),
  );

  late final Rx<SubtitleViewConfiguration> subtitleConfig = getSubConfig.obs;

  SubtitleViewConfiguration get getSubConfig {
    final subTitleStyle = this.subTitleStyle;
    return SubtitleViewConfiguration(
      style: subTitleStyle,
      strokeStyle: subtitleBgOpacity == 0
          ? subTitleStyle.copyWith(
              color: null,
              background: null,
              backgroundColor: null,
              foreground: Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = subtitleStrokeWidth,
            )
          : null,
      padding: EdgeInsets.only(
        left: subtitlePaddingH.toDouble(),
        right: subtitlePaddingH.toDouble(),
        bottom: subtitlePaddingB.toDouble(),
      ),
      textScaleFactor: 1,
    );
  }

  void updateSubtitleStyle() {
    subtitleConfig.value = getSubConfig;
  }

  void onUpdatePadding(EdgeInsets padding) {
    tmpSubtitlePaddingB = null;
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    updateSubtitleStyle();
    putSubtitleSettings();
  }

  static PlPlayerController? get instance => _instance;

  static bool instanceExists() {
    return _instance != null;
  }

  static void setPlayCallBack(
    PlayCallback? playCallBack, {
    PlayOwner? playOwner,
  }) {
    _playCallBack = playCallBack;
    _playOwner = playOwner;
  }

  static PlayOwner? _playOwner;
  static PlayOwner? get playOwner => _playOwner;
  static PlayCallback? _playCallBack;

  static Future<void>? playIfExists() {
    return _playCallBack?.call();
  }

  // try to get PlayerStatus
  static PlayerStatus? getPlayerStatusIfExists() {
    return _instance?.playerStatus;
  }

  static Future<void>? pauseIfExists({
    bool notify = true,
    bool isInterrupt = false,
  }) {
    if (_instance?.playerStatus.isPlaying ?? false) {
      return _instance?.pause(notify: notify, isInterrupt: isInterrupt);
    }
    return null;
  }

  static Future<void>? seekToIfExists(
    Duration position, {
    bool isSeek = true,
  }) {
    return _instance?.seekTo(position, isSeek: isSeek);
  }

  static double? getVolumeIfExists() {
    return _instance?.volume.value;
  }

  static Future<void>? setVolumeIfExists(
    double volumeNew, {
    bool showIndicator = true,
  }) {
    return _instance?.setVolume(volumeNew, showIndicator: showIndicator);
  }

  Box video = GStorage.video;

  bool visible = true;

  DeviceOrientation? _orientation;
  late final checkIsAutoRotate = Platform.isAndroid && mode != .gravity;
  StreamSubscription<OrientationParams>? _orientationListener;

  void _stopOrientationListener() {
    _orientationListener?.cancel();
    _orientationListener = null;
  }

  void _onOrientationChanged(OrientationParams param) {
    _orientation = param.orientation;
    if (Platform.isIOS && !visible) return;
    if (controlsLock.value) return;
    final orientation = param.orientation;
    final isFullScreen = this.isFullScreen.value;
    if (checkIsAutoRotate &&
        param.isAutoRotate != true &&
        (!isFullScreen ||
            _isVertical ||
            orientation == .portraitUp ||
            orientation == .portraitDown)) {
      return;
    }
    switch (orientation) {
      case .portraitUp:
        if (!horizontalScreen && !_isVertical && isFullScreen) {
          if (!isManualFS) {
            triggerFullScreen(status: false, orientation: orientation);
          }
        } else {
          portraitUpMode();
        }
      case .portraitDown:
        if (!horizontalScreen) return;
        portraitDownMode();
      case .landscapeLeft:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeLeftMode();
        }
      case .landscapeRight:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeRightMode();
        }
    }
  }

  // 添加一个私有构造函数
  PlPlayerController._() {
    if (PlatformUtils.isMobile && !DeviceUtils.isChromeOS) {
      _orientationListener = NativeDeviceOrientationPlatform.instance
          .onOrientationChanged(
            checkIsAutoRotate: checkIsAutoRotate,
            angleDegrees: Platform.isAndroid ? Pref.angleDegrees : null,
          )
          .listen(_onOrientationChanged);
    }

    if (!Accounts.heartbeat.isLogin || Pref.historyPause) {
      enableHeart = false;
    }

    if (Platform.isAndroid && autoPiP) {
      if (DeviceUtils.sdkInt < 31) {
        final func = Runnable.implement($Runnable(run: _onUserLeaveHint));
        AndroidHelper$ToDart.onUserLeaveHint = func;
        func.release();
      } else {
        _isAutoEnterPip = true;
      }
    } else if (Platform.isIOS && autoPiP && IOSPipHelper.isAvailable) {
      _isAutoEnterPip = true;
    }
  }

  void _onUserLeaveHint() {
    if (playerStatus.isPlaying && _isCurrVideoPage) {
      enterPip();
    }
  }

  // 获取实例 传参
  static PlPlayerController getInstance({bool isLive = false}) {
    // 如果实例尚未创建，则创建一个新实例
    return (_instance ??= PlPlayerController._())
      ..isLive = isLive
      .._playerCount += 1;
  }

  bool _processing = false;
  bool get processing => _processing;

  // offline
  bool get isFileSource => dataSource is FileSource;

  // 初始化资源
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    // 初始化播放位置
    Duration? seekTo,
    // 初始化播放速度
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    // 方向
    bool? isVertical,
    // 记录历史记录
    int? aid,
    String? bvid,
    int? cid,
    int? epid,
    int? seasonId,
    int? pgcType,
    VideoType? videoType,
    VoidCallback? onInit,
    VoidCallback? onFirstVideoFrame,
    VoidCallback? onRetainedVideoPreview,
    String? frameKey,
    String? windowKey,
    Volume? volume,
    bool autoFullScreenFlag = false,
    int? rotate,
  }) {
    final revision = ++_sourceRevision;
    _cancelSubForSeek();
    _seekDisplay.reset();
    if (_playerCount == 0) return Future.value();
    _processing = true;
    // Invalidate focus resume now; never wait for the focus queue from this queue.
    unawaited(audioSessionHandler?.release(this));
    final stopping = _cancelPreparingOfficial();
    return _enqueuePlayer(() async {
      if (!_currentSource(revision)) return;
      try {
        await stopping;
        if (!_currentSource(revision)) return;
        if (stopping != null) backendRevision.value++;
        this.isLive = isLive;
        _videoType = videoType ?? VideoType.ugc;
        this.width = width;
        this.height = height;
        this.dataSource = dataSource;
        _sourceVolume = volume;
        _autoPlay = autoplay;
        // 初始化数据加载状态
        dataStatus.value = DataStatus.loading;
        // 初始化全屏方向
        _isVertical = isVertical ?? false;
        _aid = aid;
        _bvid = bvid;
        this.cid = cid;
        _epid = epid;
        _seasonId = seasonId;
        _pgcType = pgcType;

        if (showSeekPreview) {
          _clearPreview();
        }
        cancelLongPressTimer();
        if (_videoPlayerController != null &&
            _videoPlayerController!.state.playing) {
          await _videoPlayerController!.pause();
        }

        if (!_currentSource(revision)) return;
        // 配置Player 音轨、字幕等等
        await _createVideoController(
          dataSource,
          seekTo,
          volume,
          rotate: rotate,
          onFirstVideoFrame: onFirstVideoFrame,
          onRetainedVideoPreview: onRetainedVideoPreview,
          frameKey: frameKey,
          windowKey: windowKey,
        );

        if (_playerCount == 0) {
          _removeListeners();
          final player = _videoPlayerController;
          if (player != null) await _disposeBackend(player);
          _videoPlayerController = null;
          _videoController = null;
          return;
        }

        if (!_currentSource(revision)) return;
        updateDuration(duration ?? _videoPlayerController!.state.duration);
        position.value = buffered.value = seekTo?.inSeconds ?? 0;

        dataStatus.value = .loaded;

        if (autoFullScreenFlag && autoEnterFullScreen) {
          triggerFullScreen(status: true);
        }

        await _initializePlayer(revision);
        if (_currentSource(revision)) onInit?.call();
      } catch (err, stackTrace) {
        if (_currentSource(revision)) dataStatus.value = DataStatus.error;
        if (kDebugMode) {
          debugPrint(stackTrace.toString());
          debugPrint('plPlayer err:  $err');
        }
      } finally {
        if (_currentSource(revision)) _processing = false;
      }
    });
  }

  String? shadersDirPath;
  Future<String> get copyShadersToExternalDirectory async {
    if (shadersDirPath != null) {
      return shadersDirPath!;
    }

    return shadersDirPath = await AssetUtils.getOrCopy(
      'assets/shaders',
      Assets.mpvAnime4KShaders.followedBy(Assets.mpvAnime4KShadersLite),
      path.join(appSupportDirPath, 'anime_shaders'),
    );
  }

  late final isAnim = _pgcType == 1 || _pgcType == 4;
  late final Rx<SuperResolutionType> superResolutionType =
      (isAnim ? Pref.superResolutionType : SuperResolutionType.disable).obs;
  Future<void> setShader([SuperResolutionType? type, NativePlayer? pp]) async {
    if (type == null) {
      type = superResolutionType.value;
    } else {
      superResolutionType.value = type;
      if (isAnim && !tempPlayerConf) {
        setting.put(SettingBoxKey.superResolutionType, type.index);
      }
    }
    if (pp == null && _videoPlayerController is OfficialPlayer) {
      if (type == SuperResolutionType.disable) return;
      pp = await _fallbackToMpv('超分辨率') as NativePlayer;
    }
    pp ??= _videoPlayerController! as NativePlayer;
    switch (type) {
      case SuperResolutionType.disable:
        return pp.command(const ['change-list', 'glsl-shaders', 'clr', '']);
      case SuperResolutionType.efficiency:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShadersLite,
          ),
        ]);
      case SuperResolutionType.quality:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShaders,
          ),
        ]);
    }
  }

  Future<void> warmUpOfficialRuntime() {
    if (!Platform.isAndroid ||
        !Pref.officialAudioBackend ||
        _forceMpv ||
        enableAudioNormalization ||
        superResolutionType.value != SuperResolutionType.disable ||
        Pref.playerVolume > 100) {
      return Future.value();
    }
    return _enqueuePlayer(() async {
      if (_playerCount == 0 ||
          _videoPlayerController != null ||
          _warmedOfficial != null) {
        return;
      }
      OfficialPlayer? candidate;
      try {
        await _pendingOfficialDisposal;
        await _backendDisposal;
        if (_playerCount == 0) return;
        final player = candidate = await OfficialPlayer.create(
          (reason) => _fallbackToMpv(reason, expected: candidate),
        );
        await player.warmUp();
        await player.setVolume(Pref.playerVolume);
        if (_playerCount == 0) {
          await _disposeBackend(player);
          return;
        }
        _warmedOfficial = player;
      } catch (error) {
        if (candidate != null) await _disposeBackend(candidate);
        if (kDebugMode) {
          debugPrint(
            'Official warm-up skipped: ${OfficialPlayer.failureCode(error)}',
          );
        }
      }
    });
  }

  Future<PlatformPlayer> _initPlayer() async {
    final revision = _sourceRevision;
    assert(_videoPlayerController == null);
    await _pendingOfficialDisposal;
    await _backendDisposal;
    if (_playerCount == 0) {
      throw StateError('Player closed before initialization');
    }
    await OfficialPlayer.waitForDisposal();
    if (_playerCount == 0) {
      throw StateError('Player closed before initialization');
    }
    if (Platform.isAndroid && Pref.officialAudioBackend && !_forceMpv) {
      if (enableAudioNormalization ||
          superResolutionType.value != SuperResolutionType.disable ||
          Pref.playerVolume > 100) {
        _officialFallbackReason = '当前均衡、超分辨率或放大设置需要 mpv';
        _forceMpv = true;
      } else {
        OfficialPlayer? candidate = _warmedOfficial;
        _warmedOfficial = null;
        try {
          if (candidate != null && candidate.processDead) {
            await _disposeBackend(candidate);
            candidate = null;
          }
          final player = candidate ??= await OfficialPlayer.create(
            (reason) => _fallbackToMpv(reason, expected: candidate),
          );
          await player.setVolume(Pref.playerVolume);
          _startListeners(player);
          return player;
        } catch (error) {
          if (candidate != null) await _disposeBackend(candidate);
          if (!_currentSource(revision)) rethrow;
          if (OfficialPlayer.isProcessFailure(error) &&
              _claimOfficialCrashRetry(revision)) {
            return _initPlayer();
          }
          _officialFallbackReason =
              '官方运行时不可用：${OfficialPlayer.failureCode(error)}';
          _forceMpv = true;
          SmartDialog.showToast('官方内核不可用，使用 mpv');
        }
      }
    }
    final unusedWarmUp = _warmedOfficial;
    _warmedOfficial = null;
    if (unusedWarmUp != null) await _disposeBackend(unusedWarmUp);
    if (_playerCount == 0) {
      throw StateError('Player closed before initialization');
    }
    final opt = {
      'video-sync': Pref.videoSync,
      if (Platform.isAndroid) 'ao': Pref.audioOutput,
      'volume':
          (PlatformUtils.isMobile ? Pref.playerVolume : volume.value * 100)
              .toString(),
    };
    final autosync = Pref.autosync;
    if (autosync != '0') {
      opt['autosync'] = autosync;
    }

    await OfficialPlayer.waitForDisposal();
    if (_playerCount == 0) {
      throw StateError('Player closed before initialization');
    }
    final player = await Player.create(
      configuration: PlayerConfiguration(
        logLevel: kDebugMode ? .warn : .error,
        options: opt,
      ),
    );

    assert(_videoController == null);

    try {
      _videoController = await VideoController.create(
        player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: hwdec != null,
          androidAttachSurfaceAfterVideoParameters: false,
          hwdec: hwdec,
        ),
      );
    } catch (_) {
      await _disposeBackend(player);
      rethrow;
    }

    if (Platform.isAndroid) {
      // Avoid sizing the surface using mpv's idle window between media loads.
      player.setProperty('force-window', 'no');
    }

    player.setMediaHeader(userAgent: BrowserUa.pc, referer: HttpString.baseUrl);

    _startListeners(player);

    return player;
  }

  late final buffer = Pref.initBuffer(_playbackSpeed.value);
  late final liveBuffer = Pref.initLiveBuffer();

  // 配置播放器
  Future<void> _createVideoController(
    DataSource dataSource,
    Duration? seekTo,
    Volume? volume, {
    int? rotate,
    VoidCallback? onFirstVideoFrame,
    VoidCallback? onRetainedVideoPreview,
    String? frameKey,
    String? windowKey,
  }) async {
    final revision = _sourceRevision;
    isBuffering.value = false;
    _heartDuration = 0;
    danmakuController?.clear();

    var player = _videoPlayerController;

    if (player == null) {
      player = await _initPlayer();
      if (!_currentSource(revision)) {
        _removeListeners();
        await _disposeBackend(player);
        player = null;
        _videoController = null;
        return;
      }
      _videoPlayerController = player;
      backendRevision.value++;
      if (player is NativePlayer &&
          isAnim &&
          superResolutionType.value != .disable) {
        await setShader();
      }
    }

    if (player is OfficialPlayer) {
      try {
        await player.openSource(
          dataSource,
          waitForPlaybackOutput: _autoPlay,
          preferPreloadOwner:
              windowKey != null &&
              !isLive &&
              !onlyPlayAudio.value &&
              !VideoHttp.preloadQueue.hasReturnCandidates,
          frameKey: frameKey,
          windowKey: windowKey,
          onFirstVideoFrame: () {
            if (_currentSource(revision) &&
                identical(_videoPlayerController, player)) {
              onFirstVideoFrame?.call();
            }
          },
          onRetainedVideoPreview: () {
            if (_currentSource(revision) &&
                identical(_videoPlayerController, player)) {
              onRetainedVideoPreview?.call();
            }
          },
          position: seekTo,
          audioOnly: onlyPlayAudio.value,
          isLive: isLive,
          flipX: flipX.value,
          flipY: flipY.value,
          loudnessMode: Pref.officialLoudnessMode,
          loudnessValues: volume?.officialValues,
          loudnessScenes: volume?.multiSceneArgs,
          userAgent: BrowserUa.pc,
          referer: HttpString.baseUrl,
        );
        if (_currentSource(revision) &&
            identical(_videoPlayerController, player) &&
            player.initialSeekTimedOut) {
          SmartDialog.showToast('起播定位超时，将从实际到达的位置播放，可重新拖动');
        }
      } catch (error) {
        if (!_currentSource(revision) ||
            !identical(_videoPlayerController, player)) {
          return;
        }
        if (OfficialPlayer.isResourceFailure(error)) rethrow;
        if ((player.processDead || OfficialPlayer.isProcessFailure(error)) &&
            _claimOfficialCrashRetry(revision)) {
          await _reopenAfterCrash(
            player,
            revision,
            seekTo,
            onFirstVideoFrame: onFirstVideoFrame,
            frameKey: frameKey,
            windowKey: windowKey,
          );
        } else {
          await _switchToMpv(
            '官方开片失败：${OfficialPlayer.failureCode(error)}',
            resumePosition: seekTo,
          );
        }
      }
      return;
    }

    final Map<String, String> extras = {
      if (dataSource is FileSource)
        'cache': 'no'
      else if (isLive)
        ...liveBuffer
      else
        ...buffer,
      'video-rotate': ?rotate?.toString(),
    };

    String video = dataSource.videoSource;
    if (dataSource.audioSource case final audio? when (audio.isNotEmpty)) {
      if (onlyPlayAudio.value) {
        video = audio;
      } else {
        // dely_open need provide length
        video =
            ('edl://'
            '!no_chapters;'
            // '!delay_open,media_type=video;'
            '%${isFileSource ? utf8.encode(video).length : video.length}%$video;'
            '!new_stream;!no_chapters;'
            // '!delay_open,media_type=audio;'
            '%${isFileSource ? utf8.encode(audio).length : audio.length}%$audio');
      }
      audioFilterExtras(volume, map: extras);
    }

    assert(!isLive || seekTo == null);
    await player.open(
      Media(
        video,
        start: seekTo,
        extras: extras.isEmpty ? null : extras,
      ),
      play: false,
    );
  }

  bool _claimOfficialCrashRetry(int revision) {
    if (!_currentSource(revision) ||
        _officialCrashRecoveryRevision == revision) {
      return false;
    }
    _officialCrashRecoveryRevision = revision;
    return true;
  }

  // Called inside the player queue; recursive open shares the same retry budget.
  Future<void> _reopenAfterCrash(
    OfficialPlayer previous,
    int revision,
    Duration? position, {
    bool resumePlayback = false,
    VoidCallback? onFirstVideoFrame,
    String? frameKey,
    String? windowKey,
  }) async {
    final speed = previous.state.rate;
    final volume = previous.state.volume;
    final playing = previous.state.playing;
    _removeListeners();
    await _disposeBackend(previous);
    if (!identical(previous, _videoPlayerController)) return;
    _videoPlayerController = null;
    _videoController = null;
    if (!_currentSource(revision)) return;
    await _createVideoController(
      dataSource,
      isLive ? null : position,
      _sourceVolume,
      onFirstVideoFrame: onFirstVideoFrame,
      frameKey: frameKey ?? previous.frameKey,
      windowKey: windowKey ?? previous.windowKey,
    );
    if (!_currentSource(revision)) return;
    var next = _videoPlayerController!;
    try {
      await next.setRate(speed);
      if (!_currentSource(revision)) return;
      await next.setVolume(volume);
      await setAudioDucked(audioSessionHandler?.isDucked(this) ?? false);
      if (!_currentSource(revision)) return;
      if (resumePlayback &&
          (audioSessionHandler?.wantsPlayback(this) ?? playing)) {
        await next.play();
      }
      if (next is OfficialPlayer && next.processDead) {
        throw PlatformException(code: 'native_process_died');
      }
    } catch (error) {
      if (!_currentSource(revision) ||
          !identical(next, _videoPlayerController)) {
        return;
      }
      if (next is! OfficialPlayer ||
          (!next.processDead && !OfficialPlayer.isProcessFailure(error))) {
        rethrow;
      }
      next = await _switchToMpv('官方内核再次退出', resumePosition: position);
      if (!_currentSource(revision)) return;
      await next.setRate(speed);
      await next.setVolume(volume);
      await setAudioDucked(audioSessionHandler?.isDucked(this) ?? false);
      if (resumePlayback &&
          (audioSessionHandler?.wantsPlayback(this) ?? playing)) {
        await next.play();
      }
    }
    if (_currentSource(revision) && resumePlayback) {
      dataStatus.value = DataStatus.loaded;
    }
  }

  Future<void> _recoverOfficialCrash(OfficialPlayer expected) {
    if (_officialCrashRecovery != null) return _officialCrashRecovery!;
    final revision = _sourceRevision;
    return _officialCrashRecovery = _enqueuePlayer<void>(() async {
      if (!_currentSource(revision) ||
          !identical(expected, _videoPlayerController)) {
        return;
      }
      if (!_claimOfficialCrashRetry(revision)) {
        await _switchToMpv('官方内核再次退出');
        return;
      }
      dataStatus.value = DataStatus.loading;
      await _reopenAfterCrash(
        expected,
        revision,
        expected.state.position,
        resumePlayback: true,
      );
    }).whenComplete(() => _officialCrashRecovery = null);
  }

  Future<PlatformPlayer> _fallbackToMpv(
    String reason, {
    OfficialPlayer? expected,
  }) {
    if (_playerCount == 0 ||
        (expected != null && !identical(expected, _videoPlayerController))) {
      return Future.error(StateError('Obsolete player fallback'));
    }
    final revision = _sourceRevision;
    return _fallback ??= _enqueuePlayer(() async {
      if (!_currentSource(revision)) {
        throw StateError('Obsolete player fallback');
      }
      if (expected != null && !identical(expected, _videoPlayerController)) {
        final current = _videoPlayerController;
        if (current is NativePlayer) return current;
        throw StateError('Obsolete player fallback');
      }
      return _switchToMpv(reason);
    }).whenComplete(() => _fallback = null);
  }

  Future<void> restoreOfficialPlayer({
    bool newForegroundSession = false,
    bool retryResource = false,
  }) {
    if (_officialRecovery != null) return _officialRecovery!;
    // A later visit may recover again; repeated failures within one visit must stop.
    if (newForegroundSession) _officialRecoveryRevision = -1;
    final previous = _videoPlayerController;
    final revision = _sourceRevision;
    final retry =
        retryResource &&
        previous is OfficialPlayer &&
        previous.resourceUnavailable;
    if (!visible && previous is OfficialPlayer && previous.processReclaimed) {
      _officialRecoveryRevision = -1;
    }
    if (!_currentSource(revision) ||
        previous is! OfficialPlayer ||
        (!previous.processReclaimed && !retry) ||
        (!retry && _officialRecoveryRevision == revision)) {
      return Future.value();
    }
    return _officialRecovery =
        _enqueuePlayer<void>(() async {
              if (!_currentSource(revision) ||
                  !identical(previous, _videoPlayerController)) {
                return;
              }
              _officialRecoveryRevision = revision;
              dataStatus.value = DataStatus.loading;
              final position = previous.state.position;
              final speed = previous.state.rate;
              final volume = previous.state.volume;
              // Resource failure releases media, but its live host can reopen without replacing the window.
              if (previous.processDead) {
                _removeListeners();
                await _disposeBackend(previous);
                if (!identical(previous, _videoPlayerController)) return;
                _videoPlayerController = null;
                _videoController = null;
                if (!_currentSource(revision)) return;
              }
              await _createVideoController(
                dataSource,
                isLive ? null : position,
                _sourceVolume,
                frameKey: previous.frameKey,
                windowKey: previous.windowKey,
              );
              if (!_currentSource(revision)) return;
              final next = _videoPlayerController!;
              await next.setRate(speed);
              await next.setVolume(volume);
              await setAudioDucked(
                audioSessionHandler?.isDucked(this) ?? false,
              );
              if (!_currentSource(revision)) return;
              dataStatus.value = DataStatus.loaded;
              if (audioSessionHandler?.wantsPlayback(this) ?? false) {
                await next.play();
              }
            })
            .catchError((Object error, StackTrace stack) {
              if (_currentSource(revision)) {
                dataStatus.value = DataStatus.error;
                SmartDialog.showToast(
                  retry ? '重新取流失败，请重试' : '恢复播放器失败，请重新打开视频',
                );
              }
              if (retry && _currentSource(revision)) {
                return Future<void>.error(error, stack);
              }
            })
            .whenComplete(() => _officialRecovery = null);
  }

  Future<PlatformPlayer> _switchToMpv(
    String reason, {
    Duration? resumePosition,
  }) async {
    final revision = _sourceRevision;
    final previous = _videoPlayerController;
    if (previous is! OfficialPlayer) {
      if (previous != null) return previous;
      throw StateError('No active player to restore');
    }
    final position = resumePosition ?? previous.state.position;
    final speed = previous.state.rate;
    final volume = previous.state.volume;
    final playing = previous.state.playing;
    _removeListeners();
    // Never create mpv until native release or process death has been confirmed.
    await _disposeBackend(previous);
    if (!_currentSource(revision)) {
      if (identical(previous, _videoPlayerController)) {
        _videoPlayerController = null;
        _videoController = null;
      }
      throw StateError('Obsolete player fallback');
    }
    _videoPlayerController = null;
    _videoController = null;
    _forceMpv = true;
    _officialFallbackReason = reason;
    await _createVideoController(
      dataSource,
      isLive ? null : position,
      _sourceVolume,
    );
    if (!_currentSource(revision)) throw StateError('Obsolete player fallback');
    final next = _videoPlayerController!;
    await next.setRate(speed);
    await next.setVolume(volume);
    await setAudioDucked(audioSessionHandler?.isDucked(this) ?? false);
    if (!_currentSource(revision)) throw StateError('Obsolete player fallback');
    if (playing && (audioSessionHandler?.wantsPlayback(this) ?? true)) {
      await next.play();
    }
    SmartDialog.showToast('已回退 mpv：$reason');
    return next;
  }

  Future<void> refreshPlayer() {
    final revision = _sourceRevision;
    return _enqueuePlayer(() async {
      if (!_currentSource(revision) || dataSource is FileSource) return;
      if (_videoPlayerController case NativePlayer ctr
          when (ctr.current.isNotEmpty)) {
        var media = ctr.current.last;
        if (!isLive) media = media.copyWith(start: ctr.state.position);
        await ctr.open(media, play: false);
        if (_currentSource(revision)) unawaited(play());
      }
    });
  }

  // 开始播放
  Future<void> _initializePlayer(int revision) async {
    if (!_currentSource(revision)) return;
    if (_longPressRestoreSpeed case final speed?) {
      _playbackSpeed.value = speed;
      _longPressRestoreSpeed = null;
      longPressStatus.value = false;
    }
    // 设置倍速
    if (_videoPlayerController != null) {
      final speed = isLive ? 1.0 : playbackSpeed;
      if (_videoPlayerController!.state.rate != speed) {
        if (!await setPlaybackSpeed(speed) &&
            _currentSource(revision) &&
            _videoPlayerController != null) {
          _playbackSpeed.value = _videoPlayerController!.state.rate;
        }
      }
    }
    if (!_currentSource(revision)) return;
    _initVideoFit();

    // 自动播放
    if (_autoPlay) {
      playIfExists();
    }
  }

  List<StreamSubscription>? _subscriptions;
  final Set<ValueChanged<Duration>> _positionListeners = {};
  final Set<ValueChanged<PlayerStatus>> _statusListeners = {};

  Timer? _wakeLockTimer;

  void _startWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = Timer(
      const Duration(milliseconds: 500),
      _stopWakeLock,
    );
  }

  void _stopWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = null;
  }

  void _stopWakeLock() {
    WakelockPlus.disable();
    _updatePlaybackState(debugLabel: 'onVideoPaused');
  }

  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      isBuffering.value,
      isLive,
      position: position ?? _videoPlayerController!.state.position,
      speed: playbackSpeed,
      debugLabel: debugLabel,
    );
    _updateIOSPip(position);
  }

  /// 播放事件监听
  void _startListeners(PlatformPlayer player) {
    assert(_subscriptions == null);
    if (player is OfficialPlayer) {
      player.onPositionCheckpoint = VideoHttp.rememberPlaybackPosition;
    }
    final stream = player.stream;
    _subscriptions = [
      if (player is OfficialPlayer)
        player.rateUpdates.listen((rate) {
          if (!identical(player, _videoPlayerController) ||
              player.state.rate != rate ||
              rate == playbackSpeed) {
            return;
          }
          _updatePlaybackSpeed(rate);
        }),

      /// playing
      stream.playing.listen((bool playing) {
        if (playing) {
          playerStatus = .playing;
          _stopWakeLockTimer();
          _updatePlaybackState();
          WakelockPlus.enable();

          if (_isAutoEnterPip) {
            if (_isCurrVideoPage) {
              enterPip(autoEnter: true);
            } else {
              _disableAutoEnterPip();
            }
          }
        } else {
          playerStatus = .paused;
          _startWakeLockTimer();
          _disableAutoEnterPip();
          _updateIOSPip();
        }

        for (final element in _statusListeners) {
          element(playing ? .playing : .paused);
        }

        final seconds = videoPlayerController!.state.position.inSeconds;
        if (!playing) VideoHttp.persistPlayback(force: true);
        if (seconds != 0) {
          makeHeartBeat(seconds, type: .status);
        }
      }),

      ///completed
      stream.completed.listen((bool completed) {
        if (completed) {
          if (!_processing && identical(player, _videoPlayerController)) {
            if (dataSource case NetworkSource(:final officialPreloadToken)) {
              VideoHttp.rememberPlaybackPosition(
                officialPreloadToken,
                Duration.zero,
                completed: true,
              );
            }
          }
          unawaited(audioSessionHandler?.release(this));
          playerStatus = .completed;
          _startWakeLockTimer();

          for (final element in _statusListeners) {
            element(.completed);
          }

          makeHeartBeat(-1, type: .completed);
        }
      }),

      /// position
      stream.position.listen((Duration position) {
        if (!_processing && identical(player, _videoPlayerController)) {
          if (dataSource case NetworkSource(:final officialPreloadToken)) {
            VideoHttp.rememberPlaybackPosition(
              officialPreloadToken,
              position,
              completed: player.state.completed,
            );
          }
        }
        final posInSeconds = position.inSeconds;

        if (posInSeconds != this.position.value) {
          if (posInSeconds == 0 && playerStatus.isPlaying) {
            _updatePlaybackState(position: position);
          }

          this.position.value = posInSeconds;

          makeHeartBeat(posInSeconds);
        }

        for (final element in _positionListeners) {
          element(position);
        }
      }),
      stream.duration.listen((Duration duration) {
        updateDuration(duration);
        _updateIOSPip();
      }),
      stream.buffer.listen((Duration buffer) {
        buffered.value = buffer.inSeconds;
      }),
      stream.buffering.listen((bool buffering) {
        isBuffering.value = buffering;
        if (!playerStatus.isCompleted) {
          _stopWakeLockTimer();
          _updatePlaybackState();
        }
      }),
      if (kDebugMode)
        stream.log.listen(((PlayerLog log) {
          if (log.level == 'error' || log.level == 'fatal') {
            Utils.reportError(
              '${log.level}: ${log.prefix}: ${log.text}\n${player.state.playlist}',
              null,
            );
          } else {
            debugPrint(log.toString());
          }
        })),
      stream.error.listen((String event) {
        if (_playerCount == 0 || !identical(player, _videoPlayerController)) {
          return;
        }
        if (player is OfficialPlayer) {
          if (player.processReclaimed &&
              (!visible || _officialRecoveryRevision != _sourceRevision)) {
            if (visible) unawaited(restoreOfficialPlayer());
            return;
          }
          if (event == 'official:resource_unavailable') {
            dataStatus.value = DataStatus.error;
            SmartDialog.showToast('播放地址失效，重新取流失败，请重试');
            return;
          }
          final revision = _sourceRevision;
          unawaited(() async {
            try {
              if (player.processDead) {
                await _recoverOfficialCrash(player);
              } else {
                await _fallbackToMpv('官方播放进程异常', expected: player);
              }
            } catch (_) {
              if (!_currentSource(revision)) return;
              dataStatus.value = DataStatus.error;
              SmartDialog.showToast('未能安全切换播放器，请退出播放页后重试');
            }
          }());
          return;
        }
        if (dataSource is FileSource &&
            event.startsWith("Failed to open file")) {
          return;
        }
        if (isLive) {
          if (event.startsWith('tcp: ffurl_read returned ') ||
              event.startsWith("Failed to open https://") ||
              event.startsWith("Can not open external file https://")) {
            Timer(const Duration(milliseconds: 3000), refreshPlayer);
          }
          return;
        }
        if (event.startsWith("Failed to open https://") ||
            event.startsWith("Can not open external file https://") ||
            //tcp: ffurl_read returned 0xdfb9b0bb
            //tcp: ffurl_read returned 0xffffff99
            event.startsWith('tcp: ffurl_read returned ')) {
          EasyThrottle.throttle(
            'controllerStream.error.listen',
            const Duration(milliseconds: 10000),
            () => Timer(const Duration(milliseconds: 3000), () {
              // if (kDebugMode) {
              //   debugPrint("isBuffering.value: ${isBuffering.value}");
              // }
              // if (kDebugMode) {
              //   debugPrint("_buffered.value: ${_buffered.value}");
              // }
              if (isBuffering.value && buffered.value == 0) {
                SmartDialog.showToast(
                  '视频链接打开失败，重试中',
                  displayTime: const Duration(milliseconds: 500),
                );
                refreshPlayer();
              }
            }),
          );
        } else if (event.startsWith('Could not open codec')) {
          SmartDialog.showToast('无法加载解码器, $event，可能会切换至软解');
        } else if (!onlyPlayAudio.value) {
          if (event.startsWith("error running") ||
              event.startsWith("Failed to open .") ||
              event.startsWith("Cannot open") ||
              event.startsWith("Can not open")) {
            return;
          }
          if (!kDebugMode) {
            Utils.reportError('$event\n${player.state.playlist}');
          }
          // SmartDialog.showToast('视频加载错误, $event');
        }
      }),
    ];
  }

  /// 移除事件监听
  void _removeListeners() {
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
  }

  void _cancelSubForSeek() {
    if (_subForSeek != null) {
      _subForSeek!.cancel();
      _subForSeek = null;
    }
  }

  Future<void> seek(Duration position, {bool isSeek = false}) async {
    final player = _videoPlayerController;
    if (player == null) return;
    final sourceRevision = _sourceRevision;
    final request = player is OfficialPlayer
        ? _seekDisplay.begin(position)
        : null;
    try {
      if (isSeek && player is! OfficialPlayer) {
        await player.stream.buffer.first;
      }
      if (sourceRevision != _sourceRevision ||
          !identical(player, _videoPlayerController)) {
        return;
      }
      danmakuController?.clear();
      await player.seek(position);
      if (sourceRevision != _sourceRevision ||
          !identical(player, _videoPlayerController)) {
        return;
      }
      _updateIOSPip(position);
    } catch (e) {
      if (sourceRevision != _sourceRevision ||
          !identical(player, _videoPlayerController)) {
        return;
      }
      if (e is PlatformException && e.code == 'official_seek_timeout') {
        SmartDialog.showToast('跳转超时，已停在实际到达的位置，可重新拖动');
      } else if (e is PlatformException &&
          e.code == 'official_seek_result_unavailable') {
        SmartDialog.showToast('未收到跳转结果，请重新打开视频后再拖动');
      }
      if (kDebugMode) debugPrint('seek failed: $e');
    } finally {
      if (request != null) _seekDisplay.finish(request);
    }
  }

  /// 跳转至指定位置
  Future<void> seekTo(Duration position, {bool isSeek = true}) async {
    _cancelSubForSeek();
    if (_playerCount == 0) {
      return;
    }
    if (position < Duration.zero) {
      position = Duration.zero;
    }
    _heartDuration = position.inSeconds;

    if (duration.value != 0) {
      await seek(position, isSeek: isSeek);
    } else {
      final revision = _sourceRevision;
      _subForSeek = duration.listen((value) {
        if (!_currentSource(revision)) {
          _cancelSubForSeek();
          return;
        }
        if (value <= 0) return;
        _cancelSubForSeek();
        unawaited(seek(position, isSeek: isSeek));
      });
    }
  }

  /// 设置倍速
  bool supportsPlaybackSpeed(double speed) =>
      speed.isFinite &&
      speed > 0 &&
      (_videoPlayerController is! OfficialPlayer ||
          OfficialPlayer.supportsRate(speed));

  Future<bool> setPlaybackSpeed(double speed) async {
    final player = _videoPlayerController;
    if (player == null) return false;
    if (!supportsPlaybackSpeed(speed)) {
      SmartDialog.showToast(
        player is OfficialPlayer ? '倍速应在 0.25～4 之间' : '倍速必须是大于 0 的有效数值',
      );
      return false;
    }
    try {
      final requested = player is OfficialPlayer
          ? player.requestedRate
          : player.state.rate;
      if (speed != requested) await player.setRate(speed);
    } catch (_) {
      SmartDialog.showToast('切换倍速失败，已保留当前倍速');
      return false;
    }
    if (!identical(player, _videoPlayerController)) return false;
    _updatePlaybackSpeed(player is OfficialPlayer ? player.state.rate : speed);
    return true;
  }

  void _updatePlaybackSpeed(double speed) {
    if (!isLive) _playbackSpeed.value = speed;
    _updatePlaybackState();
    if (danmakuController != null) {
      try {
        danmakuController?.updateOption(
          danmakuController!.option.copyWith(
            duration: DanmakuOptions.danmakuDuration / speed,
            staticDuration: DanmakuOptions.danmakuStaticDuration / speed,
          ),
        );
      } catch (_) {}
    }
  }

  /// 播放视频
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_playerCount == 0) return;
    // 播放时自动隐藏控制条
    controls = !hideControls;
    // repeat为true，将从头播放
    if (repeat) {
      await seekTo(Duration.zero, isSeek: false);
    }

    final focus = audioSessionHandler;
    if (focus == null) {
      await playForAudioFocus();
    } else if (!await focus.play(this)) {
      playerStatus = .paused;
    }
  }

  /// 暂停播放
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    final focus = audioSessionHandler;
    if (focus == null || isInterrupt) {
      await pauseForAudioFocus();
    } else {
      await focus.pause(this);
    }
  }

  bool tripling = false;

  /// 隐藏控制条
  void hideTaskControls() {
    _timer?.cancel();
    _timer = Timer(showControlDuration, () {
      if (!isSeeking.value && !tripling && hoverDx == null) {
        controls = false;
      }
      _timer = null;
    });
  }

  void onSeekStart(int seekFrom) {
    seekPosition.value = seekFrom;
    isSeeking.value = true;
  }

  void onSeekEnd() {
    if (showSeekPreview) {
      showPreview.value = false;
    }
    hasToasted = false;
    isSeeking.value = false;
    hideTaskControls();
  }

  final RxBool volumeIndicator = false.obs;
  Timer? volumeTimer;
  bool volumeInterceptEventStream = false;

  final double maxVolume = PlatformUtils.isDesktop ? Pref.maxVolume : 1.0;
  Future<void> setVolume(double volume, {bool showIndicator = true}) async {
    if (this.volume.value != volume) {
      this.volume.value = volume;
      try {
        if (PlatformUtils.isDesktop) {
          await _videoPlayerController!.setVolume(volume * 100);
        } else {
          FlutterVolumeController.updateShowSystemUI(false);
          await FlutterVolumeController.setVolume(volume);
        }
      } catch (err) {
        if (kDebugMode) debugPrint(err.toString());
      }
    }
    if (showIndicator) {
      volumeIndicator.value = true;
    }
    volumeInterceptEventStream = true;
    volumeTimer?.cancel();
    volumeTimer = Timer(const Duration(milliseconds: 200), () {
      volumeIndicator.value = false;
      volumeInterceptEventStream = false;
      if (PlatformUtils.isDesktop) {
        setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
      }
    });
  }

  /// Toggle Change the videofit accordingly
  void toggleVideoFit(VideoFitType value) {
    _prefFit = videoFit.value = value;
    video.put(VideoBoxKey.cacheVideoFit, value.index);
  }

  /// 读取fit
  var _prefFit = VideoFitType.values[Pref.cacheVideoFit];
  void _initVideoFit() {
    if (_prefFit == .fill && _isVertical) {
      videoFit.value = .contain;
    } else {
      videoFit.value = _prefFit;
    }
  }

  /// 设置后台播放
  void setBackgroundPlay(bool val) {
    videoPlayerServiceHandler?.enableBackgroundPlay = val;
    if (!tempPlayerConf) {
      setting.put(SettingBoxKey.enableBackgroundPlay, val);
    }
  }

  set controls(bool visible) {
    showControls.value = visible;
    _timer?.cancel();
    if (visible) {
      hideTaskControls();
    }
  }

  Timer? longPressTimer;
  void cancelLongPressTimer() {
    longPressTimer?.cancel();
    longPressTimer = null;
  }

  /// 设置长按倍速状态 live模式下禁用
  Future<void> setLongPressStatus(bool val) {
    final revision = _sourceRevision;
    // A release must run after the pending acceleration has acknowledged its rate.
    return _enqueuePlayer(() async {
      if (!_currentSource(revision) || isLive || (val && controlsLock.value)) {
        return;
      }
      if (longPressStatus.value == val) return;
      if (val) {
        if (playerStatus.isPlaying) {
          final restoreSpeed = playbackSpeed;
          if (await setPlaybackSpeed(
            enableAutoLongPressSpeed ? restoreSpeed * 2 : longPressSpeed,
          )) {
            _longPressRestoreSpeed = restoreSpeed;
            longPressStatus.value = true;
            HapticFeedback.lightImpact();
          }
        }
      } else {
        final restoreSpeed = _longPressRestoreSpeed;
        _longPressRestoreSpeed = null;
        longPressStatus.value = false;
        if (restoreSpeed != null) await setPlaybackSpeed(restoreSpeed);
      }
    });
  }

  bool get isCompleted =>
      (_videoPlayerController?.state.completed ?? false) ||
      (durationInMilliseconds > 0 &&
          durationInMilliseconds - positionInMilliseconds <= 50);

  // 双击播放、暂停
  Future<void> onDoubleTapCenter() async {
    if (_playerCount == 0 || _videoPlayerController == null) return;
    if (!isLive && isCompleted) {
      await play(repeat: true);
    } else if (audioFocusPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  final RxBool mountSeekBackwardButton = false.obs;
  final RxBool mountSeekForwardButton = false.obs;

  void onDoubleTapSeekBackward() {
    mountSeekBackwardButton.value = true;
  }

  void onDoubleTapSeekForward() {
    mountSeekForwardButton.value = true;
  }

  void onForward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position + duration);
  }

  void onBackward(Duration duration) {
    onForwardBackward(videoPlayerController!.state.position - duration);
  }

  void multiBackwardStart([_]) {
    isSeeking.value = true;
    seekPosition.value = max(0, seekPosition.value - fastForBackwardInSeconds);
  }

  void multiBackwardEnd() {
    if (isSeeking.value) {
      isSeeking.value = false;
      onForwardBackward(Duration(seconds: seekPosition.value));
    } else {
      onBackward(fastForBackwardDuration);
    }
  }

  void onForwardBackward(Duration duration) {
    seekTo(
      duration.clamp(Duration.zero, videoPlayerController!.state.duration),
      isSeek: false,
    ).whenComplete(play);
  }

  void doubleTapFuc(DoubleTapType type) {
    if (!enableQuickDouble) {
      onDoubleTapCenter();
      return;
    }
    switch (type) {
      case DoubleTapType.left:
        // 双击左边区域 👈
        onDoubleTapSeekBackward();
        break;
      case DoubleTapType.center:
        onDoubleTapCenter();
        break;
      case DoubleTapType.right:
        // 双击右边区域 👈
        onDoubleTapSeekForward();
        break;
    }
  }

  /// 关闭控制栏
  void onLockControl(bool val) {
    feedBack();
    controlsLock.value = val;
    if (!val && showControls.value) {
      showControls.refresh();
    }
    controls = !val;
  }

  void _setFullScreen(bool val) {
    isFullScreen.value = val;
    updateSubtitleStyle();
  }

  double screenRatio = 0.0;
  bool isManualFS = true;
  late final FullScreenMode mode = Pref.fullScreenMode;
  late final horizontalScreen = Pref.horizontalScreen;
  late final removeSafeArea = Pref.removeSafeArea;

  Future<void>? changeOrientation({
    required bool isVertical,
    DeviceOrientation? orientation,
  }) {
    if (orientation == null && (mode == .none || mode == .gravity)) {
      return null;
    }
    if (orientation == null &&
        (mode == .vertical ||
            (mode == .auto && isVertical) ||
            (mode == .ratio && (isVertical || screenRatio < kScreenRatio)))) {
      return portraitUpMode();
    } else {
      // https://github.com/flutter/flutter/issues/73651
      // https://github.com/flutter/flutter/issues/183708
      if (Platform.isAndroid) {
        if ((orientation ?? _orientation) == .landscapeRight) {
          return landscapeRightMode();
        } else {
          return landscapeLeftMode();
        }
      } else {
        if (orientation == .landscapeLeft) {
          return landscapeLeftMode();
        } else {
          return landscapeRightMode();
        }
      }
    }
  }

  // 全屏
  bool _fsProcessing = false;
  Future<void> triggerFullScreen({
    bool status = true,
    bool inAppFullScreen = false,
    DeviceOrientation? orientation,
    bool isManualFS = true,
  }) async {
    if (isDesktopPip) return;
    if (isFullScreen.value == status) return;

    if (_fsProcessing) return;
    _fsProcessing = true;
    this.isManualFS = isManualFS;
    try {
      if (status) {
        if (PlatformUtils.isMobile) {
          hideSystemBar();
          await changeOrientation(
            isVertical: isVertical,
            orientation: orientation,
          );
        } else {
          enterDesktopFullScreen(inAppFullScreen: inAppFullScreen);
        }
      } else {
        if (PlatformUtils.isMobile) {
          if (!removeSafeArea) {
            showSystemBar();
          }
          if (orientation == null && mode == .none) {
            return;
          }
          await resetScreenRotation();
        } else {
          exitDesktopFullScreen();
        }
      }
    } finally {
      _setFullScreen(status);
      _fsProcessing = false;
    }
  }

  void addPositionListener(ValueChanged<Duration> listener) {
    if (_playerCount == 0) return;
    _positionListeners.add(listener);
  }

  void removePositionListener(ValueChanged<Duration> listener) =>
      _positionListeners.remove(listener);

  void addStatusLister(ValueChanged<PlayerStatus> listener) {
    if (_playerCount == 0) return;
    _statusListeners.add(listener);
  }

  void removeStatusLister(ValueChanged<PlayerStatus> listener) =>
      _statusListeners.remove(listener);

  // 记录播放记录
  Future<void>? makeHeartBeat(
    int progress, {
    HeartBeatType type = .playing,
    bool isManual = false,
    dynamic aid,
    dynamic bvid,
    dynamic cid,
    dynamic epid,
    dynamic seasonId,
    dynamic pgcType,
    VideoType? videoType,
  }) {
    if (isLive ||
        !enableHeart ||
        progress == 0 ||
        (playerStatus.isPaused && !isManual)) {
      return null;
    }

    Future<void> send() {
      return VideoHttp.heartBeat(
        aid: aid ?? _aid,
        bvid: bvid ?? _bvid,
        cid: cid ?? this.cid,
        progress: progress,
        epid: epid ?? _epid,
        seasonId: seasonId ?? _seasonId,
        subType: pgcType ?? _pgcType,
        videoType: videoType ?? _videoType,
      );
    }

    switch (type) {
      case .playing:
        if (progress - _heartDuration >= 5) {
          _heartDuration = progress;
          return send();
        }
      case .status:
        if (progress - _heartDuration >= 2) {
          _heartDuration = progress;
          return send();
        }
      case .completed:
        if (playerStatus.isCompleted &&
            (durationInMilliseconds - positionInMilliseconds) <= 1000) {
          progress = -1;
        }
        return send();
    }
    return null;
  }

  void setPlayRepeat(PlayRepeat type) {
    playRepeat = type;
    if (!tempPlayerConf) video.put(VideoBoxKey.playRepeat, type.index);
  }

  void putSubtitleSettings() {
    setting.putAllNE({
      SettingBoxKey.subtitleFontScale: subtitleFontScale,
      SettingBoxKey.subtitleFontScaleFS: subtitleFontScaleFS,
      SettingBoxKey.subtitlePaddingH: subtitlePaddingH,
      SettingBoxKey.subtitlePaddingB: subtitlePaddingB,
      SettingBoxKey.subtitleBgOpacity: subtitleBgOpacity,
      SettingBoxKey.subtitleStrokeWidth: subtitleStrokeWidth,
      SettingBoxKey.subtitleFontWeight: subtitleFontWeight,
    });
  }

  bool _isCloseAll = false;
  bool get isCloseAll => _isCloseAll;

  Future<void>? resetScreenRotation() {
    if (horizontalScreen) {
      return fullMode();
    } else {
      return portraitUpMode();
    }
  }

  void onCloseAll() {
    _isCloseAll = true;
    if (PlatformUtils.isDesktop) exitDesktopFullScreen();
    dispose();
    Get.until((route) => route.isFirst);
  }

  void dispose() {
    VideoHttp.persistPlayback(force: true);
    // 每次减1，最后销毁
    resetScreenRotation();
    cancelLongPressTimer();
    _cancelSubForSeek();
    if (!_isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      _heartDuration = 0;
      return;
    }

    unawaited(audioSessionHandler?.release(this));
    _playerCount = 0;
    ++_sourceRevision;
    _seekDisplay.reset();
    _processing = false;
    if (removeSafeArea) {
      showSystemBar();
    }
    danmakuController = null;
    _stopOrientationListener();
    _disableAutoEnterPip();
    setPlayCallBack(null);
    dmState.clear();
    if (showSeekPreview) {
      _clearPreview();
    }
    if (Platform.isAndroid) {
      AndroidHelper$ToDart.onUserLeaveHint = null;
    } else if (Platform.isIOS) {
      IOSPipHelper.dispose();
    }
    _timer?.cancel();
    // _position.close();
    // _playerEventSubs?.cancel();
    // _sliderPosition.close();
    // _sliderTempPosition.close();
    // _isSliderMoving.close();
    // _duration.close();
    // _buffered.close();
    // _showControls.close();
    // _controlsLock.close();

    // playerStatus.close();
    // dataStatus.close();

    if (PlatformUtils.isDesktop && isAlwaysOnTop.value) {
      WindowController.instance.window?.isAlwaysOnTop = false;
    }

    _removeListeners();
    _positionListeners.clear();
    _statusListeners.clear();
    _stopWakeLockTimer();
    WakelockPlus.disable();
    if (kDebugMode) {
      debugPrint('dispose player');
    }
    final player = _videoPlayerController;
    if (player != null) _disposeBackend(player);
    final warmed = _warmedOfficial;
    _warmedOfficial = null;
    if (warmed != null) _disposeBackend(warmed);
    // Include players whose asynchronous creation finishes after this dispose.
    final disposal = _pendingOfficialDisposal = () async {
      await _playerCommands;
      await _backendDisposal;
    }();
    OfficialPlayer.deferCreationUntil(disposal);
    unawaited(
      disposal.catchError((Object error) {
        debugPrint('Player teardown barrier failed: $error');
      }),
    );
    _videoPlayerController = null;
    _videoController = null;
    _instance = null;
    videoPlayerServiceHandler?.clear();
  }

  static void updatePlayCount() {
    if (_instance?._playerCount == 1) {
      _instance?.dispose();
    } else {
      _instance?._playerCount -= 1;
    }
  }

  void setContinuePlayInBackground() {
    continuePlayInBackground.toggle();
    if (!tempPlayerConf) {
      setting.put(
        SettingBoxKey.continuePlayInBackground,
        continuePlayInBackground.value,
      );
    }
  }

  late final Map<String, ui.Image?> previewCache = {};
  LoadingState<VideoShotData>? videoShot;
  double? hoverDx;
  late final RxBool showPreview = false.obs;
  late final showSeekPreview = Pref.showSeekPreview;
  late final previewIndex = RxnInt();

  void updatePreviewIndex(int seconds) {
    if (videoShot == null) {
      videoShot = LoadingState.loading();
      getVideoShot();
      return;
    }
    if (videoShot case Success(:final response)) {
      showPreview.value = true;
      final index = max(
        0,
        (response.index.where((item) => item <= seconds).length - 2),
      );
      if (previewIndex.value != index) {
        previewIndex.value = index;
      } else if (hoverDx != null) {
        previewIndex.refresh();
      }
    }
  }

  void _clearPreview() {
    showPreview.value = false;
    previewIndex.value = null;
    videoShot = null;
    for (final i in previewCache.values) {
      i?.dispose();
    }
    previewCache.clear();
  }

  Future<void> getVideoShot() async {
    videoShot = await VideoHttp.videoshot(bvid: bvid, cid: cid!);
  }

  int _screenshotState = 0;
  Future<void> takeScreenshot() async {
    if (_screenshotState > 0) return;
    _screenshotState = 1;
    SmartDialog.showToast('截图中');
    ui.Image? captured;
    try {
      final image = captured = await videoPlayerController?.screenshot();
      if (image != null) {
        SmartDialog.showToast('点击弹窗或按 Enter 保存截图');
        await showDialog(
          context: Get.context!,
          requestFocus: true,
          builder: (context) {
            Future<void> save() async {
              if (_screenshotState > 1) return;
              _screenshotState = 2;
              final bytes = await image.toByteData(format: .png);
              if (bytes != null) {
                final time = DurationUtils.formatDuration(
                  positionInMilliseconds / 1000,
                ).replaceAll(':', '-');
                ImageUtils.saveByteImg(
                  bytes: bytes.buffer.asUint8List(),
                  fileName: 'screenshot_${cid}_$time',
                );
              } else {
                SmartDialog.showToast('保存失败');
              }
              Get.back();
            }

            return Focus(
              autofocus: true,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent) {
                  final key = event.logicalKey;
                  if (key == .keyS || key == .enter || key == .numpadEnter) {
                    save();
                    return .handled;
                  }
                }
                return .ignored;
              },
              child: GestureDetector(
                onTap: save,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: min(MediaQuery.widthOf(context) / 3, 350),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            width: 5,
                            color: ColorScheme.of(context).surface,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: RawImage(image: image),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      } else {
        SmartDialog.showToast('截图失败');
      }
    } catch (_) {
      SmartDialog.showToast('截图失败');
    } finally {
      captured?.dispose();
      _screenshotState = 0;
    }
  }

  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
      if (playerStatus.isPlaying) {
        pause();
      }

      setPlayCallBack(null);

      if (Platform.isAndroid && _playerCount <= 1) {
        _disableAutoEnterPip();
        if (!setSystemBrightness) {
          ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
        }
      }

      return;
    }

    if (controlsLock.value) {
      onLockControl(false);
      return;
    }
    if (isDesktopPip) {
      exitDesktopPip();
      return;
    }
    if (isFullScreen.value) {
      triggerFullScreen(status: false);
      return;
    }
    Get.back();
  }
}
