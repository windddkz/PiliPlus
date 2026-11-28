"""Exercise the production reset method with delayed capture and competing requests."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'lib/pages/video/controller.dart').read_text()
start = source.index('  Future<bool> onReset(')
end = source.index('  late final Rx<LoadingState<List<double>>?> dmTrend', start)
reset = source[start:end]
start = source.index('  void _releaseCurrentOutputFrame()')
end = source.index('  Future<void>? initPlayerIfNeeded', start)
release = source[start:end]
fixture = r'''
import 'dart:async';
class Value { dynamic value; }
class VideoEntrySnapshot { int reveals=0; void revealVideo(){reveals++;} }
class OfficialPlayer {
 String? frameKey='A'; String? windowKey='page';
 final pending=Completer<void>(); int captures=0;
 static final released=<String>[];
 Future<void> retainVideoFrame(String key){captures++; return pending.future;}
 static Future<void> releaseVideoFrame(String key) async {released.add(key);}
}
class Controls {
 dynamic videoPlayerController;
 bool showDmChart=false, showViewPoints=false;
}
class Config {bool enableBlock=false;}
class Controller {
 final heroTag='page'; int _videoUrlRequest=0; bool isClosed=false, isFileSource=false;
 final plPlayerController=Controls(); final blockConfig=Config();
 final args=<String,dynamic>{'videoEntry':VideoEntrySnapshot()};
 dynamic _acceptedSource='old-source',playedTime=5,defaultST=5,videoUrl='old',audioUrl='old',_videoTrack=1,_audioTrack=1,volume=1,savedDanmaku=1,graphVersion=1,steinEdgeInfo=1;
 final subtitles=<int>[1],vttSubtitles=<int>[1],viewPointList=<int>[1];
 final vttSubtitlesIndex=Value(),languages=Value(),currLang=Value(),dmTrend=Value(),showSteinEdgeInfo=Value();
 int _subtitleRequest=0, saved=0, _windowMaxQuality=64;
 void _invalidateVideoUrl(){_videoUrlRequest++;}
 bool _isCurrentVideoUrl(int request)=>!isClosed&&request==_videoUrlRequest;
 void cacheLocalProgress(){saved++;}
 void resetBlock(){}
// PRODUCTION_METHODS
}
void check(bool value,String label){if(!value)throw StateError(label);}
Future<void> main() async {
 final a=Controller();final player=OfficialPlayer();a.plPlayerController.videoPlayerController=player;
 final pending=a.onReset();await Future<void>.delayed(Duration.zero);
 check(a.videoUrl=='old'&&a._acceptedSource=='old-source'&&a._subtitleRequest==0&&player.captures==1,'metadata waits for old pixels');
 player.pending.complete();check(await pending,'current capture completes reset');
 check(a.videoUrl==null&&a._acceptedSource==null&&a._subtitleRequest==1&&a._windowMaxQuality==0,'metadata resets after capture');
 final b=Controller();final second=OfficialPlayer();b.plPlayerController.videoPlayerController=second;
 final stale=b.onReset();final latest=b.onReset();second.pending.complete();
 check(!await stale&&await latest&&b._subtitleRequest==1,'new reset supersedes waiting reset');
 final c=Controller();final closing=OfficialPlayer();c.plPlayerController.videoPlayerController=closing;
 final abandoned=c.onReset();c.isClosed=true;c._invalidateVideoUrl();c._releaseCurrentOutputFrame();closing.pending.complete();
 check(!await abandoned&&c.videoUrl=='old'&&c._windowMaxQuality==64&&c._acceptedSource=='old-source'&&OfficialPlayer.released.last=='A','close cancels metadata and releases old owner');
 final d=Controller();final other=OfficialPlayer()..windowKey='other';d.plPlayerController.videoPlayerController=other;
 check(await d.onReset()&&other.captures==0,'background page cannot capture another output');
 final count=OfficialPlayer.released.length;d._releaseCurrentOutputFrame();check(count==OfficialPlayer.released.length,'background page cannot release another output');
 final local=Controller()..isFileSource=true;check(await local.onReset()&&local.saved==1,'local reset retains progress accounting');
 final plain=Controller();check(await plain.onReset(),'non-official reset remains usable');
 print('video reset handoff checks passed');
}
'''.replace('// PRODUCTION_METHODS', reset + release)
with tempfile.TemporaryDirectory(prefix='pili-reset-check-') as temporary:
    harness = Path(temporary) / 'check.dart'
    harness.write_text(fixture)
    subprocess.run(['dart', str(harness)], check=True)
