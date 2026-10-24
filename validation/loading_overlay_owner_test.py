"""Render the production loading overlay while two routes share a player."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'lib/plugin/pl_player/view/view.dart').read_text()
end = source.index('        /// 点击 快进/快退')
start = re.search(r'(?m)^ +Obx\(\(\) \{\n +if \(plPlayerController\.dataStatus\.loading', source).start()
guard = 'if (widget.showLoadingIndicator)'
previous = source[:start].splitlines(keepends=True)[-1]
if previous.strip() == guard:
    start -= len(previous)
body = source[start:end]
harness = r'''
import 'package:flutter/material.dart' hide Image;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
class Assets { static const buffering = ''; }
class Image {
  static Widget asset(String path, {double? height, int? cacheHeight,
      String? semanticLabel, Color? color}) =>
      SizedBox(key: ValueKey(semanticLabel!), width: 25, height: 25);
}
extension CacheSize on int { int cacheSize(BuildContext context) => this; }
class DurationUtils { static String formatDuration(Object value) => '$value'; }
class Status { bool isPlaying = true; }
class Data { final value = true.obs; bool get loading => value.value; }
class Player {
  final dataStatus = Data(), isBuffering = false.obs, buffered = 0.obs;
  final playerStatus = Status();
  void refreshPlayer() {}
}
class Overlay extends StatelessWidget {
  const Overlay(this.plPlayerController, this.showLoadingIndicator, {super.key});
  final Player plPlayerController;
  final bool showLoadingIndicator;
  Overlay get widget => this;
  @override Widget build(BuildContext context) => Stack(children: [BODY]);
}
void main() {
  testWidgets('new source loading belongs to foreground route only', (tester) async {
    final p = Player();
    Future<void> display(bool active) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Overlay(p, active))));
      await tester.pumpAndSettle();
    }
    await display(true);
    expect(find.byKey(const ValueKey('加载中')), findsOneWidget);
    await display(false);
    expect(find.byKey(const ValueKey('加载中')), findsNothing,
      reason: 'outgoing retained video must not show next source loading');
    p.isBuffering.value = true;
    await tester.pump();
    expect(find.byKey(const ValueKey('加载中')), findsNothing);
    await display(true);
    expect(find.byKey(const ValueKey('加载中')), findsOneWidget);
    p.dataStatus.value.value = false;
    p.isBuffering.value = false;
    await tester.pump();
    expect(find.byKey(const ValueKey('加载中')), findsNothing);
    p.isBuffering.value = true;
    await tester.pump();
    expect(find.byKey(const ValueKey('加载中')), findsOneWidget);
    await display(false);
    expect(find.byKey(const ValueKey('加载中')), findsNothing);
  });
}
'''.replace('BODY', body)
with tempfile.TemporaryDirectory(prefix='pili-loading-overlay-') as directory:
    test = Path(directory) / 'overlay_test.dart'
    test.write_text(harness)
    workspace = root.parent / 'execution/20261011-integration/flutter-tests'
    subprocess.run(['flutter', 'test', '--no-pub', str(test)], cwd=workspace, check=True)
if guard in source:
    page = (root / 'lib/pages/video/view.dart').read_text()
    assert 'showLoadingIndicator: isShowing,' in page
    assert 'this.showLoadingIndicator = true,' in source
