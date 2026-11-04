"""Run the production completion and double-tap methods before/after preparation."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "lib/plugin/pl_player/controller.dart").read_text()
start = source.index("  bool get isCompleted =>")
end = source.index("  final RxBool mountSeekBackwardButton", start)
methods = source[start:end]
fixture = r"""
class PlayerState { bool completed = false; }
class Player {
  final state = PlayerState();
  Future<void> seek(Duration _) async {
    throw StateError('Direct seek bypassed preparation and source checks');
  }
}
class Controller {
  Player? _videoPlayerController = Player();
  Player? get videoPlayerController => _videoPlayerController;
  int _playerCount = 1, durationInMilliseconds = 0, positionInMilliseconds = 0;
  bool isLive = false, audioFocusPlaying = false;
  int plays = 0, repeats = 0, pauses = 0;
  Future<void> play({bool repeat = false}) async {
    plays++;
    if (repeat) repeats++;
  }
  Future<void> pause() async { pauses++; }
  // METHODS
}
void check(bool value, String message) {
  if (!value) throw StateError(message);
}
Future<void> main() async {
  final c = Controller();
  check(!c.isCompleted, 'Unknown duration was treated as completed');
  await c.onDoubleTapCenter();
  check(c.plays == 1 && c.repeats == 0, 'Loading double tap attempted replay');
  c.durationInMilliseconds = 10000;
  c.positionInMilliseconds = 5000;
  check(!c.isCompleted, 'Middle of video treated as completed');
  c.positionInMilliseconds = 9970;
  check(c.isCompleted, 'Known near-end position lost replay');
  await c.onDoubleTapCenter();
  check(c.repeats == 1, 'Replay did not use the controller playback path');
  c.positionInMilliseconds = 0;
  c._videoPlayerController!.state.completed = true;
  check(c.isCompleted, 'Backend completion ignored');
  c.isLive = true;
  c.audioFocusPlaying = true;
  await c.onDoubleTapCenter();
  check(c.pauses == 1 && c.repeats == 1, 'Live playback attempted replay');
  c._videoPlayerController = null;
  c.durationInMilliseconds = c.positionInMilliseconds = 0;
  check(!c.isCompleted, 'Missing backend treated as completed');
  final count = c.plays + c.pauses;
  await c.onDoubleTapCenter();
  check(c.plays + c.pauses == count, 'Tap acted on a disposed backend');
  print('Completion and double-tap boundaries passed');
}
"""
with tempfile.TemporaryDirectory(prefix="pili-completion-") as directory:
    harness = Path(directory) / "check.dart"
    harness.write_text(fixture.replace("  // METHODS", methods))
    subprocess.run(["dart", str(harness)], check=True)
