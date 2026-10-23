import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/play_pause_btn.dart';

class _Player extends PlatformPlayer {
  _Player() : super(configuration: const PlayerConfiguration());

  void playing(bool value) {
    state.playing = value;
    playingController.add(value);
  }
}

class _Controller implements PlPlayerController {
  @override
  final _Player videoPlayerController = _Player();

  @override
  Future<void> onDoubleTapCenter() async =>
      videoPlayerController.playing(!videoPlayerController.state.playing);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'play button semantics follow playback without parent rebuilding',
    (
      tester,
    ) async {
      final controls = _Controller();
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayOrPauseButton(plPlayerController: controls),
        ),
      );
      expect(find.bySemanticsLabel('播放'), findsOneWidget);
      await tester.tap(find.byType(PlayOrPauseButton));
      await tester.pumpAndSettle();
      expect(controls.videoPlayerController.state.playing, isTrue);
      expect(find.bySemanticsLabel('暂停'), findsOneWidget);
      controls.videoPlayerController.playing(false);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('播放'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      controls.videoPlayerController.playing(true);
      await tester.pump();
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await controls.videoPlayerController.dispose();
    },
  );
}
