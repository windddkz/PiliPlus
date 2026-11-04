import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/official_view_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

class OfficialVideo extends StatelessWidget {
  const OfficialVideo({
    super.key,
    required this.player,
    this.frameKey,
    this.windowKey,
    this.aspectRatio,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.flipX = false,
    this.flipY = false,
  });
  final OfficialPlayer player;
  final String? frameKey;
  final String? windowKey;
  final double? aspectRatio;
  final BoxFit fit;
  final Alignment alignment;
  final bool flipX;
  final bool flipY;

  @override
  Widget build(BuildContext context) => StreamBuilder<String?>(
    stream: player.frameKeys,
    initialData: player.frameKey,
    builder: (context, owner) => StreamBuilder<(int, int)>(
      key: ValueKey((player.session, windowKey ?? owner.data ?? frameKey)),
      stream: player.knownVideoSizes.where(
        (_) =>
            windowKey == null ||
            player.windowKey == null ||
            windowKey == player.windowKey,
      ),
      initialData: player.videoSizeForFrame(frameKey, windowKey: windowKey),
      builder: (context, snapshot) {
        // Keep the current output while a newly selected episode is still resolving.
        final frameKey = windowKey == player.windowKey
            ? owner.data ?? this.frameKey
            : this.frameKey;
        final (w, h) = snapshot.data!;
        final source = Size(
          aspectRatio == null
              ? (w > 0 ? w.toDouble() : 16)
              : (h > 0 ? h.toDouble() : 9) * aspectRatio!,
          h > 0 ? h.toDouble() : 9,
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            final fitted = applyBoxFit(fit, source, constraints.biggest);
            if (fitted.source.isEmpty) return const SizedBox.shrink();
            final scaleX = source.width / fitted.source.width;
            final scaleY = source.height / fitted.source.height;
            final pixelRatio = MediaQuery.devicePixelRatioOf(context);
            final dx =
                ((1 - scaleX) *
                        fitted.destination.width *
                        alignment.x *
                        pixelRatio /
                        2)
                    .round();
            final dy =
                ((1 - scaleY) *
                        fitted.destination.height *
                        alignment.y *
                        pixelRatio /
                        2)
                    .round();
            final preserveAspect =
                aspectRatio == null &&
                fit != BoxFit.fill &&
                (scaleX - 1).abs() < 1e-6 &&
                (scaleY - 1).abs() < 1e-6;
            final frameLayout = <double>[
              flipX ? -scaleX : scaleX,
              flipY ? -scaleY : scaleY,
              dx / (fitted.destination.width * pixelRatio),
              dy / (fitted.destination.height * pixelRatio),
              preserveAspect ? 1 : 0,
            ];
            final load = player.loadGeneration;
            final screen = MediaQuery.sizeOf(context);
            final areaRatio =
                constraints.maxWidth *
                constraints.maxHeight /
                (screen.width * screen.height);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!context.mounted) return;
              OfficialViewController.updateRetainedLayout(
                session: player.session,
                windowKey: windowKey,
                frameKey: frameKey,
                layout: frameLayout,
              );
              if (load == player.loadGeneration &&
                  (windowKey == null || windowKey == player.windowKey)) {
                player
                  ..updateVideoWindow(load, areaRatio)
                  ..updateVideoTransform(
                    scaleX,
                    scaleY,
                    dx,
                    dy,
                    preserveAspect: preserveAspect,
                  );
              }
            });
            // Keep the native window bounded; the renderer crops the source inside it.
            return Align(
              alignment: alignment,
              child: SizedBox(
                width: fitted.destination.width,
                height: fitted.destination.height,
                child: PlatformViewLink(
                  key: ValueKey((player.session, windowKey ?? frameKey)),
                  viewType: 'piliplus/official_surface',
                  surfaceFactory: (context, controller) => AndroidViewSurface(
                    controller: (controller as OfficialViewController).view,
                    gestureRecognizers: const {},
                    hitTestBehavior: PlatformViewHitTestBehavior.opaque,
                  ),
                  onCreatePlatformView: (params) {
                    final controller =
                        PlatformViewsService.initExpensiveAndroidView(
                            id: params.id,
                            viewType: 'piliplus/official_surface',
                            layoutDirection: TextDirection.ltr,
                            creationParams: {
                              'session': player.session,
                              'frameKey': frameKey,
                              'windowKey': windowKey,
                              'frameLayout': frameLayout,
                            },
                            creationParamsCodec: const StandardMessageCodec(),
                          )
                          ..addOnPlatformViewCreatedListener(
                            params.onPlatformViewCreated,
                          )
                          ..create();
                    return OfficialViewController(controller);
                  },
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
