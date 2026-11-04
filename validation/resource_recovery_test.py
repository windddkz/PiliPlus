#!/usr/bin/env python3
"""Run production recovery/queue methods with deterministic backend and focus boundaries."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
src=(root/'lib/plugin/pl_player/controller.dart').read_text()
def method(start,end):
 return src[src.index(start):src.index(end,src.index(start))]
recovery='restoreOfficialPlayer' if 'restoreOfficialPlayer' in src else 'restoreReclaimedPlayer'
methods='\n'.join([
 method('  Future<void> playForAudioFocus()', '  @override\n  Future<void> pauseForAudioFocus'),
 method('  Future<T> _enqueuePlayer<T>', '  Future<void>? _cancelPreparingOfficial'),
 method('  Future<void> '+recovery+'(', '  Future<PlatformPlayer> _switchToMpv'),
])
fixture=r'''
import 'dart:async';
void check(bool ok,String why){if(!ok)throw StateError(why);}
class State {Duration position=Duration(seconds:73);double rate=1.5,volume=42;bool playing=false;}
class PlatformPlayer {
 final state=State();int starts=0,disposals=0;Completer<void>? disposeGate;
 Future<void> play()async{starts++;state.playing=true;}
 Future<void> dispose()async{disposals++;await disposeGate?.future;}
 Future<void> setRate(double v)async{state.rate=v;}
 Future<void> setVolume(double v)async{state.volume=v;}
}
class OfficialPlayer extends PlatformPlayer {final String? frameKey='frame-A',windowKey='window-A';bool resourceUnavailable=false,processReclaimed=false,dead=false;
 static bool isProcessFailure(Object e)=>e is PlatformException && e.code=='native_process_died';
 bool get processDead=>dead||processReclaimed;
 @override Future<void> play()async{starts++;if(!resourceUnavailable&&!processReclaimed)state.playing=true;}}
enum DataStatus{loading,loaded,error}
enum PlayStatus{paused,playing}
class Rx<T>{T value;Rx(this.value);}
class PlatformException implements Exception {final String code;PlatformException({required this.code});}
class SmartDialog {static void showToast(String text){}}
void debugPrint(String text){}
class Focus {bool intent=true;bool wantsPlayback(Object _) => intent;bool isDucked(Object _) => false;}
class Controller {
 PlatformPlayer? _videoPlayerController;dynamic _videoController,_sourceVolume;
 Future<void>? _fallback,_backendDisposal,_officialRecovery,_officialCrashRecovery;
 Future<void> _playerCommands=Future.value();
 int _sourceRevision=1,_playerCount=1,_officialRecoveryRevision=-1;
 bool visible=true,isLive=false;final audioSessionHandler=Focus();
 bool get audioFocusAvailable=>_playerCount>0&&_videoPlayerController!=null;
 final dataStatus=Rx(DataStatus.error);PlayStatus playerStatus=PlayStatus.paused;
 String dataSource='A';int opens=0;Duration? openedPosition;String? openedSource,openedFrame,openedWindow;
 Completer<void>? openGate;bool failOpen=false;
 Controller(this._videoPlayerController);
 Future<void> _recoverOfficialCrash(OfficialPlayer expected)async{throw StateError("Unexpected crash recovery");}
 void _removeListeners(){}
 Future<void> setAudioDucked(bool value)async{}
 Future<void> _createVideoController(String source,Duration? position,dynamic volume,{String? frameKey,String? windowKey})async{
  opens++;openedPosition=position;openedSource=source;openedFrame=frameKey;openedWindow=windowKey;
  final next=(_videoPlayerController??OfficialPlayer()) as OfficialPlayer;_videoPlayerController=next;next.resourceUnavailable=false;
  await openGate?.future;
  if(failOpen){next.resourceUnavailable=true;throw StateError('source unavailable');}
  next.state.position=position??Duration.zero;
 }
// METHODS
}
Future<void> settle()async{for(var i=0;i<6;i++)await Future<void>.delayed(Duration.zero);}
Future<void> main()async{
 final old=OfficialPlayer()..resourceUnavailable=true;final c=Controller(old);
 await c.playForAudioFocus();check(c.opens==1,'resource failure play did not reopen backend');
 check(identical(old,c._videoPlayerController)&&old.starts==2&&old.disposals==0,'live resource retry replaced host/window');
 check(c.openedFrame==old.frameKey&&c.openedWindow==old.windowKey,'recovery lost output ownership');
 check(c.openedPosition==Duration(seconds:73)&&c.openedSource=='A','resume identity lost');
 check(c._videoPlayerController!.state.rate==1.5&&c._videoPlayerController!.state.volume==42,'settings lost');
 check(c.dataStatus.value==DataStatus.loaded&&c._videoPlayerController!.state.playing,'recovery did not play');
 final dead=OfficialPlayer()..resourceUnavailable=true..dead=true;final deadController=Controller(dead);
 await deadController.playForAudioFocus();check(dead.disposals==1&&!identical(dead,deadController._videoPlayerController),'dead host reused');
 final normal=Controller(OfficialPlayer());await normal.playForAudioFocus();check(normal.opens==0&&normal._videoPlayerController!.starts==1,'normal play rebuilt player');
 final busy=Controller(OfficialPlayer()..resourceUnavailable=true)..openGate=Completer<void>();
 final a=busy.playForAudioFocus(),b=busy.playForAudioFocus();await settle();check(busy.opens==1,'double retry opened two players');busy.openGate!.complete();await Future.wait([a,b]);check(busy.opens==1,'late duplicate open');
 final paused=Controller(OfficialPlayer()..resourceUnavailable=true)..openGate=Completer<void>();
 final p=paused.playForAudioFocus();await settle();paused.audioSessionHandler.intent=false;paused.openGate!.complete();await p;check(!paused._videoPlayerController!.state.playing&&paused.playerStatus==PlayStatus.paused,'pause during recovery ignored');
 for(final close in [false,true]){
  final before=OfficialPlayer()..resourceUnavailable=true..processReclaimed=true;before.disposeGate=Completer<void>();final x=Controller(before);
  final pending=x.playForAudioFocus();await settle();x._sourceRevision++;x.dataSource='B';if(close)x._playerCount=0;before.disposeGate!.complete();await pending;
  check(x.opens==0&&x.playerStatus==PlayStatus.paused,'obsolete recovery opened or played source');
 }
 for(final close in [false,true]){
  final old=OfficialPlayer()..resourceUnavailable=true;final x=Controller(old)..openGate=Completer<void>();
  final pending=x.playForAudioFocus();await settle();x._sourceRevision++;if(close)x._playerCount=0;x.openGate!.complete();await pending;
  check(old.starts==0&&old.disposals==0,'obsolete live recovery started or disposed host');
 }
 final failed=Controller(OfficialPlayer()..resourceUnavailable=true)..failOpen=true;bool rejected=false;
 try{await failed.playForAudioFocus();}catch(_){rejected=true;}
 check(rejected&&failed.dataStatus.value==DataStatus.error&&failed.playerStatus==PlayStatus.paused,'failed retry reported playback');
 failed.failOpen=false;await failed.playForAudioFocus();check(failed.opens==2&&failed._videoPlayerController!.state.playing,'manual second retry blocked');
 final obsolete=Controller(OfficialPlayer()..resourceUnavailable=true)..openGate=Completer<void>()..failOpen=true;
 final delayed=obsolete.playForAudioFocus();await settle();obsolete._sourceRevision++;final replacement=OfficialPlayer();obsolete._videoPlayerController=replacement;obsolete.openGate!.complete();await delayed;
 check(identical(obsolete._videoPlayerController,replacement)&&replacement.starts==0,'late failure reached replacement');
 final joining=Controller(OfficialPlayer()..processReclaimed=true)..openGate=Completer<void>()..failOpen=true;
 final auto=joining.RECOVERY();await settle();final user=joining.playForAudioFocus();joining.openGate!.complete();await auto;bool userRejected=false;
 try{await user;}catch(_){userRejected=true;}
 check(userRejected&&joining._videoPlayerController!.starts==0&&joining.playerStatus==PlayStatus.paused,'joining failed recovery reported playback');
 final idle=Controller(OfficialPlayer()..resourceUnavailable=true);await idle.RECOVERY(newForegroundSession:true);check(idle.opens==0,'foreground auto-retried terminal resource error');
 final reclaimed=Controller(OfficialPlayer()..processReclaimed=true);await reclaimed.RECOVERY();check(reclaimed.opens==1,'process recovery regressed');
 reclaimed._videoPlayerController=OfficialPlayer()..processReclaimed=true;await reclaimed.RECOVERY();check(reclaimed.opens==1,'automatic recovery limit removed');
 await reclaimed.RECOVERY(newForegroundSession:true);check(reclaimed.opens==2,'new foreground cannot recover');
 print('PASS: resource retry, position/settings, normal play, concurrent clicks, pause, switch/close, failure/second retry and bounded process recovery');
}
'''.replace('// METHODS',methods).replace('RECOVERY',recovery)
with tempfile.TemporaryDirectory(prefix='pili-resource-recovery-') as tmp:
 p=Path(tmp)/'check.dart';p.write_text(fixture);subprocess.run(['dart',str(p)],check=True)
