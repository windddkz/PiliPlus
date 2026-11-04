"""Exercise play-command process death through the production focus owner."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'lib/plugin/pl_player/controller.dart').read_text()
method=s[s.index('  Future<void> playForAudioFocus()'):s.index('  @override\n  Future<void> pauseForAudioFocus')]
fixture=r'''
import 'dart:async';
import 'FOCUS';
class PlatformException implements Exception {final String code;PlatformException(this.code);}
class State {bool playing=false;}
class Player {
 final state=State();int starts=0;bool fail=false;Completer<void>? gate;
 Future<void> play()async{starts++;await gate?.future;if(fail)throw PlatformException('native_process_died');state.playing=true;}
}
class OfficialPlayer extends Player {
 bool resourceUnavailable=false,processReclaimed=false;
 static bool isProcessFailure(Object e)=>e is PlatformException && e.code=='native_process_died';
}
enum PlayStatus {paused,playing}
class Controller implements AudioFocusClient {
 int _sourceRevision=1,_playerCount=1;Player? _videoPlayerController;
 Future<void>? _fallback,_officialCrashRecovery,_officialRecovery;
 late final PlaybackFocus audioSessionHandler;
 PlayStatus playerStatus=PlayStatus.paused;
 Completer<void>? recoveryGate;int recoveries=0;bool failReplacement=false;
 Controller(this._videoPlayerController) {audioSessionHandler=PlaybackFocus(setActive:(_)async=>true);}
 bool _currentSource(int revision)=>revision==_sourceRevision&&_playerCount>0;
 @override bool get audioFocusAvailable=>_playerCount>0&&_videoPlayerController!=null;
 @override bool get audioFocusPlaying=>_videoPlayerController?.state.playing??false;
 @override Future<void> pauseForAudioFocus()async{_videoPlayerController?.state.playing=false;playerStatus=PlayStatus.paused;}
 @override Future<void> setAudioDucked(bool _)async{}
 Future<void> restoreOfficialPlayer({bool retryResource=false})async {
   if(_officialRecovery!=null)return _officialRecovery!;
   if((_videoPlayerController as OfficialPlayer).processReclaimed)await _recover();
 }
 Future<void> _recoverOfficialCrash(OfficialPlayer expected)async {
   if(_officialRecovery!=null)return _officialRecovery!;
   if(identical(expected,_videoPlayerController))await _recover();
 }
 Future<void> _recover()async{recoveries++;await recoveryGate?.future;_videoPlayerController=OfficialPlayer()..fail=failReplacement;}
 // METHOD
}
void check(bool value,String message){if(!value)throw StateError(message);}
Future<void> settle()async{for(var i=0;i<8;i++)await Future<void>.delayed(Duration.zero);}
Future<void> main()async{
 for(final reclaimed in [false,true]){
   final dead=OfficialPlayer()..fail=true..gate=Completer<void>();final c=Controller(dead);
   final started=c.audioSessionHandler.play(c);await settle();dead.processReclaimed=reclaimed;dead.gate!.complete();
   await started;
   check(c.recoveries==1&&c.audioFocusPlaying&&c.audioSessionHandler.wantsPlayback(c),'play failure lost playback intent');
 }
 final paused=Controller(OfficialPlayer()..fail=true)..recoveryGate=Completer<void>();
 final starting=paused.audioSessionHandler.play(paused);await settle();
 final pause=paused.audioSessionHandler.pause(paused);paused.recoveryGate!.complete();await starting;await pause;
 check(!paused.audioFocusPlaying&&!paused.audioSessionHandler.wantsPlayback(paused),'pause during recovery restarted audio');
 final stale=Controller(OfficialPlayer()..fail=true)..recoveryGate=Completer<void>();
 final work=stale.audioSessionHandler.play(stale);await settle();stale._sourceRevision++;stale.recoveryGate!.complete();await work;
 check(!stale.audioFocusPlaying,'late recovery started another source');
 final failed=Controller(OfficialPlayer()..fail=true)..failReplacement=true;bool rejected=false;
 try{await failed.audioSessionHandler.play(failed);}catch(_){rejected=true;}
 check(rejected&&failed.recoveries==1&&!failed.audioSessionHandler.wantsPlayback(failed),'repeated failure looped or retained intent');
 final joined=Controller(OfficialPlayer()..fail=true..gate=Completer<void>());
 final first=joined.audioSessionHandler.play(joined);await settle();
 final event=Completer<void>();joined._officialRecovery=event.future;
 final old=joined._videoPlayerController!;old.gate!.complete();await settle();joined._videoPlayerController=OfficialPlayer();event.complete();await first;
 check(joined.recoveries==0&&joined.audioFocusPlaying,'event recovery was duplicated or lost playback');
 print('Play death/reclaim, pause, stale source, duplicate event and second failure passed');
}
'''.replace('FOCUS',(root/'lib/services/playback_focus.dart').as_uri()).replace('// METHOD',method)
# The real controller uses named PlatformException arguments.
fixture=fixture.replace("PlatformException(this.code)","PlatformException({required this.code})").replace("PlatformException('native_process_died')","PlatformException(code:'native_process_died')")
with tempfile.TemporaryDirectory(prefix='pili-play-start-recovery-') as temp:
 p=Path(temp)/'check.dart';p.write_text(fixture);subprocess.run(['dart',str(p)],check=True)
