import 'package:flutter/services.dart';

/// Keeps the native window attached until the resumed Flutter frame is visible.
class OfficialViewController extends PlatformViewController {
  OfficialViewController(this.view);

  final AndroidViewController view;
  Future<void>? _disposal;
  static const _channel = MethodChannel('piliplus/official_player');

  static Future<void> updateRetainedLayout({
    required int session,
    required String? windowKey,
    required String? frameKey,
    required List<double> layout,
  }) async {
    try {
      await _channel.invokeMethod<void>('frameViewport', {
        'session': session,
        'windowKey': windowKey,
        'frameKey': frameKey,
        'frameLayout': layout,
      });
    } on PlatformException {
      // A detached engine may finish this window's pending layout callback.
    } on MissingPluginException {
      // Platform views can outlive their channel during engine teardown.
    }
  }

  @override
  int get viewId => view.viewId;
  @override
  bool get awaitingCreation => view.awaitingCreation;
  @override
  Future<void> create({Size? size, Offset? position}) =>
      view.create(size: size, position: position);
  @override
  Future<void> clearFocus() => view.clearFocus();
  @override
  Future<void> dispatchPointerEvent(PointerEvent event) =>
      view.dispatchPointerEvent(event);

  @override
  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    try {
      await _channel
          .invokeMethod<void>('awaitVideoHandoff', {
            'viewId': viewId,
          })
          .timeout(const Duration(milliseconds: 350));
    } on Exception {
      // A missing engine or interrupted handoff must still release the view.
    } finally {
      await view.dispose();
    }
  }
}
