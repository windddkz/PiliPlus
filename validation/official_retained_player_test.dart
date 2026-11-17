import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const commands = MethodChannel('piliplus/official_player');
  const events = MethodChannel('piliplus/official_player/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final saved = <(String, int, bool)>[];
  late OfficialPlayer player;
  var checkpoint = 4500;
  var session = 80;
  var frameCount = 0;
  var previewCount = 0;
  int getLoad() =>
      (calls.lastWhere((c) => c.method == 'open').arguments as Map)['load']
          as int;
  Map getOpen() => calls.lastWhere((c) => c.method == 'open').arguments as Map;
  Future<void> emit(Map<String, Object?> value) async {
    await messenger.handlePlatformMessage(
      events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        'session': session,
        'load': getLoad(),
        ...value,
      }),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
  }

  NetworkSource source(String token) => NetworkSource(
    videoSource: 'https://example.invalid/$token',
    audioSource: 'https://example.invalid/$token-audio',
    officialPreloadToken: token,
    videoTrack: DashTrack(
      source: 'https://example.invalid/$token',
      id: 80,
      bandwidth: 1000,
      urls: const [],
    ),
    audioTrack: DashTrack(
      source: 'https://example.invalid/$token-audio',
      id: 30280,
      bandwidth: 100,
      urls: const [],
    ),
  );
  Future<void> open(String token, {int position = 0}) => player.openSource(
    source(token),
    position: Duration(milliseconds: position),
    audioOnly: false,
    userAgent: '',
    referer: '',
    onFirstVideoFrame: () => frameCount++,
    onRetainedVideoPreview: () => previewCount++,
  );
  Future<void> prepare(String token) async {
    final opening = open(token);
    await Future<void>.delayed(Duration.zero);
    await emit({'event': 'prepared'});
    await opening;
  }

  Map<String, Object?> finalCheckpoint(Map origin, int position) => {
    'event': 'retained_checkpoint',
    'load': origin['load'],
    'originSession': origin['session'],
    'originLoad': origin['load'],
    'preloadToken': origin['preloadToken'],
    'preloadScope': origin['preloadScope'],
    'position': position,
  };
  Future<OfficialPlayer> create() async =>
      (await OfficialPlayer.create((reason) => throw StateError(reason)))
        ..onPositionCheckpoint = (token, position, {completed = false}) =>
            saved.add((token, position.inMilliseconds, completed));
  setUp(() async {
    session++;
    calls.clear();
    saved.clear();
    checkpoint = 4500;
    frameCount = 0;
    previewCount = 0;
    messenger
      ..setMockMethodCallHandler(events, (_) async => null)
      ..setMockMethodCallHandler(commands, (call) async {
        calls.add(call);
        return switch (call.method) {
          'availability' => {'available': true},
          'create' => {'session': session},
          'position' => checkpoint,
          _ => null,
        };
      });
    player = await create();
  });
  tearDown(() async {
    await player.dispose();
    messenger
      ..setMockMethodCallHandler(events, null)
      ..setMockMethodCallHandler(commands, null);
  });

  test('retained preview is separate, current and delivered only once', () async {
    await prepare('preview_a');
    final oldLoad = getLoad();
    await prepare('preview_b');
    await emit({'event': 'retained_video_preview', 'load': oldLoad});
    await emit({'event': 'retained_video_preview', 'session': session - 1});
    expect(previewCount, 0);
    await emit({'event': 'retained_video_preview'});
    await emit({'event': 'retained_video_preview'});
    expect(previewCount, 1);
    expect(frameCount, 0);
    expect(player.state.playing, false);
    await emit({'event': 'first_video_frame'});
    expect(frameCount, 1);
  });

  for (final terminal in ['first_video_frame', 'error', 'dispose']) {
    test('retained preview after $terminal cannot reveal the entry', () async {
      await prepare('preview_finished');
      if (terminal == 'dispose') {
        await player.dispose();
      } else {
        await emit({'event': terminal, 'error': 'native_error'});
      }
      await emit({'event': 'retained_video_preview'});
      expect(previewCount, 0);
    });
  }

  test('retained preparation accepts current checkpoint without inventing a seek or frame', () async {
    final opening = open('retained_valid', position: 4500);
    await Future<void>.delayed(Duration.zero);
    await emit({
      'event': 'retained_prepared',
      'target': 4500,
      'position': 4726,
      'duration': 14001,
    });
    await opening;
    expect(player.state.position.inMilliseconds, 4726);
    expect(player.state.duration.inMilliseconds, 14001);
    expect(saved, [('retained_valid', 4726, false)]);
    expect(player.isPreparing, false);
    expect(frameCount, 0);
    expect(calls.where((c) => c.method == 'seek'), isEmpty);
    await emit({'event': 'first_video_frame'});
    expect(frameCount, 1);
    await emit({
      'event': 'retained_prepared',
      'target': 0,
      'position': 1000,
      'duration': 14001,
    });
    expect(player.state.position.inMilliseconds, 4726);
  });

  test('invalid retained replies cannot complete preparation', () async {
    final opening = open('retained_invalid', position: 4500);
    var finished = false;
    unawaited(opening.then((_) => finished = true));
    await Future<void>.delayed(Duration.zero);
    for (final change in <Map<String, Object?>>[
      {'session': session - 1},
      {'load': 0},
      {'load': null},
      {'target': 4400},
      {'position': -1},
      {'position': 14001},
      {'duration': -1},
      {'position': '4726'},
    ]) {
      await emit({
        'event': 'retained_prepared',
        'target': 4500,
        'position': 4726,
        'duration': 14001,
        ...change,
      });
      expect(finished, false);
      expect(player.state.position.inMilliseconds, 4500);
    }
    await emit({
      'event': 'retained_prepared',
      'target': 4500,
      'position': 4726,
      'duration': 14001,
    });
    await opening;
  });

  test(
    'zero-position retention completes and preserves the first frame barrier',
    () async {
      final opening = open('retained_zero');
      await Future<void>.delayed(Duration.zero);
      await emit({
        'event': 'retained_prepared',
        'target': 0,
        'position': 0,
        'duration': 14001,
      });
      await opening;
      expect(frameCount, 0);
      expect(player.state.position, Duration.zero);
    },
  );

  test('replacement passes prior identity and accepts a final old-source checkpoint once', () async {
    await prepare('checkpoint_a');
    final origin = Map.of(getOpen());
    await prepare('checkpoint_b');
    expect(getOpen()['retainPrevious'], true);
    expect(getOpen()['previousLoad'], 1);
    expect(getOpen()['previousPosition'], 4500);
    expect(saved, [('checkpoint_a', 4500, false)]);
    final current = player.state.position;
    await emit(finalCheckpoint(origin, 4726));
    await emit(finalCheckpoint(origin, 4300));
    expect(saved.last, ('checkpoint_a', 4726, false));
    expect(saved.length, 2);
    expect(player.state.position, current);
    final returning = open('checkpoint_a', position: 4726);
    await Future<void>.delayed(Duration.zero);
    expect(getOpen()['resumeFromCheckpoint'], true);
    await emit({
      'event': 'retained_prepared',
      'target': 4726,
      'position': 4726,
      'duration': 14001,
    });
    await returning;
  });

  for (final (position, allowed) in [
    (4500, true),
    (4726, true),
    (4501, false),
  ]) {
    test('settled reply preserves exact departure target $position: $allowed', () async {
      final token = 'settled_alias_$position';
      await prepare(token);
      final origin = Map.of(getOpen());
      await prepare('${token}_next');
      // The page captured its target before the native pause finished settling.
      await emit(finalCheckpoint(origin, 4726));
      final returning = open(token, position: position);
      await Future<void>.delayed(Duration.zero);
      final resume = getOpen()['resumeFromCheckpoint'];
      await emit({
        'event': 'retained_prepared',
        'target': position,
        'position': 4726,
        'duration': 14001,
      });
      await returning;
      expect(resume, allowed);
    });
  }

  test('a later departure replaces both previous resume targets', () async {
    await prepare('alias_revisit');
    var origin = Map.of(getOpen());
    await prepare('alias_other');
    await emit(finalCheckpoint(origin, 4726));
    await prepare('alias_revisit');
    origin = Map.of(getOpen());
    checkpoint = 9000;
    await prepare('alias_other_again');
    await emit(finalCheckpoint(origin, 9200));
    final returning = open('alias_revisit', position: 4500);
    await Future<void>.delayed(Duration.zero);
    final resume = getOpen()['resumeFromCheckpoint'];
    await emit({
      'event': 'retained_prepared',
      'target': 4500,
      'position': 4500,
      'duration': 14001,
    });
    await returning;
    expect(resume, false);
  });

  test(
    'new visit rejects an older visit checkpoint for the same video',
    () async {
      await prepare('new_visit_a');
      final origin = Map.of(getOpen());
      await prepare('new_visit_b');
      await prepare('new_visit_a');
      saved.clear();
      await emit(finalCheckpoint(origin, 4999));
      expect(saved, isEmpty);
      final seek = player.seek(const Duration(seconds: 6));
      await Future<void>.delayed(Duration.zero);
      await emit({
        'event': 'retained_prepared',
        'target': 0,
        'position': 4500,
        'duration': 14001,
      });
      await emit({
        'event': 'seek_complete',
        'target': 6000,
        'position': 6000,
        'duration': 14001,
        'accurate': true,
        'timedOut': false,
      });
      await seek;
      expect(player.state.position.inMilliseconds, 6000);
    },
  );

  test(
    'wrong scope, token or originating session cannot change a bookmark',
    () async {
      await prepare('identity_a');
      final origin = Map.of(getOpen());
      await prepare('identity_b');
      saved.clear();
      for (final change in [
        {'preloadScope': 'wrong'},
        {'preloadToken': 'wrong'},
        {'originSession': session - 1},
        {'originLoad': 99},
        {'position': -1},
      ]) {
        await emit({...finalCheckpoint(origin, 4726), ...change});
      }
      expect(saved, isEmpty);
      await emit(finalCheckpoint(origin, 4726));
      expect(saved, [('identity_a', 4726, false)]);
    },
  );

  test(
    'account invalidation rejects pending checkpoints and disables reuse',
    () async {
      await prepare('account_a');
      final origin = Map.of(getOpen());
      OfficialPlayer.invalidatePreloads(cacheScope: 'different_account');
      await Future<void>.delayed(Duration.zero);
      saved.clear();
      await emit(finalCheckpoint(origin, 4726));
      expect(saved, isEmpty);
      await prepare('account_b');
      expect(getOpen()['retainPrevious'], false);
      expect(getOpen()['resumeFromCheckpoint'], false);
    },
  );

  test(
    'disposal carries its checkpoint and completion prohibits retention',
    () async {
      await prepare('dispose_a');
      await player.dispose();
      final closing =
          calls.lastWhere((c) => c.method == 'dispose').arguments as Map;
      expect(closing['retain'], true);
      expect(closing['load'], 1);
      expect(closing['position'], 4500);
      player = await create();
      await prepare('completed_a');
      await emit({'event': 'completed'});
      await player.dispose();
      final completed =
          calls.lastWhere((c) => c.method == 'dispose').arguments as Map;
      expect(completed['retain'], false);
      expect(completed['position'], 0);
      expect(saved.last, ('completed_a', 0, true));
    },
  );

  test(
    'a new frontend accepts only the registered old native session checkpoint',
    () async {
      await prepare('cross_session_a');
      final origin = Map.of(getOpen());
      await player.dispose();
      session++;
      player = await create();
      await prepare('cross_session_b');
      saved.clear();
      await emit(finalCheckpoint(origin, 4726));
      expect(saved, [('cross_session_a', 4726, false)]);
      expect(player.state.position, Duration.zero);
    },
  );

  test('account change during the native position reply rejects the old checkpoint', () async {
    await prepare('pending_account_a');
    final reply = Completer<int>();
    messenger.setMockMethodCallHandler(commands, (call) async {
      calls.add(call);
      return call.method == 'position' ? reply.future : null;
    });
    final opening = open('pending_account_b');
    await Future<void>.delayed(Duration.zero);
    OfficialPlayer.invalidatePreloads(cacheScope: 'pending_changed_account');
    reply.complete(4700);
    await Future<void>.delayed(Duration.zero);
    expect(saved, isEmpty);
    expect(getOpen()['retainPrevious'], false);
    await emit({'event': 'prepared'});
    await opening;
  });

  test('retained preparation after disposal cannot revive playback', () async {
    final opening = open('disposed_restore', position: 4500);
    final failure = expectLater(opening, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    await player.dispose();
    await emit({
      'event': 'retained_prepared',
      'target': 4500,
      'position': 4726,
      'duration': 14001,
    });
    await failure;
    expect(saved, isEmpty);
    expect(frameCount, 0);
  });

  test('bounded checkpoint ownership rejects entries displaced by thirty newer sources', () async {
    await prepare('bounded_first');
    final origin = Map.of(getOpen());
    for (var i = 0; i < 30; i++) {
      await prepare('bounded_$i');
    }
    saved.clear();
    await emit(finalCheckpoint(origin, 4726));
    expect(saved, isEmpty);
  });
}
