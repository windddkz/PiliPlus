"""Verify return preloads revalidate ownership after the asynchronous network check."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
s = (root / 'lib/http/video.dart').read_text()
start = s.index('  static Future<String> preloadPlaybackSource(')
method = s[start:s.index('  static Future<PlayUrlModel?> takePrefetchedVideoUrl', start)]
fixture = r'''
import 'dart:async';
class Account {}
class Accounts {static Account video=Account();}
class NetworkSource {}
class BrowserUa {static const pc='ua';}
class HttpString {static const baseUrl='referer';}
class OfficialPlayer {
 static NetworkSource? actual; static Duration? at; static String? target;
 static Future<String> preloadWhenIdle(NetworkSource source,{required String candidate,required Duration position,required String userAgent,required String referer}) async {
   actual=source;at=position;target=candidate;return 'ready';
 }
}
class VideoHttp {
 static bool prefetchEnabled=true;
 static Completer<bool> wifi=Completer<bool>();
 static Future<bool> _preloadWiFi()=>wifi.future;
// METHOD
}
void check(bool value,String label){if(!value)throw StateError(label);}
Future<void> main() async {
 for(final scenario in ['valid','account','disabled','offline','disposed']) {
   Accounts.video=Account(); final account=Accounts.video;
   VideoHttp.prefetchEnabled=true;VideoHttp.wifi=Completer<bool>();
   OfficialPlayer.actual=null; var reads=0; final source=NetworkSource();
   final pending=VideoHttp.preloadPlaybackSource(account,'BV:2',(){
     reads++;return scenario=='disposed'?null:(source:source,position:Duration(milliseconds:957444));
   });
   check(reads==0,'defer source snapshot until network check completes');
   if(scenario=='account')Accounts.video=Account();
   if(scenario=='disabled')VideoHttp.prefetchEnabled=false;
   VideoHttp.wifi.complete(scenario!='offline');
   final result=await pending;
   if(scenario=='valid') {
     check(result=='ready'&&identical(OfficialPlayer.actual,source)&&OfficialPlayer.at!.inMilliseconds==957444&&OfficialPlayer.target=='BV:2','exact source and latest position reach native');
   } else {
     check(result=='retry'&&OfficialPlayer.actual==null,'invalid context cannot preload');
     check(reads==(scenario=='disposed'?1:0),'account/network checks precede source access');
   }
 }
 print('production return preload gate checks passed');
}
'''.replace('// METHOD',method)
with tempfile.TemporaryDirectory(prefix='pili-return-preload-') as temporary:
    p = Path(temporary) / 'check.dart'
    p.write_text(fixture)
    subprocess.run(['dart',str(p)],check=True)
