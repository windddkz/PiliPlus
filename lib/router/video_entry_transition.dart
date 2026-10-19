import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// One navigation owns this painted thumbnail; capture never waits on the network.
class VideoEntrySnapshot extends ChangeNotifier {
  VideoEntrySnapshot._(this._image, this.rect, this.screenSize);

  ui.Image? _image;
  ui.Image? get image => _image;
  final Rect rect;
  final Size screenSize;
  final targetKey = GlobalKey();
  bool videoReady = false;

  void revealVideo() {
    if (_image == null || videoReady) return;
    videoReady = true;
    notifyListeners();
  }

  static VideoEntrySnapshot? capture(GlobalKey? key) {
    final context = key?.currentContext;
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        context == null ||
        !context.mounted ||
        MediaQuery.disableAnimationsOf(context)) {
      return null;
    }
    final boundary = context.findRenderObject();
    if (boundary is! RenderRepaintBoundary ||
        !boundary.attached ||
        !boundary.hasSize ||
        boundary.size.isEmpty) {
      return null;
    }
    final size = MediaQuery.sizeOf(context);
    final rect = boundary.localToGlobal(Offset.zero) & boundary.size;
    if (!rect.isFinite || !(Offset.zero & size).overlaps(rect)) return null;
    try {
      return VideoEntrySnapshot._(
        boundary.toImageSync(
          pixelRatio: MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0),
        ),
        rect,
        size,
      );
    } catch (_) {
      // A recycled or not-yet-painted cell uses ordinary navigation.
      return null;
    }
  }

  @override
  void dispose() {
    if (_image == null) return;
    _image!.dispose();
    _image = null;
    super.dispose();
  }
}

class VideoEntryTransition extends StatefulWidget {
  const VideoEntryTransition({
    super.key,
    required this.snapshot,
    required this.animation,
    required this.child,
  });

  final VideoEntrySnapshot snapshot;
  final Animation<double> animation;
  final Widget child;

  @override
  State<VideoEntryTransition> createState() => _VideoEntryTransitionState();
}

class _VideoEntryTransitionState extends State<VideoEntryTransition> {
  Rect? _target;
  bool _finished = false;
  bool _revealing = false;
  double? _returnProgress;
  Timer? _handoffTimeout;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_statusChanged);
    widget.snapshot.addListener(_videoReady);
    // Keep a stalled or manually paused source from retaining the entry image.
    _handoffTimeout = Timer(const Duration(seconds: 2), () {
      if (mounted && !_finished) setState(_finish);
    });
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    _handoffTimeout?.cancel();
    final snapshot = widget.snapshot;
    // Remove the last RawImage from the render tree before releasing its image.
    WidgetsBinding.instance.addPostFrameCallback((_) => snapshot.dispose());
  }

  void _videoReady() {
    if (widget.animation.isCompleted && mounted && !_finished) {
      setState(() => _revealing = true);
    }
  }

  void _statusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      // Keep the loading image with the departing page until it is off screen.
      _returnProgress = widget.animation.value;
      _handoffTimeout?.cancel();
    } else if (status == AnimationStatus.dismissed) {
      if (!_finished) setState(_finish);
    } else if (status == AnimationStatus.completed &&
        widget.snapshot.videoReady) {
      _videoReady();
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_statusChanged);
    widget.snapshot.removeListener(_videoReady);
    _finish();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    child: widget.child,
    builder: (context, child) {
      final snapshot = widget.snapshot;
      final size = MediaQuery.sizeOf(context);
      final disabled = MediaQuery.disableAnimationsOf(context);
      if (size != snapshot.screenSize || disabled) _finish();
      final root = context.findRenderObject();
      final target = snapshot.targetKey.currentContext?.findRenderObject();
      if (_target == null &&
          root is RenderBox &&
          root.hasSize &&
          target is RenderBox &&
          target.attached &&
          target.hasSize) {
        _target =
            root.globalToLocal(target.localToGlobal(Offset.zero)) & target.size;
      }
      final t = Curves.easeInOutCubic.transform(
        _returnProgress ?? widget.animation.value,
      );
      final image = snapshot.image;
      final begin = root is RenderBox && root.hasSize
          ? root.globalToLocal(snapshot.rect.topLeft) & snapshot.rect.size
          : snapshot.rect;
      return Stack(
        fit: StackFit.expand,
        children: [
          // Keep the real player at its final size and paint it during entry.
          child!,
          if (!_finished && image != null)
            Positioned.fromRect(
              rect: Rect.lerp(begin, _target ?? begin, t)!,
              child: AnimatedOpacity(
                opacity: _revealing ? 0 : 1,
                duration: const Duration(milliseconds: 120),
                onEnd: () {
                  if (_revealing && !_finished) setState(_finish);
                },
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12 * (1 - t)),
                    child: ColoredBox(
                      color: Colors.black,
                      child: RawImage(image: image, fit: BoxFit.contain),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
