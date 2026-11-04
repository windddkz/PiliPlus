"""Exercise production refresh and return-source methods with delayed URL responses."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
source = (subprocess.check_output(['git', 'show', 'HEAD:lib/pages/video/controller.dart'], cwd=root).decode()
          if '--baseline' in sys.argv else (root / 'lib/pages/video/controller.dart').read_text())
start = source.index('  Future<NetworkSource?> _refreshOfficialSource(')
end = source.index('  Future<void> _supplementVideoQualities(', start)
methods = source[start:end]
if '  NetworkSource networkSource(' in source:
    start = source.index('  NetworkSource networkSource(')
    methods += source[start:source.index('\n  }\n', start) + 5]
else:
    start = source.index('    final ladder = !isFileSource', source.index('  Future<void> playerInit('))
    ladder = source[start:source.index('    Duration? seek', start)]
    start = source.index('          : NetworkSource(', start)
    factory = source[start + len('          : '):source.index('\n      seekTo: seek,', start)].removesuffix(',')
    methods += 'NetworkSource networkSource({bool? automatic}) {\n' + ladder + 'return ' + factory + ';\n}\n'
models = (root / 'lib/plugin/pl_player/models/data_source.dart').read_text()
models = models[models.index('sealed class DataSource'):models.index('class FileSource')]
selection = (root / 'lib/models/video/play/selection.dart').read_text()
selection = selection[selection.index('class DashSelection'):selection.index('  static DashSelection select(')] + '}\n'
fixture = r'''
import 'dart:async';
// MODELS
class Accounts {static Object video=Object();}
class Track {
 final int id; final int bandWidth=100; final int codecid=7; final String codecs='avc1.640032';
 final int width=1920,height=1080;
 final List<String> playUrls;
 Track(this.id,String host):playUrls=['https://$host.invalid/$id','https://$host-backup.invalid/$id'];
}
class Dash {final List<Track> video,audio;Dash(String host):video=[Track(80,host),Track(64,host)],audio=[Track(30280,host)];}
class Model {final Dash dash;List<Track>? officialPreloadVideos;String? officialPreloadToken='stable';Model(String host):dash=Dash(host);}
class Success {final Model response;Success(this.response);}
class VideoUtils {static String getCdnUrl(List<String> urls,{bool isAudio=false})=>urls.first;}
typedef VideoItem=Track;
typedef AudioItem=Track;
typedef PlayUrlModel=Model;
enum VideoDecodeFormatType {avc;List<String> get codes=>['avc1'];}
// SELECTION
class Controls {NetworkSource? dataSource;Object videoPlayerController=Object();bool cacheAutomaticVideo=false;}
class Controller {
 int _videoUrlRequest=0;bool isClosed=false,isFileSource=false;
 final plPlayerController=Controls();final data=Model('old');
 late Track firstVideo=data.dash.video.first;
 String? videoUrl,audioUrl;DashTrack? _videoTrack,_audioTrack;
 NetworkSource? _acceptedSource;int _windowMaxQuality=64;
 final pending=Completer<Success>();
 bool _isCurrentVideoUrl(int request)=>!isClosed&&request==_videoUrlRequest;
 Future<Success> _getVideoUrl(int quality)=>pending.future;
 Future<void> _supplementVideoQualities(Model model) async {}
 void _acceptVideoQuality(NetworkSource source,int? quality,bool automatic) {}
// METHODS
}
NetworkSource original() {
 final video=DashTrack(source:'https://old.invalid/80',id:80,bandwidth:100,codecs:'avc1.640032',urls:['https://old.invalid/80']);
 final lower=DashTrack(source:'https://old.invalid/64',id:64,bandwidth:100,codecs:'avc1.640032',urls:['https://old.invalid/64']);
 return NetworkSource(windowMaxQuality:64,videoSource:video.source,audioSource:'https://old.invalid/30280',officialPreloadToken:'stable',videoTrack:video,videoTracks:[video,lower],audioTrack:DashTrack(source:'https://old.invalid/30280',id:30280,bandwidth:100,urls:['https://old.invalid/30280']));
}
void check(bool value,String reason){if(!value)throw StateError(reason);}
Future<void> main() async {
 final c=Controller();final old=original();c.plPlayerController.dataSource=old;
 c.videoUrl=old.videoSource;c.audioUrl=old.audioSource;c._videoTrack=old.videoTrack;c._audioTrack=old.audioTrack;
 c._acceptRefreshedSource(old,old);
 old.growWindowQuality(116);
 check(c.networkSource().windowMaxQuality==116,'return preparation must preserve the active expanded range before any refresh');
 final waiting=c._refreshOfficialSource(old);c.pending.complete(Success(Model('fresh')));
 final fresh=await waiting;
 check(fresh!=null&&fresh!.officialPreloadToken=='stable','accepted resource keeps logical history token');
 check(identical(c.plPlayerController.dataSource,old),'retrieval alone cannot commit playback');
 check(c.networkSource().videoTracks.every((t)=>t.source.contains('old.invalid')),'unaccepted URLs cannot reach the return preload');
 c._acceptRefreshedSource(old,fresh!);
 final returned=c.networkSource();
 check(returned.audioSource==fresh.audioSource&&returned.videoSource==fresh.videoSource,'return source follows accepted addresses');
 check(returned.audioTrack!.forSource(returned.audioSource).toString()==fresh.audioTrack!.forSource(fresh.audioSource).toString(),'audio alternatives remain attached to the actual track');
 check(returned.officialPreloadToken=='stable','return source keeps token');
 check(returned.windowMaxQuality==116,'refresh and return preserve expanded window range');
 check(returned.videoTracks.map((t)=>t.source).join(',')==fresh.videoTracks.map((t)=>t.source).join(','),'return source keeps every refreshed quality URL');
 check(returned.videoTracks.every((t)=>t.urls.last.contains('fresh-backup.invalid')),'every refreshed quality keeps its backup URL');
 c.plPlayerController.dataSource=original();
 check(identical(c.networkSource().videoTracks.first,fresh.videoTracks.first),'covered page keeps its source after shared player moves to another video');
 c.plPlayerController.dataSource=fresh;
 final lower=fresh.withVideoSelection(64);
 c._acceptRefreshedSource(fresh,lower);
 check(c.networkSource().videoTrack!.id==64&&c.networkSource().videoTracks.every((t)=>t.source.contains('fresh.invalid')),'accepted manual quality keeps refreshed ladder');
 final stale=original();c._acceptRefreshedSource(stale,stale);
 check(c.networkSource().videoTrack!.id==64,'late commit cannot replace the current selection');
 c._videoTrack=original().videoTrack;c._audioTrack=original().audioTrack;
 c.videoUrl=c._videoTrack!.source;c.audioUrl=c._audioTrack!.source;
 check(c.networkSource().videoTracks.every((t)=>t.source.contains('old.invalid')),'new selection must not inherit the previous accepted ladder');
 final single=NetworkSource(videoSource:old.videoSource,audioSource:old.audioSource,videoTrack:old.videoTrack,audioTrack:old.audioTrack);
 c.plPlayerController.dataSource=old;c._acceptRefreshedSource(old,single);
 check(c.networkSource().videoTracks.isEmpty,'accepted single-quality policy must not expand from old response data');
 for(final cancellation in ['closed','account','source','player','request']) {
   final controller=Controller();final before=original();controller.plPlayerController.dataSource=before;
   final work=controller._refreshOfficialSource(before);
   switch(cancellation) {
     case 'closed':controller.isClosed=true;
     case 'account':Accounts.video=Object();
     case 'source':controller.plPlayerController.dataSource=original();
     case 'player':controller.plPlayerController.videoPlayerController=Object();
     case 'request':controller._videoUrlRequest++;
   }
   controller.pending.complete(Success(Model('late')));
   check(await work==null,'discard late $cancellation response');
 }
 final previous=c.plPlayerController.dataSource;c.isClosed=true;c._acceptRefreshedSource(previous!,original());
 check(identical(c.plPlayerController.dataSource,previous),'closed page cannot commit');
 print('production refresh and return source checks passed');
}
'''.replace('// MODELS', models).replace('// SELECTION', selection).replace('// METHODS', methods)
with tempfile.TemporaryDirectory(prefix='pili-return-source-') as temporary:
    path = Path(temporary) / 'check.dart'
    path.write_text(fixture)
    subprocess.run(['dart', str(path)], check=True)
