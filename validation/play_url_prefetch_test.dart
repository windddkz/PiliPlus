import 'dart:async';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/play_url_prefetch.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:flutter_test/flutter_test.dart';

PlayUrlModel fixture({String? url, int position = 0}) => PlayUrlModel.fromJson({
  'last_play_time': position,
  if (url != null)
    'durl': [
      {'url': url},
    ],
}, retainSnapshot: true);

void main() {
  const key = (bvid: 'BV-test', cid: 1, tryLook: false, voiceBalance: true);
  late Object account;
  late DateTime now;
  late PlayUrlPrefetch cache;
  setUp(() {
    account = Object();
    now = DateTime.utc(2026);
    cache = PlayUrlPrefetch(now: () => now);
  });

  test('end or stale history starts at zero before media preloading', () async {
    final model = PlayUrlModel.fromJson({
      'timelength': 154180,
      'last_play_time': 271000,
    }, retainSnapshot: true);
    expect(model.lastPlayTime, 0);
    cache.remember(account, key, model);
    expect((await cache.retain(account, key))!.lastPlayTime, 0);
    for (final position in [154180, 271000, 150000]) {
      cache.recordPosition(account, model.officialPreloadToken!, position);
      final expected = position < 154180 ? position : 0;
      expect((await cache.take(account, key))!.lastPlayTime, expected);
      expect((await cache.retain(account, key))!.lastPlayTime, expected);
    }
  });

  test('unknown duration preserves history until duration is available', () {
    final model = fixture(position: 271000);
    expect(model.lastPlayTime, 271000);
    model.timeLength = 0;
    expect(model.lastPlayTime, 271000);
    model.timeLength = 154180;
    expect(model.lastPlayTime, 0);
    model.lastPlayTime = -1;
    expect(model.lastPlayTime, 0);
  });

  test(
    'restart restores the last watched part without restoring media URLs',
    () async {
      List<List<Object>>? saved;
      PlayUrlPrefetch create() => PlayUrlPrefetch(
        now: () => now,
        readPlayback: (owner) => identical(owner, account) ? saved : null,
        writePlayback: (_, rows) async => saved = rows,
      );
      cache = create();
      final model = fixture();
      cache
        ..remember(account, key, model)
        ..recordPosition(account, model.officialPreloadToken!, 123456);
      await cache.flushPlayback(account);
      cache = create();
      expect(cache.latestPlayback(account, key.bvid), (
        cid: 1,
        position: 123456,
      ));
      expect(await cache.take(account, key), isNull);
      expect(cache.latestPlayback(Object(), key.bvid), isNull);
      cache
        ..remember(account, key, model)
        ..recordPosition(
          account,
          model.officialPreloadToken!,
          0,
          completed: true,
        );
      await cache.flushPlayback(account);
      cache = create();
      expect(cache.latestPlayback(account, key.bvid), (cid: 1, position: 0));
      now = now.add(PlayUrlPrefetch.lifetime);
      expect(create().latestPlayback(account, key.bvid), isNull);
    },
  );

  test('restore filters corrupt, future and expired rows and rejects oversized snapshots', () {
    final stamp = now.millisecondsSinceEpoch;
    final rows = <Object?>[
      ['BV-good', 2, 9000, stamp],
      ['BV-negative', 2, -1, stamp],
      ['BV-zero', 0, 100, stamp],
      ['', 2, 100, stamp],
      ['BV-future', 2, 100, stamp + 1],
      ['BV-expired', 2, 100, stamp - PlayUrlPrefetch.lifetime.inMilliseconds],
      ['BV-type', '2', 100, stamp],
      null,
    ];
    cache = PlayUrlPrefetch(now: () => now, readPlayback: (_) => rows);
    expect(cache.latestPlayback(account, 'BV-good'), (cid: 2, position: 9000));
    for (final name in [
      'BV-negative',
      'BV-zero',
      '',
      'BV-future',
      'BV-expired',
      'BV-type',
    ]) {
      expect(cache.latestPlayback(account, name), isNull);
    }
    final oversized = PlayUrlPrefetch(
      readPlayback: (_) =>
          List.filled(PlayUrlPrefetch.capacity + 1, rows.first),
      now: () => now,
    );
    expect(oversized.latestPlayback(account, 'BV-good'), isNull);
  });

  test('failed persistence retries and overlapping flushes keep the latest position', () async {
    var fail = true;
    var calls = 0;
    final blocked = Completer<void>();
    final writes = <List<List<Object>>>[];
    cache = PlayUrlPrefetch(
      now: () => now,
      writePlayback: (_, rows) async {
        calls++;
        if (fail) throw StateError('disk unavailable');
        if (calls == 2) await blocked.future;
        writes.add(rows);
      },
    );
    final model = fixture();
    cache
      ..remember(account, key, model)
      ..recordPosition(account, model.officialPreloadToken!, 1000);
    await expectLater(cache.flushPlayback(account), throwsStateError);
    fail = false;
    final first = cache.flushPlayback(account);
    cache.recordPosition(account, model.officialPreloadToken!, 2000);
    final second = cache.flushPlayback(account);
    blocked.complete();
    await Future.wait([first, second]);
    expect(writes.map((r) => r.single[2]), [1000, 2000]);
    await cache.flushPlayback(account);
    expect(calls, 3);
  });

  test(
    'paused history stays available in memory but is never persisted later',
    () async {
      List<List<Object>>? saved;
      cache = PlayUrlPrefetch(
        now: () => now,
        writePlayback: (_, rows) async {
          saved = rows;
        },
      );
      final model = fixture();
      cache
        ..remember(account, key, model)
        ..recordPosition(
          account,
          model.officialPreloadToken!,
          9000,
          persist: false,
        );
      expect(cache.latestPlayback(account, key.bvid), (cid: 1, position: 9000));
      await cache.flushPlayback(account);
      expect(saved, isEmpty);
      cache.recordPosition(account, model.officialPreloadToken!, 10000);
      await cache.flushPlayback(account);
      expect(saved!.single[2], 10000);
    },
  );

  test(
    'account switch during a save cannot overwrite the next account history',
    () async {
      final blocked = Completer<void>();
      final other = Object();
      final owners = <Object>[];
      final writes = <List<List<Object>>>[];
      cache = PlayUrlPrefetch(
        now: () => now,
        writePlayback: (owner, rows) async {
          if (identical(owner, account)) await blocked.future;
          owners.add(owner);
          writes.add(rows);
        },
      );
      final old = fixture();
      cache
        ..remember(account, key, old)
        ..recordPosition(account, old.officialPreloadToken!, 1000);
      final first = cache.flushPlayback(account);
      final next = fixture();
      cache
        ..remember(other, key, next)
        ..recordPosition(other, next.officialPreloadToken!, 5000);
      final second = cache.flushPlayback(other);
      blocked.complete();
      await Future.wait([first, second]);
      expect(owners, [account, other]);
      expect(writes.map((r) => r.single[2]), [1000, 5000]);
      expect(cache.latestPlayback(other, key.bvid), (cid: 1, position: 5000));
      expect(cache.latestPlayback(account, key.bvid), isNull);
    },
  );
  test(
    'expired media URL refresh preserves the actual playback position',
    () async {
      final deadline =
          now.add(const Duration(seconds: 25)).millisecondsSinceEpoch ~/ 1000;
      await cache.preload(
        account,
        key,
        () async => Success(
          fixture(
            url: 'https://media.invalid/part?deadline=$deadline',
          ),
        ),
      );
      final played = (await cache.take(account, key))!;
      cache.recordPosition(account, played.officialPreloadToken!, 180000);
      now = now.add(const Duration(seconds: 20));
      expect(await cache.retain(account, key), isNull);
      await cache.preload(
        account,
        key,
        () async => Success(fixture(position: 9000)),
      );
      expect((await cache.take(account, key))!.lastPlayTime, 180000);
    },
  );

  test('only actual playback changes the most recently watched part', () async {
    final second = (bvid: key.bvid, cid: 2, tryLook: false, voiceBalance: true);
    cache.remember(account, key, fixture(position: 1000));
    final first = (await cache.take(account, key))!;
    cache
      ..recordPosition(account, first.officialPreloadToken!, 120000)
      ..remember(account, second, fixture(position: 9000));
    expect(cache.latestPlayback(account, key.bvid), (cid: 1, position: 120000));
    final next = (await cache.take(account, second))!;
    cache.recordPosition(account, next.officialPreloadToken!, 240000);
    await cache.retain(account, key, initialPosition: 1000);
    await cache.take(account, key);
    cache.remember(account, key, fixture(position: 1000));
    expect(cache.latestPlayback(account, key.bvid), (cid: 2, position: 240000));
    cache.recordPosition(account, 'unknown-or-replaced-token', 1);
    expect(cache.latestPlayback(account, key.bvid), (cid: 2, position: 240000));
    cache.recordPosition(
      account,
      next.officialPreloadToken!,
      240000,
      completed: true,
    );
    expect(cache.latestPlayback(account, key.bvid), (cid: 2, position: 0));
    expect(
      (await cache.retain(
        account,
        second,
        initialPosition: 9000,
      ))!.lastPlayTime,
      0,
    );
  });

  test('recent parts are account scoped, bounded and expire without access extension', () {
    for (var i = 0; i <= PlayUrlPrefetch.capacity; i++) {
      final item = (
        bvid: 'BV-$i',
        cid: i + 1,
        tryLook: false,
        voiceBalance: true,
      );
      final model = fixture();
      cache
        ..remember(account, item, model)
        ..recordPosition(account, model.officialPreloadToken!, i * 1000);
    }
    expect(cache.latestPlayback(account, 'BV-0'), isNull);
    expect(cache.latestPlayback(account, 'BV-1'), (cid: 2, position: 1000));
    expect(cache.latestPlayback(Object(), 'BV-1'), isNull);
    now = now.add(PlayUrlPrefetch.lifetime - const Duration(seconds: 1));
    expect(cache.latestPlayback(account, 'BV-1'), isNotNull);
    now = now.add(const Duration(seconds: 1));
    expect(cache.latestPlayback(account, 'BV-1'), isNull);
    cache.remember(Object(), key, fixture());
    expect(cache.latestPlayback(account, 'BV-1'), isNull);
  });

  test(
    'actual playback after a long pause renews the viewing record',
    () {
      final model = fixture();
      cache
        ..remember(account, key, model)
        ..recordPosition(account, model.officialPreloadToken!, 10000);
      now = now.add(PlayUrlPrefetch.lifetime);
      expect(cache.latestPlayback(account, key.bvid), isNull);
      cache.recordPosition(account, model.officialPreloadToken!, 11000);
      expect(cache.latestPlayback(account, key.bvid), (
        cid: 1,
        position: 11000,
      ));
    },
  );

  test(
    'completed dimensions are scoped, immutable and do not extend retention',
    () async {
      PlayUrlModel sized(int width, int height) => PlayUrlModel.fromJson({
        'dash': {
          'video': [
            {'id': 80, 'width': width, 'height': height},
          ],
        },
      }, retainSnapshot: true);
      expect(cache.dimensions(account, key.bvid, key.cid), isNull);
      final pending = Completer<LoadingState<PlayUrlModel>>();
      final work = cache.preload(account, key, () => pending.future);
      expect(cache.dimensions(account, key.bvid, key.cid), isNull);
      pending.complete(Success(sized(1080, 1920)));
      await work;
      expect(cache.dimensions(account, key.bvid, key.cid), (
        width: 1080,
        height: 1920,
      ));
      expect(cache.dimensions(Object(), key.bvid, key.cid), isNull);
      expect(cache.dimensions(account, key.bvid, 2), isNull);
      expect(cache.dimensions(account, 'other', key.cid), isNull);
      final taken = (await cache.take(account, key))!;
      taken.dash!.video!.clear();
      expect(cache.dimensions(account, key.bvid, key.cid), (
        width: 1080,
        height: 1920,
      ));
      now = now.add(PlayUrlPrefetch.lifetime - const Duration(seconds: 1));
      expect(cache.dimensions(account, key.bvid, key.cid), isNotNull);
      now = now.add(const Duration(seconds: 1));
      expect(cache.dimensions(account, key.bvid, key.cid), isNull);
      cache.remember(account, key, sized(1920, 1080));
      expect(cache.dimensions(account, key.bvid, key.cid), (
        width: 1920,
        height: 1080,
      ));
      cache.remember(account, key, sized(0, 1080));
      expect(cache.dimensions(account, key.bvid, key.cid), isNull);
    },
  );
  test(
    'history hints align preload and click; local progress wins on return',
    () async {
      await cache.preload(
        account,
        key,
        () async => Success(fixture(position: 9000)),
      );
      expect(
        (await cache.retain(
          account,
          key,
          initialPosition: 120000,
        ))!.lastPlayTime,
        120000,
      );
      final played = (await cache.take(account, key))!;
      expect(played.lastPlayTime, 120000);
      cache.recordPosition(account, played.officialPreloadToken!, 180000);
      expect(
        (await cache.retain(
          account,
          key,
          initialPosition: 120000,
        ))!.lastPlayTime,
        180000,
      );
      expect(cache.playbackPosition(account, key.bvid, key.cid), 180000);
      cache.recordPosition(
        account,
        played.officialPreloadToken!,
        200000,
        completed: true,
      );
      expect(
        (await cache.retain(
          account,
          key,
          initialPosition: 120000,
        ))!.lastPlayTime,
        0,
      );
      expect(cache.playbackPosition(account, key.bvid, key.cid), 0);
      expect(cache.playbackPosition(Object(), key.bvid, key.cid), isNull);
      now = now.add(PlayUrlPrefetch.lifetime);
      expect(cache.playbackPosition(account, key.bvid, key.cid), isNull);
    },
  );
  test(
    'completed remote history starts at zero despite server resume',
    () async {
      await cache.preload(
        account,
        key,
        () async => Success(fixture(position: 9000)),
      );
      expect(
        (await cache.retain(account, key, initialPosition: 0))!.lastPlayTime,
        0,
      );
      expect((await cache.take(account, key))!.lastPlayTime, 0);
    },
  );
  test(
    'visible candidate retains one response without downloading again',
    () async {
      final model = fixture();
      var loads = 0;
      await cache.preload(account, key, () async {
        loads++;
        return Success(model);
      });
      for (var i = 0; i < 7; i++) {
        now = now.add(const Duration(seconds: 10));
        expect(await cache.retain(account, key), isNot(same(model)));
      }
      expect(loads, 1);
      now = now.add(PlayUrlPrefetch.lifetime);
      expect(await cache.retain(account, key), isNull);
      expect(await cache.take(account, key), isNull);
    },
  );
  test('retention never revives an expired URL or crosses accounts', () async {
    final deadline =
        now.add(const Duration(seconds: 25)).millisecondsSinceEpoch ~/ 1000;
    final model = fixture(url: 'https://media.invalid/a?deadline=$deadline');
    await cache.preload(account, key, () async => Success(model));
    now = now.add(const Duration(seconds: 10));
    expect(await cache.retain(account, key), isNot(same(model)));
    now = now.add(const Duration(seconds: 10));
    expect(await cache.retain(account, key), isNull);
    expect(await cache.take(account, key), isNull);
    await cache.preload(account, key, () async => Success(fixture()));
    expect(await cache.retain(Object(), key), isNull);
  });
  test(
    'concurrent readers keep independent models and retain the entry',
    () async {
      final model = fixture();
      await cache.preload(account, key, () async => Success(model));
      final retained = cache.retain(account, key);
      final taken = cache.take(account, key);
      expect(await retained, isNotNull);
      expect(await taken, isNot(same(model)));
      expect(await cache.take(account, key), isNotNull);
    },
  );
  test('retention cannot claim an unfinished request', () async {
    final ready = Completer<LoadingState<PlayUrlModel>>();
    final loading = cache.preload(account, key, () => ready.future);
    expect(await cache.retain(account, key), isNull);
    ready.complete(Success(fixture()));
    await loading;
    expect(await cache.retain(account, key), isNotNull);
  });
  test(
    'in-flight response supports multiple isolated consumers and one load',
    () async {
      final ready = Completer<LoadingState<PlayUrlModel>>();
      var calls = 0;
      Future<LoadingState<PlayUrlModel>> load() {
        calls++;
        return ready.future;
      }

      final first = cache.preload(account, key, load);
      final duplicate = cache.preload(account, key, load);
      final taken = cache.take(account, key);
      final secondTake = cache.take(account, key);
      final model = fixture(position: 12345);
      ready.complete(Success(model));
      final one = await taken;
      final two = await secondTake;
      expect(one?.lastPlayTime, 12345);
      expect(two, isNot(same(one)));
      one!.lastPlayTime = 99;
      expect(two?.lastPlayTime, 12345);
      await Future.wait([first, duplicate]);
      expect(calls, 1);
      expect(await cache.take(account, key), isNotNull);
    },
  );
  test(
    'different account and late response cannot reuse a prior account',
    () async {
      final ready = Completer<LoadingState<PlayUrlModel>>();
      final preload = cache.preload(account, key, () => ready.future);
      final taken = cache.take(account, key);
      expect(await cache.take(Object(), key), isNull);
      ready.complete(Success(fixture()));
      await preload;
      expect(await taken, isNull);
    },
  );
  test('expiry applies both before and after waiting', () async {
    await cache.preload(account, key, () async => Success(fixture()));
    now = now.add(PlayUrlPrefetch.lifetime);
    expect(await cache.take(account, key), isNull);
    final ready = Completer<LoadingState<PlayUrlModel>>();
    final preload = cache.preload(account, key, () => ready.future);
    final taken = cache.take(account, key);
    now = now.add(PlayUrlPrefetch.lifetime);
    ready.complete(Success(fixture()));
    await preload;
    expect(await taken, isNull);
  });
  test('API error and thrown failure allow a fresh retry', () async {
    await cache.preload(account, key, () async => const Error('failed'));
    expect(await cache.take(account, key), isNull);
    await cache.preload(account, key, () => throw StateError('failed'));
    expect(await cache.take(account, key), isNull);
    final model = fixture();
    await cache.preload(account, key, () async => Success(model));
    expect(await cache.take(account, key), isNot(same(model)));
  });
  test(
    'old failure cannot remove a replacement after account change',
    () async {
      final ready = Completer<LoadingState<PlayUrlModel>>();
      final old = cache.preload(account, key, () => ready.future);
      final nextAccount = Object();
      final model = fixture();
      await cache.preload(nextAccount, key, () async => Success(model));
      ready.complete(const Error('old'));
      await old;
      expect(await cache.take(nextAccount, key), isNot(same(model)));
    },
  );
  test('capacity stays bounded without evicting in-flight requests', () async {
    final ready = Completer<LoadingState<PlayUrlModel>>();
    var calls = 0;
    final jobs = <Future<void>>[];
    for (var cid = 1; cid <= 4; cid++) {
      jobs.add(
        cache.preload(
          account,
          (bvid: 'BV-test', cid: cid, tryLook: false, voiceBalance: true),
          () {
            calls++;
            return ready.future;
          },
        ),
      );
    }
    expect(calls, 3);
    ready.complete(Success(fixture()));
    await Future.wait(jobs);
    const fourth = (
      bvid: 'BV-test',
      cid: 4,
      tryLook: false,
      voiceBalance: true,
    );
    await cache.preload(account, fourth, () async => Success(fixture()));
    expect(await cache.take(account, key), isNotNull);
    expect(await cache.take(account, fourth), isNotNull);
  });
  test('cid, login preview and loudness flags must match', () async {
    final model = fixture();
    await cache.preload(account, key, () async => Success(model));
    expect(
      await cache.take(account, (
        bvid: key.bvid,
        cid: 2,
        tryLook: false,
        voiceBalance: true,
      )),
      isNull,
    );
    expect(
      await cache.take(account, (
        bvid: key.bvid,
        cid: 1,
        tryLook: true,
        voiceBalance: true,
      )),
      isNull,
    );
    expect(
      await cache.take(account, (
        bvid: key.bvid,
        cid: 1,
        tryLook: false,
        voiceBalance: false,
      )),
      isNull,
    );
    expect(await cache.take(account, key), isNot(same(model)));
  });
  test('malformed expiry cannot break normal playback fallback', () async {
    final model = fixture(url: 'https://media.invalid/a?deadline=%FF');
    await cache.preload(account, key, () async => Success(model));
    expect(await cache.take(account, key), isNull);
  });
  test('near-expired media URL rejects the complete response', () async {
    final deadline =
        now.add(const Duration(seconds: 4)).millisecondsSinceEpoch ~/ 1000;
    final model = fixture(url: 'https://media.invalid/a?deadline=$deadline');
    await cache.preload(account, key, () async => Success(model));
    expect(await cache.take(account, key), isNull);
  });
  test(
    'clock reversal and replacement login identity invalidate cached data',
    () async {
      await cache.preload(account, key, () async => Success(fixture()));
      now = now.subtract(const Duration(seconds: 1));
      expect(await cache.take(account, key), isNull);
      await cache.preload(account, key, () async => Success(fixture()));
      expect(await cache.take(Object(), key), isNull);
    },
  );
  test(
    'bounded snapshots evict oldest, even when accessed repeatedly',
    () async {
      await cache.preload(account, key, () async => Success(fixture()));
      for (var cid = 2; cid <= PlayUrlPrefetch.capacity + 1; cid++) {
        await cache.preload(account, (
          bvid: 'BV-test',
          cid: cid,
          tryLook: false,
          voiceBalance: true,
        ), () async => Success(fixture()));
      }
      expect(await cache.take(account, key), isNull);
      const last = (
        bvid: 'BV-test',
        cid: PlayUrlPrefetch.capacity + 1,
        tryLook: false,
        voiceBalance: true,
      );
      expect(await cache.retain(account, last), isNotNull);
      now = now.add(PlayUrlPrefetch.lifetime);
      expect(await cache.retain(account, last), isNull);
    },
  );
  test(
    'track and nested metadata mutations cannot escape a playback copy',
    () async {
      final raw = {
        'dash': {
          'video': [
            {
              'id': 80,
              'baseUrl': 'https://media.invalid/v',
              'segment_base': {'index_range': '1-2'},
            },
          ],
          'audio': [
            {'id': 30280, 'baseUrl': 'https://media.invalid/a'},
          ],
        },
      };
      await cache.preload(
        account,
        key,
        () async => Success(PlayUrlModel.fromJson(raw, retainSnapshot: true)),
      );
      final first = (await cache.take(account, key))!;
      first.dash!.video!.single.segmentBase!['index_range'] = 'broken';
      first.dash!.audio!.clear();
      first.dash!.video!.clear();
      final second = (await cache.take(account, key))!;
      expect(second.dash!.video!.single.segmentBase!['index_range'], '1-2');
      expect(second.dash!.audio, hasLength(1));
      expect(second.officialPreloadToken, first.officialPreloadToken);
    },
  );
  test('active playback keeps its snapshot until idle expiry', () async {
    final model = fixture();
    cache.remember(account, key, model);
    final token = model.officialPreloadToken!;
    for (var minute = 5; minute <= 30; minute += 5) {
      now = now.add(const Duration(minutes: 5));
      cache.recordPosition(account, token, minute * 60000);
    }
    expect((await cache.take(account, key))?.lastPlayTime, 1800000);
    now = now.add(PlayUrlPrefetch.lifetime);
    expect(await cache.take(account, key), isNull);
  });

  test('a full watched history still admits the next page window', () async {
    PlayUrlKey item(int i) =>
        (bvid: 'BV-$i', cid: i + 2, tryLook: false, voiceBalance: true);
    for (var i = 0; i < PlayUrlPrefetch.capacity; i++) {
      cache.remember(account, item(i), fixture(position: i * 1000));
    }
    for (var i = 0; i < 64; i++) {
      await cache.preload(
        account,
        item(PlayUrlPrefetch.capacity + i),
        () async => Success(fixture()),
      );
    }
    for (var i = 0; i < 64; i++) {
      expect(
        await cache.retain(account, item(PlayUrlPrefetch.capacity + i)),
        isNotNull,
      );
    }
    expect(
      (await cache.retain(
        account,
        item(PlayUrlPrefetch.capacity - 1),
      ))?.lastPlayTime,
      (PlayUrlPrefetch.capacity - 1) * 1000,
    );
    expect(await cache.retain(account, item(0)), isNull);
  });

  for (final cold in [true, false]) {
    test(
      'clicked snapshot survives capacity before progress arrives (cold: $cold)',
      () async {
        final model = fixture(position: 12000);
        if (cold) {
          cache.remember(account, key, model);
        } else {
          await cache.preload(account, key, () async => Success(model));
          expect(await cache.take(account, key), isNotNull);
        }
        for (var i = 0; i < PlayUrlPrefetch.capacity + 5; i++) {
          await cache.preload(
            account,
            (bvid: 'BV-$i', cid: i + 2, tryLook: false, voiceBalance: true),
            () async => Success(fixture()),
          );
        }
        expect((await cache.retain(account, key))?.lastPlayTime, 12000);
        expect(
          (await cache.retain(account, key))?.officialPreloadToken,
          model.officialPreloadToken,
        );
      },
    );
  }

  test('new recommendations preserve watched positions and recently retained candidates', () async {
    final played = fixture();
    cache
      ..remember(account, key, played)
      ..recordPosition(account, played.officialPreloadToken!, 30000);
    PlayUrlKey candidate(int i) =>
        (bvid: 'BV-$i', cid: i + 2, tryLook: false, voiceBalance: true);
    for (var i = 0; i < PlayUrlPrefetch.capacity - 1; i++) {
      await cache.preload(
        account,
        candidate(i),
        () async => Success(fixture()),
      );
    }
    final visible = (await cache.retain(account, candidate(0)))!;
    for (
      var i = PlayUrlPrefetch.capacity;
      i < PlayUrlPrefetch.capacity + 5;
      i++
    ) {
      await cache.preload(
        account,
        candidate(i),
        () async => Success(fixture()),
      );
    }
    expect((await cache.take(account, key))?.lastPlayTime, 30000);
    expect(
      (await cache.take(account, key))?.officialPreloadToken,
      played.officialPreloadToken,
    );
    expect(
      (await cache.retain(account, candidate(0)))?.officialPreloadToken,
      visible.officialPreloadToken,
    );
    expect(await cache.retain(account, candidate(1)), isNull);
    now = now.add(PlayUrlPrefetch.lifetime);
    expect(await cache.take(account, key), isNull);
  });

  test(
    'completion resets resume position while retaining media identity',
    () async {
      final model = fixture();
      cache.remember(account, key, model);
      final token = model.officialPreloadToken!;
      cache.recordPosition(account, token, 21933, completed: true);
      final replay = await cache.take(account, key);
      expect(replay?.lastPlayTime, 0);
      expect(replay?.officialPreloadToken, token);
      cache.recordPosition(account, token, 21933, completed: true);
      expect((await cache.retain(account, key))?.lastPlayTime, 0);
      cache.recordPosition(account, token, 500);
      expect((await cache.take(account, key))?.lastPlayTime, 500);
    },
  );
  test(
    'refills follow the latest played or sought position and completed replay',
    () async {
      final model = fixture();
      cache.remember(account, key, model);
      final token = model.officialPreloadToken!;
      for (final position in [10000, 30000, 3000, 120000]) {
        cache.recordPosition(account, token, position);
        final preload = (await cache.retain(account, key))!;
        expect(preload.lastPlayTime, position);
        expect(preload.officialPreloadToken, token);
        expect((await cache.take(account, key))!.lastPlayTime, position);
      }
      cache.recordPosition(account, token, 120000, completed: true);
      expect((await cache.retain(account, key))!.lastPlayTime, 0);
      expect((await cache.take(account, key))!.lastPlayTime, 0);
    },
  );

  test(
    'cold playback is retained and progress is bound to account and token',
    () async {
      var changes = 0;
      cache = PlayUrlPrefetch(
        now: () => now,
        onAccountChanged: () {
          changes++;
        },
      );
      final original = fixture(position: 500);
      cache.remember(account, key, original);
      final token = original.officialPreloadToken!;
      cache.recordPosition(account, token, 12345);
      expect((await cache.take(account, key))!.lastPlayTime, 12345);
      cache.recordPosition(account, 'another-video', 42);
      expect((await cache.retain(account, key))!.lastPlayTime, 12345);
      final nextAccount = Object();
      cache
        ..remember(nextAccount, key, fixture(position: 400))
        ..recordPosition(nextAccount, token, 99999);
      expect((await cache.take(nextAccount, key))!.lastPlayTime, 400);
      expect(changes, 2);
    },
  );
}
