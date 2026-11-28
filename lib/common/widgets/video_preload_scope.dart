import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/common/widgets/route_aware_mixin.dart';
import 'package:PiliPlus/http/preload_queue.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/pages/rcmd/preload_candidates.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps layout order and route ownership in the same place for video grids.
class VideoPreloadScope extends StatefulWidget {
  const VideoPreloadScope({
    super.key,
    required this.candidates,
    this.gridDelegate,
    this.primeFreshGrid = false,
    this.listEntry,
    required this.child,
    this.isActive,
    this.activity,
    this.separator,
    this.positions = const {},
    this.candidateKeys,
    this.resolveCandidate,
  }) : assert(gridDelegate != null || candidateKeys != null);

  final List<PreloadCandidate?> candidates;
  final SliverGridDelegate? gridDelegate;
  final List<GlobalKey>? candidateKeys;
  final Future<PreloadCandidate?> Function(int index)? resolveCandidate;
  final Widget child;
  final bool primeFreshGrid;
  final Object? listEntry;
  final bool Function()? isActive;
  final Listenable? activity;
  final int? separator;
  final Map<PreloadCandidate, int> positions;

  @override
  State<VideoPreloadScope> createState() => _VideoPreloadScopeState();
}

class _VideoPreloadScopeState extends State<VideoPreloadScope>
    with RouteAware, RouteAwareMixin, WidgetsBindingObserver {
  Timer? _timer, _settle;
  ScrollPosition? _scroll;
  PreloadCandidate? _lastGridHead;
  bool _checking = false, _again = false;
  int _revision = 0;

  bool get _active =>
      mounted &&
      VideoHttp.prefetchEnabled &&
      ModalRoute.of(context)?.isCurrent == true &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      TickerMode.valuesOf(context).enabled &&
      (widget.isActive?.call() ?? true);

  void _schedule() {
    ++_revision;
    _settle?.cancel();
    final head = widget.candidates.firstOrNull;
    final scroll = _scroll;
    final fresh =
        widget.primeFreshGrid &&
        head != null &&
        head != _lastGridHead &&
        scroll != null &&
        scroll.hasContentDimensions &&
        scroll.extentBefore == 0 &&
        !scroll.isScrollingNotifier.value;
    // A newly published stationary grid can start as soon as layout finishes.
    _settle = Timer(
      fresh ? Duration.zero : const Duration(milliseconds: 250),
      _refill,
    );
  }

  Future<void> _refill() async {
    if (!_active ||
        (widget.candidates.isEmpty &&
            !VideoHttp.preloadQueue.hasReturnCandidates)) {
      VideoHttp.preloadQueue.pause(this);
      return;
    }
    if (_scroll?.isScrollingNotifier.value == true) return;
    if (_checking) {
      _again = true;
      return;
    }
    _checking = true;
    final revision = _revision;
    bool current() => _active && revision == _revision;
    try {
      final network = await Connectivity().checkConnectivity();
      if (!mounted || revision != _revision) return;
      if (!_active || !network.contains(ConnectivityResult.wifi)) {
        VideoHttp.preloadQueue.pause(this);
        return;
      }
      if (widget.candidates.isEmpty) {
        VideoHttp.preloadQueue.refill(this, const []);
        return;
      }
      final render = context.findRenderObject();
      if (render is! RenderSliver || !render.attached) return;
      final candidates = widget.candidates;
      if (widget.candidateKeys case final keys?) {
        final RenderObject? viewport = RenderAbstractViewport.maybeOf(render);
        if (viewport is! RenderBox || !viewport.hasSize) {
          return;
        }
        final bounds = viewport.localToGlobal(Offset.zero) & viewport.size;
        final cardBounds = [
          for (final key in keys)
            switch (key.currentContext?.findRenderObject()) {
              final RenderBox box when box.attached && box.hasSize =>
                box.localToGlobal(Offset.zero) & box.size,
              _ => null,
            },
        ];
        final order = orderedPreloadCards(cardBounds, bounds);
        final resolved = <int, PreloadCandidate>{};
        final window = order.indices
            .take(VideoHttp.preloadQueue.window)
            .toList();
        final resolver = widget.resolveCandidate;
        for (var start = 0; start < window.length; start += 3) {
          final batch = window.skip(start).take(3);
          final values = await Future.wait([
            for (final index in batch)
              candidates[index] != null
                  ? Future.value(candidates[index])
                  : resolver?.call(index) ?? Future.value(null),
          ]);
          if (!current()) return;
          for (var i = 0; i < values.length; i++) {
            if (values[i] case final candidate?) {
              resolved[window[start + i]] = candidate;
            }
          }
          VideoHttp.preloadQueue.refill(
            this,
            [for (final index in window) ?resolved[index]],
            priorityCount: math.max(6, order.visibleCount),
            positions: widget.positions,
          );
        }
        return;
      }
      final layout = widget.gridDelegate!.getLayout(render.constraints);
      final visible = visibleFeedIndices(
        layout,
        render.constraints.scrollOffset,
        render.constraints.remainingPaintExtent,
        candidates.length,
        widget.separator,
      );
      final visibleCount = {for (final index in visible) ?candidates[index]}
          .length;
      if (widget.primeFreshGrid &&
          candidates.firstOrNull != null &&
          candidates.first != _lastGridHead &&
          render.constraints.scrollOffset == 0) {
        VideoHttp.primeHomeAddresses([for (final i in visible) ?candidates[i]]);
      }
      final near = visibleFeedIndices(
        layout,
        render.constraints.scrollOffset,
        MediaQuery.sizeOf(context).height * 2,
        candidates.length,
        widget.separator,
      );
      final ordered = <int>{...near, ...Iterable.generate(candidates.length)};
      VideoHttp.preloadQueue.refill(
        this,
        [
          for (final index in ordered) ?candidates[index],
        ],
        priorityCount: math.max(6, visibleCount),
        listEntry: widget.listEntry,
        positions: widget.positions,
      );
      if (widget.primeFreshGrid) _lastGridHead = candidates.firstOrNull;
    } catch (_) {
      VideoHttp.preloadQueue.pause(this);
    } finally {
      _checking = false;
      if (_again && mounted) {
        _again = false;
        _schedule();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.activity?.addListener(_schedule);
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _refill());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_active) VideoHttp.preloadQueue.pause(this);
    final scroll = Scrollable.maybeOf(context)?.position;
    if (!identical(_scroll, scroll)) {
      _scroll?.removeListener(_schedule);
      _scroll = scroll?..addListener(_schedule);
    }
    _schedule();
  }

  @override
  void didUpdateWidget(VideoPreloadScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.primeFreshGrid &&
        widget.candidates.isEmpty &&
        oldWidget.candidates.isNotEmpty) {
      _lastGridHead = null;
      VideoHttp.preloadQueue.pause(this);
    }
    if (!identical(oldWidget.activity, widget.activity)) {
      oldWidget.activity?.removeListener(_schedule);
      widget.activity?.addListener(_schedule);
    }
    _schedule();
  }

  @override
  void didPopNext() => unawaited(_refill());
  @override
  void didPushNext() {
    ++_revision;
    VideoHttp.preloadQueue.pause(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refill());
    } else {
      ++_revision;
      VideoHttp.preloadQueue.pause(this);
    }
  }

  @override
  void dispose() {
    VideoHttp.preloadQueue.pause(this);
    _timer?.cancel();
    _settle?.cancel();
    _scroll?.removeListener(_schedule);
    widget.activity?.removeListener(_schedule);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.candidateKeys == null
      ? widget.child
      : NotificationListener<ScrollEndNotification>(
          onNotification: (_) {
            _schedule();
            return false;
          },
          child: widget.child,
        );
}

({List<int> indices, int visibleCount}) orderedPreloadCards(
  List<Rect?> cards,
  Rect viewport,
) {
  final visible = <int>[], near = <int>[], remaining = <int>[];
  final upcoming = viewport.expandToInclude(
    viewport.shift(Offset(0, viewport.height)),
  );
  for (var i = 0; i < cards.length; i++) {
    final bounds = cards[i];
    if (bounds != null && bounds.overlaps(viewport)) {
      visible.add(i);
    } else if (bounds != null && bounds.overlaps(upcoming)) {
      near.add(i);
    } else {
      remaining.add(i);
    }
  }
  return (
    indices: [...visible, ...near, ...remaining],
    visibleCount: visible.length,
  );
}
