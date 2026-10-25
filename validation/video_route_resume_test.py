"""Run the production route callbacks against ownership changes and a delayed return frame."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
source = (subprocess.check_output(['git', 'show', 'HEAD:lib/pages/video/view.dart'], cwd=root).decode()
          if '--baseline' in sys.argv else (root / 'lib/pages/video/view.dart').read_text())
start = source.index('  void didPushNext() {')
end = source.index('  @override\n  void didPop()', start)
methods = source[start:end].replace('@override', '')
fixture = r'''
import 'dart:async';
enum Status {playing,paused;bool get isPlaying=>this==playing;}
class PlayerStatus {static const playing=Status.playing;}
class Rx<T> {T value;Rx(this.value);}
class OfficialPlayer {
 String windowKey='route-A',frameKey='frame-A';
 (int,int)? resumableIdentity=(7,1);
 Future<void>? pendingFrameCapture;
}
class Controls {
 bool processing=false,isCloseAll=false,isLive=false,enableBlock=true,preInitPlayer=true;
 Object videoPlayerController=OfficialPlayer();
 Status playerStatus=Status.playing;
 final brightness=Rx<double>(.5);
 int plays=0,pauses=0;
 void addStatusLister(Object callback) {}
 void removeStatusLister(Object callback) {}
 void addPositionListener(Object callback) {}
 void removePositionListener(Object callback) {}
 Future<void> pause() async {pauses++;playerStatus=Status.paused;}
 Future<void> play() async {plays++;playerStatus=Status.playing;}
}
class Detail {
 final Controls plPlayerController;
 Detail(this.plPlayerController);
 String bvid='A',frameKey='frame-A';final cid=Rx<int>(1);
 bool isUgc=true,isFileSource=false,isClosed=false,setSystemBrightness=false,autoPlay=true,isQuerying=false;
 String? videoUrl='valid';Duration? playedTime=Duration(seconds:123);
 final videoState=Rx<bool>(true);Status? playerStatus;double? brightness;
 int opens=0,skipStarts=0;bool? openedAutoplay;
 Object networkSource()=>Object();
 void cancelBlockListener() {}
 void makeHeartBeat() {}
 Future<void> playerInit({bool? autoplay}) async {opens++;openedAutoplay=autoplay;}
 void initSkip(){skipStarts++;}
}
class Intro {void startTimer(){} void cancelTimer(){}}
class Accounts {static Object video=Object();}
class GStorage {static String settings='original';static String exportAllSettings()=>settings;}
class Queue {dynamic prepare;void retainForReturn(Object p,Object candidate,{dynamic prepare}){this.prepare=prepare;} void forgetReturn(Object p){prepare=null;}}
class VideoHttp {
 static bool prefetchEnabled=false;static final preloadQueue=Queue();
 static Future<dynamic> preloadPlaybackSource(Object account,String key,dynamic cb) async=>cb();
 static int? checkpoint;static int? recentPlaybackPosition(String bvid,int cid)=>checkpoint;
}
class Platform {static bool isAndroid=false;}
class ScreenBrightnessPlatform {
 static final instance=ScreenBrightnessPlatform();
 void resetApplicationScreenBrightness(){} void setApplicationScreenBrightness(double value){}
}
class ModalRoute {static dynamic of(Object context)=>null;}
class WidgetsBinding {
 static final instance=WidgetsBinding();Completer<void>? pending;
 Future<void> get endOfFrame=>pending?.future??Future.value();
}
void removeObserverMobile(Object p){} void addObserverMobile(Object p){}
class Base {void didPushNext(){} Future<void> didPopNext() async {}}
class Page extends Base {
 bool mounted=true,isShowing=true,_returnFramePending=false;int _departureEpoch=0;final context=Object();final heroTag='route-A';
 Controls? plPlayerController=Controls();late final videoDetailController=Detail(plPlayerController!);
 final introController=Intro();
 ({OfficialPlayer player,(int,int) identity,Object account,String settings})? _returnPlayback;
 void setState(void Function() cb)=>cb();void _setPlayCallBack(){}
 void _holdOutputDuring(dynamic animation){_cancelOutputRetention();} void _cancelOutputRetention(){_departureEpoch++;}
 void playerListener(dynamic value){} void positionListener(dynamic value){}
// METHODS
}
void check(bool value,String why){if(!value)throw StateError(why);}
Future<void> main() async {
 int scenarios=0;
 for(final kind in ['ready','paused','new-load','new-player','invalid','account','settings','processing','closed','loading','skip-disabled']) {
  final p=Page(),c=Page(); // Each navigation owns a distinct page and controls.
  check(!identical(p.plPlayerController,c.plPlayerController),'fixture isolation');
  final ctr=p.plPlayerController!;
  if(kind=='paused')ctr.playerStatus=Status.paused;
  if(kind=='loading')ctr.processing=true;
  if(kind=='skip-disabled')ctr.enableBlock=false;
  p.didPushNext();await Future<void>.delayed(Duration.zero);
  check(!p.isShowing&&ctr.pauses==1,'departure pauses');
  switch(kind) {
   case 'new-load':(ctr.videoPlayerController as OfficialPlayer).resumableIdentity=(7,2);
   case 'new-player':ctr.videoPlayerController=OfficialPlayer();
   case 'invalid':(ctr.videoPlayerController as OfficialPlayer).resumableIdentity=null;
   case 'account':Accounts.video=Object();
   case 'settings':GStorage.settings='changed';
   case 'processing':ctr.processing=true;
   case 'closed':ctr.isCloseAll=true;
   case 'loading':ctr.processing=false;
  }
  await p.didPopNext();await Future<void>.delayed(Duration.zero);
  final reused=['ready','paused','skip-disabled'].contains(kind);
  check(p.videoDetailController.opens==(reused||kind=='closed'?0:1),'$kind reopen decision');
  check(ctr.plays==(reused&&kind!='paused'?1:0),'$kind playback intent');
  if(reused) {
   check(p.videoDetailController.videoState.value,'restore video visibility');
   check(p.videoDetailController.skipStarts==(kind=='skip-disabled'?0:1),'restore skip listener');
  }
  GStorage.settings='original';scenarios++;
 }
 final p=Page();p.didPushNext();WidgetsBinding.instance.pending=Completer<void>();
 final returning=p.didPopNext();await Future<void>.delayed(Duration.zero);p.isShowing=false;WidgetsBinding.instance.pending!.complete();
 await returning;WidgetsBinding.instance.pending=null;
 check(p.videoDetailController.opens==0&&p.plPlayerController!.plays==0,'covered again while awaiting frame');
 scenarios++;
 final failures=<String>[];
 for(final kind in ['changed','ready','paused']) {
  final q=Page();
  if(kind=='paused')q.plPlayerController!.playerStatus=Status.paused;
  q.didPushNext();WidgetsBinding.instance.pending=Completer<void>();
  final first=q.didPopNext();
  await Future<void>.delayed(Duration.zero);
  q.didPushNext();
  if(kind=='changed') {
   (q.plPlayerController!.videoPlayerController as OfficialPlayer).resumableIdentity=(7,2);
  }
  final second=q.didPopNext();WidgetsBinding.instance.pending!.complete();
  await Future.wait([first,second]);WidgetsBinding.instance.pending=null;
  final detail=q.videoDetailController,ctr=q.plPlayerController!;
  final valid=kind=='changed'
      ? detail.opens==1&&detail.openedAutoplay==true
      : detail.opens==0&&ctr.plays==(kind=='ready'?1:0);
  if(!valid)failures.add('$kind: opens=${detail.opens}, autoplay=${detail.openedAutoplay}, plays=${ctr.plays}');
  scenarios++;
 }
 check(failures.isEmpty,'latest return only; preserve play intent: $failures');

 for(final mode in ['ready','covered','disposed','closed']) {
  final q=Page();q.didPushNext();
  final capture=Completer<void>();
  (q.plPlayerController!.videoPlayerController as OfficialPlayer).pendingFrameCapture=capture.future;
  final returning=q.didPopNext();
  await Future<void>.delayed(Duration.zero);
  check(!q.isShowing&&q.plPlayerController!.plays==0&&q.videoDetailController.opens==0,
      'cached returning window mounted before outgoing capture');
  if(mode=='covered')q.didPushNext();
  if(mode=='disposed')q.mounted=false;
  if(mode=='closed')q.plPlayerController!.isCloseAll=true;
  capture.complete();await returning;
  check(q.isShowing==(mode=='ready'),'late capture revived $mode return');
  check(q.plPlayerController!.plays==(mode=='ready'?1:0),'late capture resumed $mode return');
  scenarios++;
 }
 {
  final q=Page();q.didPushNext();
  final returning=q.didPopNext();
  final capture=Completer<void>();
  // Flutter RouteObserver calls the covered page before the outgoing page's didPop.
  (q.plPlayerController!.videoPlayerController as OfficialPlayer).pendingFrameCapture=capture.future;
  await Future<void>.delayed(Duration.zero);
  check(!q.isShowing,'didPopNext ran before didPop registered its capture');
  capture.complete();await returning;
  check(q.isShowing&&q.plPlayerController!.plays==1,'ordered return never resumed');
  scenarios++;
 }
 final expiryFailures=<String>[];
 for(final point in [123250,0]) {
  VideoHttp.prefetchEnabled=true;VideoHttp.checkpoint=point;
  final q=Page();q.didPushNext();
  final fresh=await VideoHttp.preloadQueue.prepare();
  check(fresh.position.inMilliseconds==point,'return preload uses exact current checkpoint');
  VideoHttp.checkpoint=null; // The independent cache lease expires while the page is still alive.
  final expired=await VideoHttp.preloadQueue.prepare();
  if(expired.position.inMilliseconds!=point)expiryFailures.add('checkpoint=$point, expired preload=${expired.position.inMilliseconds}');
  q.plPlayerController!.videoPlayerController=OfficialPlayer();
  await q.didPopNext();
  if(q.videoDetailController.playedTime?.inMilliseconds!=point)expiryFailures.add('checkpoint=$point, reopened=${q.videoDetailController.playedTime?.inMilliseconds}');
  scenarios++;
 }
 for(final invalid in ['disposed','visible','different-part','different-video']) {
  VideoHttp.prefetchEnabled=true;VideoHttp.checkpoint=123250;
  final q=Page();q.didPushNext();
  await VideoHttp.preloadQueue.prepare();
  final saved=q.videoDetailController.playedTime;
  switch(invalid) {
   case 'disposed':q.mounted=false;
   case 'visible':q.isShowing=true;
   case 'different-part':q.videoDetailController.cid.value=2;
   case 'different-video':q.videoDetailController.bvid='B';
  }
  VideoHttp.checkpoint=999999;
  check(await VideoHttp.preloadQueue.prepare()==null,'reject $invalid return preparation');
  check(q.videoDetailController.playedTime==saved,'preserve position after $invalid preparation');
  scenarios++;
 }
 check(expiryFailures.isEmpty,'live page lost consumed checkpoint after cache expiry: $expiryFailures');
 print('$scenarios production route-resume scenarios passed');
}
'''.replace('// METHODS', methods)
with tempfile.TemporaryDirectory(prefix='pili-route-resume-') as temporary:
    path = Path(temporary) / 'check.dart'
    path.write_text(fixture)
    subprocess.run(['dart', str(path)], check=True)
