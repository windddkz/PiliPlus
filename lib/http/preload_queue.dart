import 'dart:async';

/// Page-owned candidates are cheap; only a bounded priority window reaches native IO.
typedef PreloadCandidate = ({String bvid, int cid});

class PreloadQueue {
  PreloadQueue({required this.load, required this.enable, this.window = 64})
    : assert(window > 0);
  final Future<String> Function(PreloadCandidate, int?) load;
  final Future<void> Function(bool, List<PreloadCandidate>, int) enable;
  final int window;
  Object? _owner;
  List<PreloadCandidate> _pending = [];
  Map<PreloadCandidate, int> _positions = {};
  int _revision = 0;
  int _priorityCount = 6;
  bool _running = false;
  bool _enabled = false;
  bool _controlDirty = true;
  List<PreloadCandidate> _candidates = [];
  final _returnCandidates =
      <
        Object,
        ({PreloadCandidate candidate, Future<String> Function()? prepare})
      >{};
  int get candidateCount => _candidates.length;
  bool get hasReturnCandidates => _returnCandidates.isNotEmpty;
  bool isReturnCandidate(PreloadCandidate item) =>
      _returnCandidates.values.any((entry) => entry.candidate == item);
  final Set<PreloadCandidate> _visited = {};

  Iterable<PreloadCandidate> get _orderedCandidates {
    final returns = _returnCandidates.values
        .map((entry) => entry.candidate)
        .toList()
        .reversed;
    return {
      if (returns.isNotEmpty) returns.first,
      ..._candidates.take(_priorityCount),
      ...returns.skip(1),
      ..._candidates.skip(_priorityCount),
    };
  }

  void retainForReturn(
    Object page,
    PreloadCandidate candidate, {
    Future<String> Function()? prepare,
  }) {
    _returnCandidates.remove(page);
    _returnCandidates[page] = (candidate: candidate, prepare: prepare);
    if (_returnCandidates.length > 30) {
      _returnCandidates.remove(_returnCandidates.keys.first);
    }
    _refreshReturns();
  }

  void forgetReturn(Object page) {
    if (_returnCandidates.remove(page) != null) _refreshReturns();
  }

  void clearReturns() {
    if (_returnCandidates.isEmpty) return;
    _returnCandidates.clear();
    _refreshReturns();
  }

  void _refreshReturns() {
    _visited.clear();
    _queue();
  }

  void _queue() {
    _controlDirty = true;
    _pending = _owner == null
        ? []
        : _orderedCandidates
              .take(window)
              .where((item) => !_visited.contains(item))
              .toList();
    ++_revision;
    _run();
  }

  void update(
    Object owner,
    Iterable<PreloadCandidate> candidates, {
    int priorityCount = 6,
    Map<PreloadCandidate, int> positions = const {},
  }) {
    assert(priorityCount >= 0);
    _priorityCount = priorityCount;
    final ordered = _candidates = candidates.toSet().toList();
    if (!identical(_owner, owner)) _visited.clear();
    _positions = {
      for (final item in ordered.take(window))
        if (positions[item] case final position? when position >= 0)
          item: position,
    };
    _owner = owner;
    _queue();
  }

  void refill(
    Object owner,
    Iterable<PreloadCandidate> candidates, {
    int priorityCount = 6,
    Map<PreloadCandidate, int> positions = const {},
  }) {
    _visited.clear();
    update(
      owner,
      candidates,
      priorityCount: priorityCount,
      positions: positions,
    );
  }

  void pause(Object owner) {
    if (!identical(owner, _owner)) return;
    _owner = null;
    _candidates = [];
    _pending = [];
    _positions = {};
    _visited.clear();
    ++_revision;
    _run();
  }

  void _run() {
    if (_running) return;
    _running = true;
    unawaited(
      _drain().whenComplete(() {
        _running = false;
        if (_pending.isNotEmpty) _run();
      }),
    );
  }

  Future<void> _drain() async {
    while (true) {
      final revision = _revision;
      final wanted = _owner != null;
      if (_controlDirty || _enabled != wanted) {
        _controlDirty = false;
        final candidates = wanted
            ? _orderedCandidates.take(window).toList()
            : <PreloadCandidate>[];
        try {
          await enable(
            wanted,
            candidates,
            (_priorityCount + _returnCandidates.length).clamp(
              0,
              candidates.length,
            ),
          );
        } catch (_) {
          _controlDirty = true;
          if (revision != _revision) continue;
          // A later refill can retry this request without spinning on failure.
          _pending = [];
          return;
        }
        _enabled = wanted;
        if (revision != _revision) continue;
      }
      if (!wanted || _pending.isEmpty) return;
      final candidate = _pending.removeAt(0);
      try {
        final prepare = _returnCandidates.values
            .where((entry) => entry.candidate == candidate)
            .lastOrNull
            ?.prepare;
        await (prepare?.call() ?? load(candidate, _positions[candidate]));
      } catch (_) {
        // A page refill retries this optional request; playback remains independent.
      }
      if (revision == _revision) _visited.add(candidate);
    }
  }
}
