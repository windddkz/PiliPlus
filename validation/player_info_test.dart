import 'package:PiliPlus/plugin/pl_player/widgets/player_info.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _Player extends PlatformPlayer {
  _Player() : super(configuration: const PlayerConfiguration());
}

void main() {
  test('audio summary separates codec from decoded sample format', () {
    expect(
      audioInfoSummary(
        'flac',
        const AudioParams(
          format: 's32',
          sampleRate: 96000,
          channels: 'stereo',
          channelCount: 2,
        ),
      ),
      'FLAC · 96 kHz · 立体声',
    );
    expect(
      audioInfoSummary(
        '',
        const AudioParams(sampleRate: 44100, channelCount: 6),
      ),
      '44.1 kHz · 6 声道',
    );
    expect(audioInfoSummary(null, const AudioParams()), isEmpty);
  });

  for (final audioOnly in [false, true]) {
    testWidgets('shared information panel, audioOnly=$audioOnly', (
      tester,
    ) async {
      final player = _Player();
      player.state
        ..width = 1920
        ..height = 1080
        ..audioParams = const AudioParams(
          sampleRate: 48000,
          channels: 'stereo',
          format: 's32',
        );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPlayerInfo(
                context,
                player: player,
                audioOnly: audioOnly,
                backendDescription: 'mpv（回退：prepare_timeout）',
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('mpv（回退：prepare_timeout）'), findsOneWidget);
      expect(find.text('48 kHz · 立体声'), findsOneWidget);
      expect(
        find.text('1920 × 1080'),
        audioOnly ? findsNothing : findsOneWidget,
      );
      expect(find.textContaining('AudioParams'), findsNothing);
      expect(find.text('解码后采样格式'), findsNothing);
      await tester.tap(find.text('诊断详情'));
      await tester.pumpAndSettle();
      expect(find.text('解码后采样格式'), findsOneWidget);
      expect(find.text('s32'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('播放信息'), findsNothing);
    });
  }

  testWidgets('official audio mode keeps output and diagnostic information', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const commands = MethodChannel('piliplus/official_player');
    const events = MethodChannel('piliplus/official_player/events');
    messenger
      ..setMockMethodCallHandler(
        commands,
        (call) async => switch (call.method) {
          'availability' => {'available': true},
          'create' => {'session': 7},
          _ => null,
        },
      )
      ..setMockMethodCallHandler(events, (_) async => null);
    final player = await OfficialPlayer.create(
      (reason) => throw StateError(reason),
    );
    addTearDown(() async {
      await player.dispose();
      messenger
        ..setMockMethodCallHandler(commands, null)
        ..setMockMethodCallHandler(events, null);
    });
    player
      ..audioCodec = 'flac'
      ..actualRouteVerified = true
      ..actualRouteType = 8
      ..outputSampleRate = 48000
      ..outputChannels = 2
      ..outputEncoding = 4;
    player.state.audioParams = const AudioParams(
      sampleRate: 96000,
      channels: 'stereo',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showPlayerInfo(context, player: player, audioOnly: true),
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('官方 IJK · 9.14.0'), findsOneWidget);
    expect(find.text('FLAC · 96 kHz · 立体声'), findsOneWidget);
    expect(
      find.textContaining('蓝牙 / 48000 Hz / 2 声道 / PCM float'),
      findsOneWidget,
    );
    expect(find.text('视频'), findsNothing);
    await tester.tap(find.text('诊断详情'));
    await tester.pumpAndSettle();
    expect(find.text('端点策略'), findsOneWidget);
    expect(find.text('响度处理'), findsOneWidget);
  });
}
