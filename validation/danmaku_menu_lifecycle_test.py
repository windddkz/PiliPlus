"""Run the player's actual menu cleanup and CID subscription against stream events."""
from pathlib import Path
import re
import subprocess
import tempfile

source = (
    Path(__file__).resolve().parents[1]
    / "lib/plugin/pl_player/view/view.dart"
).read_text()
cleanup = source[
    source.index("  void _removeDmAction()"):
    source.index("  Widget _dmActionItem(")
]
subscription = re.search(
    r"_cidListener = widget\.videoDetailController\?\.cid\.listen\([\s\S]*?\);",
    source,
)
dispose = source[source.index("  void dispose()"):source.index("  void dispose()") + 1200]
cancel = "_cidListener?.cancel();" if "_cidListener?.cancel();" in dispose else ""
fixture = r"""
import 'dart:async';
class Item { bool suspend = true; }
class OffsetValue { Object? value = Object(); }
class Detail { final cid = StreamController<int>.broadcast(sync: true); }
class WidgetStub { WidgetStub(this.videoDetailController); final Detail? videoDetailController; }
class StateStub {
  StateStub(this.widget);
  final WidgetStub widget;
  StreamSubscription<int>? _cidListener;
  Item? _suspendedDm;
  final _dmOffset = OffsetValue();
  void init() { SUBSCRIBE }
  void dispose() { CANCEL CLEANUP_CALL }
  CLEANUP
}
void check(bool value, String message) { if (!value) throw StateError(message); }
Future<void> main() async {
  final detail = Detail(), original = Item();
  final state = StateStub(WidgetStub(detail))..init();
  state._suspendedDm = original;
  detail.cid.add(196);
  check(state._suspendedDm == null && state._dmOffset.value == null && !original.suspend,
      'switching episode must remove old menu and release its selected danmaku');
  detail.cid.add(195);
  check(state._suspendedDm == null, 'empty menu remains safe on repeated switches');
  final next = Item();
  state._suspendedDm = next;
  state._dmOffset.value = Object();
  detail.cid.add(197);
  check(!next.suspend && state._dmOffset.value == null, 'new selection also clears');
  state.dispose();
  check(!detail.cid.hasListener, 'disposing view must cancel CID subscription');
  detail.cid.add(198);
  await detail.cid.close();
  final live = StateStub(WidgetStub(null))..init();
  live.dispose();
  print('danmaku menu lifecycle checks passed');
}
"""
fixture = (
    fixture.replace("SUBSCRIBE", subscription.group(0) if subscription else "")
    .replace("CANCEL", cancel)
    .replace("CLEANUP_CALL", "_removeDmAction();")
    .replace("CLEANUP", cleanup)
    .replace("videoDetailController?.cid.listen", "videoDetailController?.cid.stream.listen")
)
with tempfile.TemporaryDirectory(prefix="pili-dm-menu-") as temporary:
    harness = Path(temporary) / "check.dart"
    harness.write_text(fixture)
    subprocess.run(["dart", str(harness)], check=True)
