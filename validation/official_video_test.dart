import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/official_video.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const commands = MethodChannel('piliplus/official_player');
  const events = MethodChannel('piliplus/official_player/events');
  late OfficialPlayer player;
  final calls = <MethodCall>[];
  setUp(() async {
    calls.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger
      ..setMockMethodCallHandler(
        commands,
        (call) async {
          calls.add(call);
          return switch (call.method) {
            'availability' => {'available': true},
            'create' => {'session': 7},
            _ => null,
          };
        },
      )
      ..setMockMethodCallHandler(events, (_) async => null)
      ..setMockMethodCallHandler(
        SystemChannels.platform_views,
        (call) async => null,
      );
    player = await OfficialPlayer.create((reason) => throw StateError(reason));
    player.state.width = 400;
    player.state.height = 200;
  });
  tearDown(() async {
    await player.dispose();
    debugDefaultTargetPlatformOverride = null;
    messenger
      ..setMockMethodCallHandler(commands, null)
      ..setMockMethodCallHandler(events, null)
      ..setMockMethodCallHandler(SystemChannels.platform_views, null);
  });
  testWidgets(
    'only the current page can expand the window range without replacing its surface',
    (tester) async {
      final source = NetworkSource(
        videoSource: 'https://example.invalid/video',
        audioSource: 'https://example.invalid/audio',
        windowMaxQuality: 64,
      );
      await tester.runAsync(() async {
        final opening = player.openSource(
          source,
          userAgent: 'test',
          referer: '',
          audioOnly: false,
          frameKey: 'A',
          windowKey: 'page-A',
        );
        await Future<void>.delayed(Duration.zero);
        await messenger.handlePlatformMessage(
          events.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            'session': 7,
            'load': 1,
            'event': 'prepared',
          }),
          (_) {},
        );
        await opening;
      });
      Future<void> layout(double height, String owner) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(400, 800)),
              child: Center(
                child: SizedBox(
                  width: 400,
                  height: height,
                  child: OfficialVideo(
                    player: player,
                    frameKey: 'A',
                    windowKey: owner,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await layout(600, 'covered-page');
      expect(calls.where((c) => c.method == 'windowQuality'), isEmpty);
      await layout(200, 'page-A');
      final surface = tester.state(find.byType(PlatformViewLink));
      expect(calls.where((c) => c.method == 'windowQuality'), isEmpty);
      await layout(600, 'page-A');
      expect(source.windowMaxQuality, 116);
      expect(calls.where((c) => c.method == 'windowQuality').length, 1);
      expect(tester.state(find.byType(PlatformViewLink)), same(surface));
      await layout(200, 'page-A');
      expect(source.windowMaxQuality, 116);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'return frame keeps its own size while another page owns playback',
    (
      tester,
    ) async {
      Future<void> event(Map<String, Object?> value) =>
          messenger.handlePlatformMessage(
            events.name,
            const StandardMethodCodec().encodeSuccessEnvelope({
              'session': 7,
              ...value,
            }),
            (_) {},
          );
      Future<void> open(String page, int width, int height) async {
        await tester.runAsync(() async {
          final ready = player.openSource(
            NetworkSource(
              videoSource: 'https://example.invalid/$page',
              audioSource: null,
            ),
            userAgent: '',
            referer: '',
            audioOnly: false,
            frameKey: page,
            windowKey: page,
          );
          await Future<void>.delayed(Duration.zero);
          final load = calls
              .lastWhere((c) => c.method == 'open')
              .arguments['load'];
          await event({'load': load, 'event': 'prepared'});
          await ready;
          await event({
            'load': load,
            'event': 'video_size',
            'width': width,
            'height': height,
          });
        });
        await tester.pump();
      }

      await open('A', 400, 200);
      await tester.runAsync(() => player.retainVideoFrame('A'));
      await open('B', 100, 200);
      calls.clear();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(),
            child: Center(
              child: SizedBox(
                width: 300,
                height: 300,
                child: OfficialVideo(
                  player: player,
                  frameKey: 'A',
                  windowKey: 'A',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.getSize(find.byType(PlatformViewLink)),
        const Size(300, 150),
      );
      expect(
        calls.where((c) => c.method == 'viewport'),
        isEmpty,
        reason: 'The returning window cannot change the other page renderer',
      );
      await tester.runAsync(
        () => event({'event': 'video_size', 'width': 200, 'height': 300}),
      );
      await tester.pump();
      expect(
        tester.getSize(find.byType(PlatformViewLink)),
        const Size(300, 150),
      );
      await open('A', 600, 400);
      expect(
        tester.getSize(find.byType(PlatformViewLink)),
        const Size(300, 200),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => OfficialPlayer.releaseVideoFrame('A'));
      await open('B', 100, 200);
      expect(player.videoSizeForFrame('A', windowKey: 'A'), (0, 0));
      for (var i = 0; i < 6; i++) {
        await open('frame-$i', 400 + i, 200);
        await tester.runAsync(() => player.retainVideoFrame('frame-$i'));
      }
      await open('B', 100, 200);
      expect(player.videoSizeForFrame('frame-0', windowKey: 'frame-0'), (0, 0));
      expect(player.videoSizeForFrame('frame-1', windowKey: 'frame-1'), (
        401,
        200,
      ));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => OfficialPlayer.releaseVideoFrame('frame-$i'),
        );
      }
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'retained layout is available before decode and follows window fit',
    (tester) async {
      Future<void> layout(
        BoxFit fit, {
        bool flipX = false,
        bool flipY = false,
      }) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(devicePixelRatio: 2),
              child: Center(
                child: SizedBox(
                  width: 300,
                  height: 300,
                  child: OfficialVideo(
                    player: player,
                    frameKey: 'A',
                    windowKey: 'page-A',
                    fit: fit,
                    flipX: flipX,
                    flipY: flipY,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      await layout(BoxFit.cover);
      final state = tester.state(find.byType(PlatformViewLink));
      var update = calls.lastWhere((c) => c.method == 'frameViewport');
      expect(update.arguments, {
        'session': 7,
        'windowKey': 'page-A',
        'frameKey': 'A',
        'frameLayout': [2.0, 1.0, 0.0, 0.0, 0.0],
      });
      expect(calls.where((c) => c.method == 'viewport'), isEmpty);
      await layout(BoxFit.contain);
      expect(tester.state(find.byType(PlatformViewLink)), same(state));
      update = calls.lastWhere((c) => c.method == 'frameViewport');
      expect(update.arguments['frameLayout'], [1.0, 1.0, 0.0, 0.0, 1.0]);
      for (final (x, y) in [
        (true, false),
        (true, true),
        (false, true),
        (false, false),
      ]) {
        await layout(BoxFit.contain, flipX: x, flipY: y);
        expect(tester.state(find.byType(PlatformViewLink)), same(state));
        final mirrored = calls.lastWhere((c) => c.method == 'frameViewport');
        expect(mirrored.arguments['frameLayout'], [
          x ? -1.0 : 1.0,
          y ? -1.0 : 1.0,
          0.0,
          0.0,
          1.0,
        ]);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'native surface fit uses display geometry and preserves its identity',
    (tester) async {
      await messenger.handlePlatformMessage(
        events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          'session': 7,
          'event': 'prepared',
        }),
        (_) {},
      );
      await tester.pump();
      Future<Rect> layout(
        BoxFit fit, {
        double? ratio,
        String owner = 'page-A',
        String? window,
        Alignment alignment = Alignment.center,
      }) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(devicePixelRatio: 2),
              child: Center(
                child: SizedBox(
                  width: 300,
                  height: 300,
                  child: OfficialVideo(
                    player: player,
                    frameKey: owner,
                    windowKey: window,
                    fit: fit,
                    aspectRatio: ratio,
                    alignment: alignment,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        return tester.getRect(find.byType(PlatformViewLink));
      }

      final contain = await layout(BoxFit.contain);
      expect(
        calls
            .lastWhere((c) => c.method == 'viewport')
            .arguments['preserveAspect'],
        true,
      );
      final state = tester.state(find.byType(PlatformViewLink));
      expect(contain.size, const Size(300, 150));
      expect((await layout(BoxFit.cover)).size, const Size(300, 300));
      expect(
        calls
            .lastWhere((c) => c.method == 'viewport')
            .arguments['preserveAspect'],
        false,
      );
      expect((await layout(BoxFit.fill)).size, const Size(300, 300));
      expect(
        calls
            .lastWhere((c) => c.method == 'viewport')
            .arguments['preserveAspect'],
        false,
      );
      expect((await layout(BoxFit.fitWidth)).size, const Size(300, 150));
      expect((await layout(BoxFit.fitHeight)).size, const Size(300, 300));
      expect((await layout(BoxFit.none)).size, const Size(300, 200));
      expect((await layout(BoxFit.scaleDown)).size, const Size(300, 150));
      expect(
        (await layout(BoxFit.contain, ratio: 4 / 3)).size,
        const Size(300, 225),
      );
      expect(
        calls
            .lastWhere((c) => c.method == 'viewport')
            .arguments['preserveAspect'],
        false,
      );
      expect(
        (await layout(BoxFit.contain, ratio: 16 / 9)).size,
        const Size(300, 168.75),
      );
      expect(tester.state(find.byType(PlatformViewLink)), same(state));
      final top = await layout(BoxFit.contain, alignment: Alignment.topCenter);
      expect(top.top, contain.top - 75);
      await tester.runAsync(
        () => messenger.handlePlatformMessage(
          events.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            'session': 7,
            'event': 'state',
            'position': 0,
            'duration': 1000,
            'playing': false,
            'speed': 1,
            'width': 100,
            'height': 50,
            'bufferedPercent': 100,
          }),
          (_) {},
        ),
      );
      await tester.pump();
      expect((await layout(BoxFit.scaleDown)).size, const Size(100, 50));
      Future<void> open(String owner, {String? window}) async {
        await tester.runAsync(() async {
          final ready = player.openSource(
            NetworkSource(
              videoSource: 'https://example.invalid/video',
              audioSource: null,
            ),
            userAgent: '',
            referer: '',
            audioOnly: false,
            frameKey: owner,
            windowKey: window,
          );
          await Future<void>.delayed(Duration.zero);
          final load = calls
              .lastWhere((c) => c.method == 'open')
              .arguments['load'];
          await messenger.handlePlatformMessage(
            events.name,
            const StandardMethodCodec().encodeSuccessEnvelope({
              'session': 7,
              'load': load,
              'event': 'prepared',
            }),
            (_) {},
          );
          await ready;
        });
        await tester.pump();
      }

      await open('page-A');
      await layout(BoxFit.contain);
      final previous = tester.state(find.byType(PlatformViewLink));
      // A selected episode can still be waiting for its URL.
      await layout(BoxFit.contain, owner: 'page-B');
      expect(tester.state(find.byType(PlatformViewLink)), same(previous));
      await open('page-B');
      expect(
        tester.state(find.byType(PlatformViewLink)),
        isNot(same(previous)),
      );
      await open('route-A/media-1', window: 'route-A');
      await layout(BoxFit.contain, owner: 'route-A/media-1', window: 'route-A');
      await tester.runAsync(
        () => messenger.handlePlatformMessage(
          events.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            'session': 7,
            'event': 'video_size',
            'width': 100,
            'height': 200,
          }),
          (_) {},
        ),
      );
      await tester.pump();
      final samePage = tester.state(find.byType(PlatformViewLink));
      final portrait = tester.getRect(find.byType(PlatformViewLink));
      expect(portrait.size, const Size(150, 300));
      await open('route-A/media-2', window: 'route-A');
      final pending = await layout(
        BoxFit.contain,
        owner: 'route-A/media-2',
        window: 'route-A',
      );
      expect(
        pending,
        portrait,
        reason: 'unknown new dimensions keep old frame geometry',
      );
      expect(tester.state(find.byType(PlatformViewLink)), same(samePage));
      await tester.runAsync(
        () => messenger.handlePlatformMessage(
          events.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            'session': 7,
            'event': 'video_size',
            'width': 200,
            'height': 100,
          }),
          (_) {},
        ),
      );
      await tester.pump();
      expect(
        tester.getRect(find.byType(PlatformViewLink)).size,
        const Size(300, 150),
      );
      await open('route-B/media-2', window: 'route-B');
      await layout(BoxFit.contain, owner: 'route-B/media-2', window: 'route-B');
      expect(
        tester.getRect(find.byType(PlatformViewLink)).size,
        const Size(300, 168.75),
      );
      expect(
        tester.state(find.byType(PlatformViewLink)),
        isNot(same(samePage)),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
