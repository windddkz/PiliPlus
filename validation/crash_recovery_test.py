#!/usr/bin/env python3
"""Execute production crash/open/queue/fallback methods at asynchronous boundaries."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'lib/plugin/pl_player/controller.dart').read_text()
def section(a,b):
 return s[s.index(a):s.index(b,s.index(a))]
methods=section('  Future<T> _enqueuePlayer<T>', '  Future<void>? _cancelPreparingOfficial')
methods+=section('  bool _claimOfficialCrashRetry(', '  Future<PlatformPlayer> _fallbackToMpv(')
methods+=section('  Future<PlatformPlayer> _switchToMpv(', '  Future<void> refreshPlayer(')
# Keep the real initialization/open dispatch and its failure handling; only mpv media setup is replaced.
methods+=section('  Future<void> _createVideoController(', '    final Map<String, String> extras =')+'    player.state.position = seekTo ?? Duration.zero;\n  }\n'
fixture=r'''
import 'dart:async';
typedef VoidCallback=void Function();
void check(bool ok,String why){if(!ok)throw StateError(why);}
void debugPrint(String text){}
class PlatformException implements Exception{final String code;PlatformException({required this.code});}
class State {Duration position=Duration(seconds:73);double rate=1.5,volume=42;bool playing=false;}
class PlatformPlayer {
 final state=State();int starts=0,disposals=0;Completer<void>? disposeGate,rateGate;Object? disposalError;
 Future<void> play()async{starts++;state.playing=true;}
 Future<void> dispose()async{disposals++;await disposeGate?.future;if(disposalError!=null)throw disposalError!;}
 Future<void> setRate(double v)async{await rateGate?.future;state.rate=v;}
 Future<void> setVolume(double v)async{state.volume=v;}
}
class NativePlayer extends PlatformPlayer{}
class OfficialPlayer extends PlatformPlayer {
 final String? frameKey='frame-A',windowKey='window-A';bool processDead=false,initialSeekTimedOut=false;
 int? failAt;Object? openError;Completer<void>? openGate;VoidCallback? duringOpen;
 static bool isResourceFailure(Object e)=>e is PlatformException&&e.code=='resource_unavailable';
 static bool isProcessFailure(Object e)=>e is PlatformException&&(e.code=='native_process_died'||e.code=='binding_died');
 static String failureCode(Object e)=>e.toString();
 Duration? openedPosition;String? openedFrame,openedWindow;
 Future<void> openSource(DataSource source,{bool? waitForPlaybackOutput,bool preferPreloadOwner=false,String? frameKey,String? windowKey,VoidCallback? onFirstVideoFrame,VoidCallback? onRetainedVideoPreview,Duration? position,bool? audioOnly,bool? isLive,bool? flipX,bool? flipY,dynamic loudnessMode,dynamic loudnessValues,dynamic loudnessScenes,String? userAgent,String? referer})async{
 openedPosition=position;openedFrame=frameKey;openedWindow=windowKey;duringOpen?.call();await openGate?.future;
 if(openError!=null)throw openError!;
 if(failAt!=null){processDead=true;throw PlatformException(code:'native_process_died');}
 state.position=position??Duration.zero;
 }
}
class DataSource{}
class VideoHttp {static final preloadQueue = _Queue();}
class _Queue {bool hasReturnCandidates=false;}
class Volume {dynamic officialValues,multiSceneArgs;}
class Pref {static int officialLoudnessMode=0;}
class BrowserUa {static String pc='';} class HttpString {static String baseUrl='';}
class SmartDialog {static void showToast(String text){}}
enum DataStatus {loading,loaded,error} enum SuperResolutionType {disable}
class Rx<T>{T value;Rx(this.value);}
class Focus{bool intent=true;bool wantsPlayback(Object _)=>intent;bool isDucked(Object _)=>false;}
class Controller {
 PlatformPlayer? _videoPlayerController;dynamic _videoController;Volume? _sourceVolume;
 int _sourceRevision=1,_playerCount=1,_officialCrashRecoveryRevision=-1,_heartDuration=0;
 Future<void>? _officialCrashRecovery,_backendDisposal;Future<void> _playerCommands=Future.value();
 bool _forceMpv=false,isLive=false,_autoPlay=true,isAnim=false;String? _officialFallbackReason;
 final dataStatus=Rx(DataStatus.loaded),backendRevision=Rx(0),isBuffering=Rx(false),onlyPlayAudio=Rx(false),flipX=Rx(false),flipY=Rx(false),superResolutionType=Rx(SuperResolutionType.disable);
 dynamic danmakuController;final audioSessionHandler=Focus();final dataSource=DataSource();
 int opens=0;final List<OfficialPlayer> fresh=[];
 Controller(this._videoPlayerController);
 void _removeListeners(){} Future<void> setShader()async{} Future<void> setAudioDucked(bool _)async{}
 Future<PlatformPlayer> _initPlayer()async{opens++;return _forceMpv?NativePlayer():(fresh.isEmpty?OfficialPlayer():fresh.removeAt(0));}
 // METHODS
}
Future<void> settle()async{for(var i=0;i<8;i++)await Future<void>.delayed(Duration.zero);}
Future<void> main()async{
 final old=OfficialPlayer()..processDead=true..state.playing=true;final c=Controller(old);
 await c._recoverOfficialCrash(old);
 final next=c._videoPlayerController as OfficialPlayer;
 check(old.disposals==1&&c.opens==1&&next.state.playing,'first death did not restore official');
 check(next.state.position==Duration(seconds:73)&&next.state.rate==1.5&&next.state.volume==42,'resume state lost');
 check(next.openedFrame=='frame-A'&&next.openedWindow=='window-A','output ownership lost');
 next.processDead=true;await c._recoverOfficialCrash(next);
 check(c._videoPlayerController is NativePlayer&&c.opens==2,'second death did not fall back');
 final paused=Controller(OfficialPlayer()..processDead=true)..audioSessionHandler.intent=false;
 await paused._recoverOfficialCrash(paused._videoPlayerController as OfficialPlayer);
 check(!paused._videoPlayerController!.state.playing,'paused playback resumed');
 final duplicate=Controller(OfficialPlayer()..processDead=true);final gated=OfficialPlayer()..openGate=Completer<void>();duplicate.fresh.add(gated);
 final first=duplicate._recoverOfficialCrash(duplicate._videoPlayerController as OfficialPlayer);
 final again=duplicate._recoverOfficialCrash(duplicate._videoPlayerController as OfficialPlayer);
 check(identical(first,again),'duplicate errors were not merged');await settle();check(duplicate.opens==1,'parallel recovery');
 duplicate.audioSessionHandler.intent=false;gated.openGate!.complete();await first;check(!gated.state.playing,'pause during recovery ignored');
 for(final close in [false,true]){
  final before=OfficialPlayer()..processDead=true..disposeGate=Completer<void>();final x=Controller(before);
  final work=x._recoverOfficialCrash(before);await settle();x._sourceRevision++;if(close)x._playerCount=0;before.disposeGate!.complete();await work;
  check(x.opens==0&&!x._forceMpv,'stale disposal reopened or forced fallback');
 }
 for(final close in [false,true]){
  final x=Controller(OfficialPlayer()..processDead=true);final pending=OfficialPlayer()..openGate=Completer<void>();x.fresh.add(pending);
  final work=x._recoverOfficialCrash(x._videoPlayerController as OfficialPlayer);await settle();x._sourceRevision++;if(close)x._playerCount=0;pending.openGate!.complete();await work;
  check(pending.starts==0,'obsolete open resumed');
 }
 final retryOpen=Controller(OfficialPlayer()..processDead=true);retryOpen.fresh.add(OfficialPlayer()..failAt=1);
 await retryOpen._recoverOfficialCrash(retryOpen._videoPlayerController as OfficialPlayer);
 check(retryOpen._videoPlayerController is NativePlayer&&retryOpen.opens==2,'death during recovery open looped');
 check(retryOpen._videoPlayerController!.state.position==Duration(seconds:73)&&retryOpen._videoPlayerController!.state.playing,'fallback lost resume state');
 final initial=Controller(OfficialPlayer()..failAt=1);await initial._createVideoController(initial.dataSource,Duration(seconds:123),null);
 check(initial._videoPlayerController is OfficialPlayer&&initial.opens==1&&initial._videoPlayerController!.state.position==Duration(seconds:123),'initial open retry lost requested position');
 (initial._videoPlayerController as OfficialPlayer).processDead=true;await initial._recoverOfficialCrash(initial._videoPlayerController as OfficialPlayer);
 check(initial._videoPlayerController is NativePlayer,'initial/playback budgets separate');
 final doubleOpen=Controller(OfficialPlayer()..failAt=1);doubleOpen.fresh.add(OfficialPlayer()..failAt=1);
 await doubleOpen._createVideoController(doubleOpen.dataSource,Duration(seconds:123),null);
 check(doubleOpen._videoPlayerController is NativePlayer&&doubleOpen.opens==2&&doubleOpen._videoPlayerController!.state.position==Duration(seconds:123),'double open failure did not preserve initial seek');
 final late=Controller(OfficialPlayer()..processDead=true);final lateNext=OfficialPlayer()..rateGate=Completer<void>();late.fresh.add(lateNext);
 final lateWork=late._recoverOfficialCrash(late._videoPlayerController as OfficialPlayer);await settle();lateNext.processDead=true;lateNext.rateGate!.complete();await lateWork;
 check(late._videoPlayerController is NativePlayer,'second death while restoring controls was swallowed');
 final generation=Controller(OfficialPlayer());check(generation._claimOfficialCrashRetry(1),'first budget');check(!generation._claimOfficialCrashRetry(1),'same source unlimited');generation._sourceRevision++;check(!generation._claimOfficialCrashRetry(1)&&generation._claimOfficialCrashRetry(2),'source revision guard');
 final pendingFallback=OfficialPlayer()..processDead=true..disposeGate=Completer<void>();final stale=Controller(pendingFallback);
 final fallback=stale._switchToMpv('test');await settle();stale._sourceRevision++;pendingFallback.disposeGate!.complete();try{await fallback;}catch(_){}
 check(stale.opens==0&&!stale._forceMpv,'stale fallback affected next source');
 final timedOut=OfficialPlayer()..openError=TimeoutException('prepare')..disposeGate=Completer<void>();
 final timeoutController=Controller(timedOut);
 final timeoutWork=timeoutController._createVideoController(timeoutController.dataSource,Duration(seconds:123),null);
 await settle();check(timeoutController.opens==0&&!timeoutController._forceMpv&&timedOut.disposals==1,'timeout created a second backend before release');
 timedOut.disposeGate!.complete();await timeoutWork;
 check(timeoutController._videoPlayerController is NativePlayer&&timeoutController.opens==1,'confirmed timeout release did not fall back');
 check(timeoutController._videoPlayerController!.state.position==Duration(seconds:123),'timeout fallback lost requested position');
 final unconfirmed=OfficialPlayer()..openError=TimeoutException('prepare')..disposalError=PlatformException(code:'stop_unconfirmed');
 final blocked=Controller(unconfirmed);Object? stopError;
 try{await blocked._createVideoController(blocked.dataSource,Duration(seconds:123),null);}catch(error){stopError=error;}
 check(stopError is PlatformException&&stopError.code=='stop_unconfirmed'&&blocked.opens==0&&!blocked._forceMpv,'unconfirmed release allowed a second backend');
 print('PASS: crash retry/budget, ownership, pause/cancel, late death, timeout disposal barrier and unconfirmed-stop rejection');
}
'''.replace('// METHODS',methods)
with tempfile.TemporaryDirectory(prefix='pili-crash-recovery-') as tmp:
 p=Path(tmp)/'check.dart';p.write_text(fixture);subprocess.run(['dart',str(p)],check=True)
