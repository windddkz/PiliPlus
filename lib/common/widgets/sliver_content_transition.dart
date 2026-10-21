import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// Replace a list in place without animating pagination or retaining two grids.
class SliverContentTransition extends StatefulWidget {
  const SliverContentTransition({
    super.key,
    required this.scene,
    required this.child,
  });

  final Object? scene;
  final Widget child;

  @override
  State<SliverContentTransition> createState() =>
      _SliverContentTransitionState();
}

class _SliverContentTransitionState extends State<SliverContentTransition>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    reverseDuration: const Duration(milliseconds: 80),
    value: 1,
  )..addStatusListener(_statusChanged);
  late Widget _displayed = widget.child;
  Object? _scene;
  bool _outgoing = false;
  bool get _disabled =>
      MediaQuery.disableAnimationsOf(context) ||
      Get.defaultTransition == Transition.noTransition;

  @override
  void initState() {
    super.initState();
    _scene = widget.scene;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_disabled) {
      _adopt();
      _animation.value = 1;
    }
  }

  void _adopt() {
    _scene = widget.scene;
    _displayed = widget.child;
    _outgoing = false;
  }

  @override
  void didUpdateWidget(SliverContentTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_disabled) {
      _adopt();
      _animation.value = 1;
    } else if (identical(widget.scene, _scene)) {
      _displayed = widget.child;
      if (_outgoing) {
        _outgoing = false;
        _animation.forward();
      }
    } else if (!_outgoing) {
      _outgoing = true;
      _animation.reverse();
    }
  }

  void _statusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _outgoing && mounted) {
      // A newer response may arrive while fading out; only install the latest.
      setState(_adopt);
      _animation.forward();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled: !_outgoing,
    child: SliverIgnorePointer(
      ignoring: _outgoing,
      sliver: SliverFadeTransition(
        opacity: _animation,
        sliver: _displayed,
      ),
    ),
  );
}
