"""Check the production audio checkpoint used when returning to a video page."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'lib/pages/audio/controller.dart'
text = source.read_text()
signature = '  void _rememberVideoPosition('
if signature in text:
    start = text.index(signature)
    body = text.index('{\n', start)
    depth, end = 1, body + 1
    while depth:
        end += 1
        depth += (text[end] == '{') - (text[end] == '}')
    method = text[start:end + 1]
    assert '_rememberVideoPosition(position, completed: current.state.completed);' in text
    assert '_rememberVideoPosition(current.state.duration, completed: true);' in text
    assert text.index('_rememberVideoPosition(', text.index('  void stopPlayback()')) < text.index('_closing = true;', text.index('  void stopPlayback()'))
else:
    # Preserve the old production assignment to demonstrate its missing cache update.
    statement = '_videoDetailController?.playedTime = position;'
    assert statement in text
    method = 'void _rememberVideoPosition(Duration position, {bool completed = false}) {' + statement + '}'

fixture = '''
class Cell { int value = 20; }
class Resource { String? officialPreloadToken = 'source20'; }
class Video {
 bool isClosed = false;
 final cid = Cell();
 final data = Resource();
 Duration? playedTime;
}
class VideoHttp {
 static int position = 900000, calls = 0;
 static void rememberPlaybackPosition(String? token, Duration value, {bool completed=false}) {
   if (token == null) return;
   if (token != 'source20') throw StateError('wrong source');
   position = completed ? 0 : value.inMilliseconds;
   calls++;
 }
}
class Audio {
 Video? _videoDetailController = Video();
 List<int> subId = [20];
 METHOD
}
void check(bool value, String message) { if (!value) throw StateError(message); }
void main() {
 final audio = Audio();
 final video = audio._videoDetailController!;
 audio._rememberVideoPosition(Duration(milliseconds: 910500));
 check(video.playedTime!.inMilliseconds == 910500, 'page lost audio position');
 check(VideoHttp.position == 910500, 'return cache overwrites newer audio position');
 audio._rememberVideoPosition(Duration(milliseconds: 915250));
 check(VideoHttp.position == 915250, 'final checkpoint lost fractional position');
 audio._rememberVideoPosition(Duration(minutes: 20), completed: true);
 check(VideoHttp.position == 0, 'completed audio did not restart from beginning');
 final calls = VideoHttp.calls;
 final position = video.playedTime;
 audio.subId = [21];
 audio._rememberVideoPosition(Duration(seconds: 42));
 check(VideoHttp.calls == calls && video.playedTime == position, 'different part changed parent');
 audio.subId = [];
 audio._rememberVideoPosition(Duration(seconds: 42));
 audio.subId = [20]; video.isClosed = true;
 audio._rememberVideoPosition(Duration(seconds: 42));
 audio._videoDetailController = null;
 audio._rememberVideoPosition(Duration(seconds: 42));
 check(VideoHttp.calls == calls, 'detached or closed page changed return checkpoint');
 print('Audio page, return cache, completion and source ownership checks passed');
}
'''.replace('METHOD', method)
with tempfile.TemporaryDirectory(prefix='pili-audio-return-') as temp:
    path = Path(temp) / 'main.dart'
    path.write_text(fixture)
    subprocess.run(['dart', str(path)], check=True)
