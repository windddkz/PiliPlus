import 'dart:async';

import 'package:PiliPlus/http/preload_queue.dart';
import 'package:flutter_test/flutter_test.dart';

PreloadCandidate candidate(int n) => (bvid: 'BV$n', cid: n);
Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('the adjacent list item follows visible recommendations only on its detail route', () async {
    final submitted = <List<PreloadCandidate>>[];
    final queue = PreloadQueue(
      enable: (_, items, _) async => submitted.add(items),
      load: (_, _) async => 'ready',
    );
    final home = Object(), detail = Object(), nested = Object();
    final list = [candidate(1), candidate(2), candidate(3)];
    void homePage() => queue.refill(home, list, priorityCount: 2);
    void recommendations(Object page) => queue.refill(
      detail,
      [candidate(10), candidate(11), candidate(12)],
      priorityCount: 2,
      listEntry: page,
    );
    homePage();
    await settle();
    queue
      ..rememberListEntry(detail, candidate(1))
      ..pause(home);
    recommendations(detail);
    await settle();
    expect(submitted.last, [
      candidate(10),
      candidate(11),
      candidate(2),
      candidate(12),
    ]);
    recommendations(nested);
    await settle();
    expect(submitted.last, isNot(contains(candidate(2))));
    queue.forgetListEntry(nested);
    recommendations(detail);
    await settle();
    expect(submitted.last, contains(candidate(2)));
    queue.clearReturns();
    recommendations(detail);
    await settle();
    expect(submitted.last, isNot(contains(candidate(2))));
    homePage();
    await settle();
    queue.rememberListEntry(detail, candidate(2));
    recommendations(detail);
    await settle();
    expect(submitted.last, isNot(contains(candidate(3))));
    homePage();
    await settle();
    queue
      ..rememberListEntry(detail, candidate(1))
      ..forgetListEntry(detail);
    recommendations(detail);
    await settle();
    expect(submitted.last, isNot(contains(candidate(2))));
  });

  test(
    'return preparation uses the owning page source and newest duplicate owner',
    () async {
      final prepared = <String>[];
      final queue = PreloadQueue(
        load: (item, _) async {
          prepared.add('default:${item.cid}');
          return 'ready';
        },
        enable: (_, _, _) async {},
      );
      final a = Object(), b = Object(), list = Object();
      var address = 'old';
      queue.retainForReturn(
        a,
        candidate(1),
        prepare: () async {
          prepared.add(address);
          return 'ready';
        },
      );
      address = 'refreshed';
      queue.refill(list, [candidate(1), candidate(2)]);
      await settle();
      expect(prepared, ['refreshed', 'default:2']);
      prepared.clear();
      queue.retainForReturn(
        b,
        candidate(1),
        prepare: () async {
          prepared.add('newest-page');
          return 'ready';
        },
      );
      await settle();
      expect(prepared.first, 'newest-page');
      prepared.clear();
      queue.forgetReturn(b);
      await settle();
      expect(prepared.first, 'refreshed');
      prepared.clear();
      queue.clearReturns();
      await settle();
      expect(prepared, ['default:1', 'default:2']);
      queue.pause(list);
    },
  );

  test('nested return targets survive page replacement and leave on resume or disposal', () async {
    final controls = <List<PreloadCandidate>>[];
    final loaded = <PreloadCandidate>[];
    final queue = PreloadQueue(
      load: (item, _) async {
        loaded.add(item);
        return 'ready';
      },
      enable: (on, items, _) async => controls.add(on ? items : []),
    );
    final a = Object(), b = Object(), c = Object();
    queue.retainForReturn(a, candidate(1));
    await settle();
    expect(loaded, isEmpty, reason: 'a hidden page alone must not enable IO');
    queue.refill(b, [candidate(2), candidate(3)]);
    await settle();
    expect(controls.last, [candidate(1), candidate(2), candidate(3)]);
    queue
      ..retainForReturn(b, candidate(2))
      ..pause(b)
      ..refill(c, [candidate(9), candidate(10)]);
    await settle();
    expect(controls.last, [
      candidate(2),
      candidate(9),
      candidate(10),
      candidate(1),
    ]);
    queue
      ..forgetReturn(b)
      ..refill(b, [candidate(2), candidate(3)]);
    await settle();
    expect(controls.last, [candidate(1), candidate(2), candidate(3)]);
    queue
      ..forgetReturn(a)
      ..pause(b);
    await settle();
    expect(queue.hasReturnCandidates, isFalse);
    expect(controls.last, isEmpty);
  });

  test(
    'return identity keeps exact part and is bounded across account reset',
    () async {
      final controls = <List<PreloadCandidate>>[];
      final queue = PreloadQueue(
        load: (_, _) async => 'ready',
        enable: (_, items, _) async => controls.add(items),
      );
      const sameVideoPart1 = (bvid: 'BV1', cid: 1);
      const sameVideoPart2 = (bvid: 'BV1', cid: 2);
      final owner = Object();
      queue.retainForReturn(owner, sameVideoPart1);
      expect(queue.isReturnCandidate(sameVideoPart1), isTrue);
      expect(queue.isReturnCandidate(sameVideoPart2), isFalse);
      queue.retainForReturn(owner, sameVideoPart2);
      expect(queue.isReturnCandidate(sameVideoPart1), isFalse);
      for (var i = 3; i <= 33; i++) {
        queue.retainForReturn(Object(), candidate(i));
      }
      queue.refill(Object(), const []);
      await settle();
      expect(controls.last.length, 30);
      expect(controls.last.first, candidate(33));
      expect(queue.isReturnCandidate(sameVideoPart2), isFalse);
      queue.clearReturns();
      await settle();
      expect(queue.hasReturnCandidates, isFalse);
      expect(controls.last, isEmpty);
    },
  );

  test('late load cannot restore a cancelled return candidate', () async {
    final pending = Completer<String>();
    final requests = <PreloadCandidate>[];
    final queue = PreloadQueue(
      load: (item, _) {
        requests.add(item);
        return requests.length == 1 ? pending.future : Future.value('ready');
      },
      enable: (_, _, _) async {},
    );
    final a = Object(), b = Object();
    queue
      ..retainForReturn(a, candidate(1))
      ..refill(b, [candidate(2)]);
    await settle();
    queue.forgetReturn(a);
    pending.complete('ready');
    await settle();
    expect(requests, [candidate(1), candidate(2)]);
    expect(queue.hasReturnCandidates, isFalse);
  });

  test('history positions follow the current page and are cleared on ordinary lists', () async {
    final requests = <int?>[];
    final queue = PreloadQueue(
      load: (_, position) async {
        requests.add(position);
        return 'ready';
      },
      enable: (_, _, _) async {},
    );
    final history = Object(), favorites = Object();
    queue.refill(history, [candidate(1)], positions: {candidate(1): 120000});
    await settle();
    queue.refill(favorites, [candidate(1)]);
    await settle();
    queue.pause(favorites);
    await settle();
    queue.refill(history, [candidate(1)], positions: {candidate(1): 0});
    await settle();
    expect(requests, [120000, null, 0]);
    queue.pause(history);
    await settle();
  });

  test(
    'large visible windows keep all visible candidates in the priority tier',
    () async {
      final counts = <int>[];
      final queue = PreloadQueue(
        window: 12,
        enable: (_, items, count) async {
          counts.add(count);
        },
        load: (_, _) async => 'ready',
      );
      final owner = Object();
      queue.refill(owner, List.generate(20, candidate), priorityCount: 10);
      await settle();
      queue.refill(owner, List.generate(2, candidate));
      await settle();
      queue.pause(owner);
      await settle();
      expect(counts, [10, 2, 0]);
    },
  );
  test(
    'page priority order reaches native before any candidates load',
    () async {
      final calls = <String>[];
      final queue = PreloadQueue(
        window: 3,
        enable: (on, items, priorityCount) async =>
            calls.add('control:$on:${items.map((i) => i.cid).join(',')}'),
        load: (item, _) async {
          calls.add('load:${item.cid}');
          return 'ready';
        },
      );
      final home = Object(), detail = Object();
      queue.refill(home, [
        candidate(1),
        candidate(2),
        candidate(3),
        candidate(4),
      ]);
      await settle();
      expect(calls.first, 'control:true:1,2,3');
      calls.clear();
      queue.refill(detail, [candidate(4), candidate(2), candidate(1)]);
      await settle();
      expect(calls, ['control:true:4,2,1', 'load:4', 'load:2', 'load:1']);
      calls.clear();
      queue.refill(home, [candidate(2), candidate(1)]);
      await settle();
      expect(calls.first, 'control:true:2,1');
      queue.pause(home);
      await settle();
      expect(calls.last, 'control:false:');
    },
  );
  test(
    'all candidates enter the queue; IO window is deduplicated and prioritized',
    () async {
      final loaded = <PreloadCandidate>[];
      final controls = <bool>[];
      final queue = PreloadQueue(
        load: (item, _) async {
          loaded.add(item);
          return 'queued';
        },
        enable: (on, candidates, priorityCount) async {
          controls.add(on);
        },
        window: 4,
      );
      final page = Object();
      queue.update(page, [
        candidate(8),
        candidate(8),
        ...List.generate(10, candidate),
      ]);
      await settle();
      expect(queue.candidateCount, 10);
      expect(loaded, [candidate(8), candidate(0), candidate(1), candidate(2)]);
      expect(controls, [true]);
      queue.update(page, [candidate(7), ...List.generate(10, candidate)]);
      await settle();
      expect(loaded.last, candidate(7));
      queue.pause(page);
      await settle();
      expect(controls, [true, true, false]);
      expect(queue.candidateCount, 0);
    },
  );

  test('return refills candidates while late old-page work cannot drain its old queue', () async {
    final ready = Completer<String>();
    final loaded = <PreloadCandidate>[];
    final controls = <bool>[];
    final home = Object(), detail = Object();
    final queue = PreloadQueue(
      load: (item, _) {
        loaded.add(item);
        return loaded.length == 1 ? ready.future : Future.value('ready');
      },
      enable: (on, candidates, priorityCount) async {
        controls.add(on);
      },
    )..update(home, [candidate(1), candidate(2)]);
    await settle();
    queue
      ..pause(home)
      ..update(detail, [candidate(3)])
      ..pause(home);
    ready.complete('queued');
    await settle();
    expect(loaded, [candidate(1), candidate(3)]);
    queue.refill(home, [candidate(2), candidate(1)]);
    await settle();
    expect(loaded, [candidate(1), candidate(3), candidate(2), candidate(1)]);
    queue.pause(home);
    await settle();
    expect(controls.last, false);
  });

  for (final leave in [false, true]) {
    final action = leave ? 'pause' : 'feed';
    test('late control failure preserves a newer $action', () async {
      final pending = Completer<void>();
      final controls = <List<PreloadCandidate>>[];
      final loaded = <PreloadCandidate>[];
      final owner = Object();
      final queue = PreloadQueue(
        enable: (enabled, items, _) {
          controls.add(enabled ? items : []);
          return controls.length == 1 ? pending.future : Future.value();
        },
        load: (item, _) async {
          loaded.add(item);
          return 'queued';
        },
      )..refill(owner, [candidate(1)]);
      if (leave) {
        queue.pause(owner);
      } else {
        queue.refill(owner, [candidate(2)]);
      }
      pending.completeError(StateError('old request failed'));
      await settle();
      final latest = leave ? <PreloadCandidate>[] : [candidate(2)];
      expect(controls, [[candidate(1)], latest]);
      expect(loaded, latest);
    });
  }

  test('failed control does not spin and can be retried on refill', () async {
    var calls = 0, loads = 0;
    final queue = PreloadQueue(
      load: (_, _) async {
        loads++;
        return 'stored';
      },
      enable: (_, candidates, priorityCount) async {
        if (++calls == 1) throw StateError('offline');
      },
    );
    final page = Object();
    queue.update(page, [candidate(1)]);
    await settle();
    expect(calls, 1);
    expect(loads, 0);
    queue.refill(page, [candidate(1)]);
    await settle();
    expect(calls, 2);
    expect(loads, 1);
  });
}
