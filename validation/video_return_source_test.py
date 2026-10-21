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
    methods += source[start:source.index('  Future<void> playerInit(', start)]
else:
    start = source.index('    final ladder = !isFileSource', source.index('  Future<void> playerInit('))
    ladder = source[start:source.index('    Duration? seek', start)]
    start = source.index('          : NetworkSource(', start)
    factory = source[start + len('          : '):source.index('\n      seekTo: seek,', start)].removesuffix(',')
    methods += 'NetworkSource networkSource({bool? automatic}) {\n' + ladder + 'return ' + factory + ';\n}\n'
models = (root / 'lib/plugin/pl_player/models/data_source.dart').read_text()
models = models[models.index('sealed class DataSource'):models.index('class FileSource')]
fixture = r'''
import 'dart:async';
// MODELS
class Accounts {static Object video=Object();}
class Track {
 final int id; final int bandWidth=100; final int codecid=7; final String codecs='avc1.640032';
 final List<String> playUrls;
 Track(this.id,String host):playUrls=['https://$host.invalid/$id'];
}
class Dash {final List<Track> video,audio;Dash(String host):video=[Track(80,host)],audio=[Track(30280,host)];}
class Model {final Dash dash;String? officialPreloadToken='stable';Model(String host):dash=Dash(host);}
class Success {final Model response;Success(this.response);}
class VideoUtils {static String getCdnUrl(List<String> urls,{bool isAudio=false})=>urls.first;}
class DashSelection {
 static List<DashTrack>? refreshVideoLadder(Model resource,List<DashTrack> previous) {
   return [for(final p in previous) DashTrack(source:resource.dash.video.single.playUrls.first,id:p.id,bandwidth:p.bandwidth,codecs:p.codecs,urls:resource.dash.video.single.playUrls)];
 }
 static List<DashTrack> videoLadder(Model resource,DashTrack selected)=>[selected];
 static bool supportsAutomatic(List<DashTrack> tracks)=>tracks.length>1;
}
class Controls {NetworkSource? dataSource;Object videoPlayerController=Object();bool cacheAutomaticVideo=false;}
class Controller {
 int _videoUrlRequest=0;bool isClosed=false,isFileSource=false;
 final plPlayerController=Controls();final data=Model('old');
 late Track firstVideo=data.dash.video.single;
 String? videoUrl,audioUrl;DashTrack? _videoTrack,_audioTrack;
 final pending=Completer<Success>();
 bool _isCurrentVideoUrl(int request)=>!isClosed&&request==_videoUrlRequest;
 Future<Success> _getVideoUrl(int quality)=>pending.future;
 Future<void> _supplementVideoQualities(Model model) async {}
 void _acceptVideoQuality(NetworkSource source,int? quality,bool automatic) {}
// METHODS
}
NetworkSource original() {
 final video=DashTrack(source:'https://old.invalid/80',id:80,bandwidth:100,codecs:'avc1.640032',urls:['https://old.invalid/80']);
 return NetworkSource(videoSource:video.source,audioSource:'https://old.invalid/30280',officialPreloadToken:'stable',videoTrack:video,videoTracks:[video],audioTrack:DashTrack(source:'https://old.invalid/30280',id:30280,bandwidth:100,urls:['https://old.invalid/30280']));
}
void check(bool value,String reason){if(!value)throw StateError(reason);}
Future<void> main() async {
 final c=Controller();final old=original();c.plPlayerController.dataSource=old;
 final waiting=c._refreshOfficialSource(old);c.pending.complete(Success(Model('fresh')));
 final fresh=await waiting;
 check(fresh!=null&&fresh!.officialPreloadToken=='stable','accepted resource keeps logical history token');
 check(identical(c.plPlayerController.dataSource,old),'retrieval alone cannot commit playback');
 c._acceptRefreshedSource(old,fresh!);
 final returned=c.networkSource();
 check(returned.audioSource==fresh.audioSource&&returned.videoSource==fresh.videoSource,'return source follows accepted addresses');
 check(returned.audioTrack!.forSource(returned.audioSource).toString()==fresh.audioTrack!.forSource(fresh.audioSource).toString(),'audio alternatives remain attached to the actual track');
 check(returned.officialPreloadToken=='stable','return source keeps token');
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
'''.replace('// MODELS', models).replace('// METHODS', methods)
with tempfile.TemporaryDirectory(prefix='pili-return-source-') as temporary:
    path = Path(temporary) / 'check.dart'
    path.write_text(fixture)
    subprocess.run(['dart', str(path)], check=True)
