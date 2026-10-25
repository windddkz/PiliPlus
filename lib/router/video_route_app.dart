import 'dart:async';

import 'package:PiliPlus/router/video_entry_transition.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class VideoRouteApp extends GetMaterialApp {
  static void holdEntry(BuildContext context, Future<void> ready) {
    final route = ModalRoute.of(context);
    if (route is _LiveVideoRoute) unawaited(route.holdEntry(ready));
  }

  static void holdReturn(BuildContext context, Future<void> ready) {
    final route = ModalRoute.of(context);
    if (route is _LiveVideoRoute) unawaited(route.holdReturn(ready));
  }

  const VideoRouteApp({
    super.key,
    super.title,
    super.theme,
    super.darkTheme,
    super.themeMode,
    super.localizationsDelegates,
    super.locale,
    super.fallbackLocale,
    super.supportedLocales,
    super.initialRoute,
    super.getPages,
    super.defaultTransition,
    super.builder,
    super.navigatorObservers,
    super.scrollBehavior,
  });

  @override
  Route<dynamic> generator(RouteSettings settings) {
    final route = super.generator(settings);
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        route is GetPageRoute &&
        Uri.tryParse(route.settings.name ?? '')?.path == '/videoV') {
      return _LiveVideoRoute(route);
    }
    return route;
  }
}

class _LiveVideoRoute extends GetPageRoute<dynamic> {
  _LiveVideoRoute(GetPageRoute<dynamic> route)
    : entry = route.settings.arguments is Map
          ? (route.settings.arguments as Map)['videoEntry']
                as VideoEntrySnapshot?
          : null,
      super(
        settings: route.settings,
        parameter: route.parameter,
        barrierDismissible: route.barrierDismissible,
        barrierColor: route.barrierColor,
        binding: route.binding,
        bindings: route.bindings,
        routeName: route.routeName,
        page: route.page,
        barrierLabel: route.barrierLabel,
        maintainState: route.maintainState,
        middlewares: route.middlewares,
      );

  // A transition snapshot prevents a newly created SurfaceView from being painted and attached.
  @override
  bool get allowSnapshotting => false;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      // Keep the video mounted until ordinary pages finish covering it too.
      (nextRoute is GetPageRoute && !nextRoute.fullscreenDialog) ||
      super.canTransitionTo(nextRoute);

  final VideoEntrySnapshot? entry;
  bool _disposed = false;
  bool _entryHeld = false;
  int _returnEpoch = 0;

  Future<void> holdEntry(Future<void> ready) async {
    final animation = controller;
    if (_disposed ||
        _entryHeld ||
        entry?.image != null ||
        transitionDuration == Duration.zero ||
        animation?.status != AnimationStatus.forward) {
      return;
    }
    _entryHeld = true;
    animation!.stop(canceled: false);
    try {
      await ready.timeout(const Duration(milliseconds: 120));
    } catch (_) {
      // Loading failure must not keep the destination page off screen.
    }
    if (_disposed || animation.status != AnimationStatus.forward) {
      return;
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!_disposed && animation.status == AnimationStatus.forward) {
      unawaited(animation.forward());
    }
  }

  Future<void> holdReturn(Future<void> ready) async {
    final animation = controller;
    if (_disposed ||
        transitionDuration == Duration.zero ||
        navigator?.userGestureInProgress == true ||
        animation?.status != AnimationStatus.reverse) {
      return;
    }
    final epoch = ++_returnEpoch;
    animation!.stop(canceled: false);
    try {
      await ready.timeout(const Duration(milliseconds: 400));
    } catch (_) {
      // Failed captures must not prevent the page from closing.
    }
    if (_disposed || epoch != _returnEpoch) return;
    // The returning page mounts its cached output after this same capture completes.
    await WidgetsBinding.instance.endOfFrame;
    if (!_disposed &&
        epoch == _returnEpoch &&
        animation.status == AnimationStatus.reverse) {
      unawaited(animation.reverse());
    }
  }

  @override
  Duration get transitionDuration =>
      Get.defaultTransition == Transition.noTransition ||
          WidgetsBinding
              .instance
              .platformDispatcher
              .accessibilityFeatures
              .disableAnimations ||
          (navigator != null &&
              MediaQuery.maybeDisableAnimationsOf(navigator!.context) == true)
      ? Duration.zero
      : const Duration(milliseconds: 200);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final snapshot = entry;
    final content = snapshot == null
        ? child
        : VideoEntryTransition(
            snapshot: snapshot,
            animation: animation,
            child: child,
          );
    final disabled =
        MediaQuery.disableAnimationsOf(context) ||
        Get.defaultTransition == Transition.noTransition;
    // Move the page as a layer; keep the native player's layout size unchanged.
    return SlideTransition(
      position: disabled
          ? const AlwaysStoppedAnimation(Offset.zero)
          : animation.drive(
              Tween(
                begin: const Offset(1, 0),
                end: Offset.zero,
              ).chain(CurveTween(curve: Curves.easeInOutCubic)),
            ),
      child: content,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    entry?.dispose();
    super.dispose();
  }
}
