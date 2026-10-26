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
  final _layoutChanges = ValueNotifier(0);
  Rect? _paintedRect;
  Rect? _paintedTargetRect;
  bool _finished = false;
  double? _returnProgress;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_statusChanged);
    widget.snapshot.addListener(_videoReady);
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    final snapshot = widget.snapshot;
    // Remove the image painter from the render tree before releasing its image.
    WidgetsBinding.instance.addPostFrameCallback((_) => snapshot.dispose());
  }

  void _videoReady() {
    if (widget.animation.isCompleted && mounted && !_finished) {
      setState(_finish);
    }
  }

  void _statusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      // Keep the loading image with the departing page until it is off screen.
      _returnProgress = widget.animation.value;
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
    _layoutChanges.dispose();
    _finish();
    super.dispose();
  }

  Rect _entryBounds(BuildContext context, double t) {
    if (_returnProgress != null && _paintedRect != null) {
      return _paintedRect!;
    }
    // Read geometry after layout, including late media dimensions.
    final root = context.findRenderObject();
    final target = widget.snapshot.targetKey.currentContext?.findRenderObject();
    final begin = root is RenderBox && root.hasSize
        ? root.globalToLocal(widget.snapshot.rect.topLeft) &
              widget.snapshot.rect.size
        : widget.snapshot.rect;
    final end =
        root is RenderBox &&
            target is RenderBox &&
            target.attached &&
            target.hasSize
        ? root.globalToLocal(
                target.localToGlobal(Offset.zero),
              ) &
              target.size
        : begin;
    _paintedTargetRect = end;
    return _paintedRect = Rect.lerp(begin, end, t)!;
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
      final t = Curves.easeInOutCubic.transform(
        _returnProgress ?? widget.animation.value,
      );
      final image = snapshot.image;
      return ClipRect(
        clipper: _VideoEntryClipper(
          bounds: (size) {
            if (_finished || image == null || t == 1) {
              return Offset.zero & size;
            }
            final bounds = _entryBounds(context, t);
            // The card starts on the previous page, outside this sliding page.
            return Rect.fromLTRB(
              bounds.left < 0 ? bounds.left : 0,
              bounds.top.clamp(0.0, _paintedTargetRect?.bottom ?? size.height),
              bounds.right > size.width ? bounds.right : size.width,
              size.height,
            );
          },
          reclip: _layoutChanges,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Keep the real player at its final size and paint it during entry.
            NotificationListener<SizeChangedLayoutNotification>(
              onNotification: (_) {
                if (!_finished) _layoutChanges.value++;
                return false;
              },
              child: child!,
            ),
            if (!_finished && image != null)
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (event) {
                    if (_paintedRect?.contains(event.localPosition) == true) {
                      snapshot.revealVideo();
                    }
                  },
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _VideoEntryPainter(
                        image: image,
                        radius: 12 * (1 - t),
                        backgroundColor: Theme.of(context).canvasColor,
                        target: () => _paintedTargetRect,
                        repaint: _layoutChanges,
                        rect: () => _entryBounds(context, t),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _VideoEntryClipper extends CustomClipper<Rect> {
  _VideoEntryClipper({required this.bounds, required super.reclip});

  final Rect Function(Size) bounds;

  @override
  Rect getClip(Size size) => bounds(size);

  @override
  bool shouldReclip(_VideoEntryClipper oldClipper) => true;
}

class _VideoEntryPainter extends CustomPainter {
  _VideoEntryPainter({
    required this.image,
    required this.rect,
    required this.radius,
    required this.backgroundColor,
    required this.target,
    required super.repaint,
  });

  final ui.Image image;
  final Rect Function() rect;
  final double radius;
  final Color backgroundColor;
  final Rect? Function() target;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = rect();
    final rounded = RRect.fromRectAndRadius(bounds, Radius.circular(radius));
    final player = target();
    if (player != null) {
      // Keep the live Surface painting while its background follows the card.
      canvas.drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addRect(player),
          Path()..addRRect(rounded),
        ),
        Paint()..color = backgroundColor,
      );
    }
    canvas
      ..save()
      ..clipRRect(rounded)
      ..drawRect(bounds, Paint()..color = Colors.black);
    paintImage(canvas: canvas, rect: bounds, image: image, fit: BoxFit.contain);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VideoEntryPainter oldDelegate) => true;
}
