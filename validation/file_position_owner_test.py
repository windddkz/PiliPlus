"""Exercise the production page guard for a source-bound final position callback."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
text=(root/'lib/pages/video/controller.dart').read_text()
start=text.index('  void _acceptFilePosition(');end=text.index('\n  Future<void> playerInit(',start)
method=text[start:end]
assert 'onPositionCheckpoint: (position) =>' in text
assert '_acceptFilePosition(fileRevision, sourceCid, position),' in text
assert 'final fileRevision = ++_filePlaybackRevision;' in text
harness='''
class Cid { int value=10; }
class Page {
 bool isClosed=false, isFileSource=true;
 int _filePlaybackRevision=1;
 final cid=Cid();
 Duration? playedTime;
 METHOD
}
void main() {
 final page=Page();
 void check(bool ok) {if(!ok)throw StateError('File position owner changed');}
 page._acceptFilePosition(1,10,Duration(milliseconds:9100));
 check(page.playedTime!.inMilliseconds==9100);
 page._filePlaybackRevision=2;
 page._acceptFilePosition(1,10,Duration.zero);
 check(page.playedTime!.inMilliseconds==9100);
 page.cid.value=11;
 page._acceptFilePosition(2,10,Duration.zero);
 check(page.playedTime!.inMilliseconds==9100);
 page.isClosed=true;
 page._acceptFilePosition(2,11,Duration.zero);
 check(page.playedTime!.inMilliseconds==9100);
 page.isClosed=false;page.isFileSource=false;
 page._acceptFilePosition(2,11,Duration.zero);
 check(page.playedTime!.inMilliseconds==9100);
 page.isFileSource=true;
 page._acceptFilePosition(2,11,Duration.zero);
 check(page.playedTime==Duration.zero);
 print('PASS: live file owner, same-CID restart, changed part, closed/network page, completion');
}
'''.replace('METHOD',method)
with tempfile.TemporaryDirectory(prefix='pili-file-position-') as d:
 f=Path(d)/'test.dart';f.write_text(harness)
 subprocess.run(['dart',str(f)],check=True)
