"""Run production capture-pause completion methods against delayed native states."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialRuntime.java').read_text()
def method(signature):
 start=s.index(signature);opening=s.index('{',start);depth=1;end=opening+1
 while depth:
  depth+=(s[end]=='{')-(s[end]=='}');end+=1
 return s[start:end]
methods='\n'.join(method(x) for x in ['private void observePlayerState(', 'private void finishCapturePause(', 'void pauseForCapture('])
assert 'observePlayerState((Integer) invoke(args[2], "unbox-impl"))' in s
assert 'release(preserveOutput, false);' in method('private void release(boolean preserveOutput)')
assert 'finishCapturePause(false);' in method('private void release(boolean preserveOutput, boolean preserveWarmRenderer)')
assert 'finishCapturePause(false);' in method('void play(boolean value)')
fixture=r'''import java.util.*;import java.util.function.Consumer;
public class Check {
 static class Handler {long now;Map<Runnable,Long> jobs=new LinkedHashMap<>();void postDelayed(Runnable r,long ms){jobs.put(r,now+ms);}void advance(long ms){now+=ms;for(var e:new ArrayList<>(jobs.entrySet()))if(e.getValue()<=now&&jobs.remove(e.getKey())!=null)e.getKey().run();}}
 static class Runtime {
  int observedPlayerState=3;boolean awaitingPlayingState,wantedPlaying=true,prepared=true,parked,failPause;
  Object player=new Object();long load=7;Consumer<Boolean> capturePauseReply;Handler worker=new Handler();
  void play(boolean value)throws Exception {if(failPause)throw new Exception("native");wantedPlaying=value;}
  METHODS
 }
 static void check(boolean value,String message){if(!value)throw new AssertionError(message);}
 public static void main(String[] args)throws Exception {
  Runtime r=new Runtime();List<Boolean> replies=new ArrayList<>();r.pauseForCapture(7,replies::add);
  check(replies.isEmpty(),"native command return was treated as physical pause");
  r.observePlayerState(3);check(replies.isEmpty(),"playing state completed pause");
  r.observePlayerState(4);check(replies.equals(List.of(true)),"paused callback did not complete");
  r.observePlayerState(4);r.worker.advance(300);check(replies.size()==1,"completion repeated");
  replies.clear();r.pauseForCapture(7,replies::add);check(replies.equals(List.of(true)),"already confirmed pause stalled");
  r=new Runtime();replies.clear();r.awaitingPlayingState=true;r.pauseForCapture(7,replies::add);
  r.observePlayerState(4);check(replies.isEmpty(),"previous pause completed a pending restart");
  r.observePlayerState(3);r.observePlayerState(4);check(replies.equals(List.of(true)),"restart then pause never completed");
  r=new Runtime();replies.clear();r.pauseForCapture(7,replies::add);r.worker.advance(221);r.observePlayerState(4);
  check(replies.equals(List.of(false)),"timeout later resurrected reply");
  r=new Runtime();replies.clear();r.pauseForCapture(7,replies::add);r.worker.advance(100);r.pauseForCapture(7,replies::add);
  check(replies.equals(List.of(false)),"replacement did not cancel old reply");r.worker.advance(121);
  check(replies.size()==1,"old deadline cancelled new request");r.observePlayerState(4);check(replies.equals(List.of(false,true)),"replacement lost completion");
  for(int mode=0;mode<5;mode++){
   r=new Runtime();replies.clear();if(mode==0)r.prepared=false;else if(mode==1)r.player=null;else if(mode==2)r.parked=true;else if(mode==3)r.load++;else r.failPause=true;
   r.pauseForCapture(7,replies::add);check(replies.equals(List.of(false)),"invalid capture accepted: "+mode);
  }
  r=new Runtime();replies.clear();r.pauseForCapture(7,replies::add);r.finishCapturePause(false);r.observePlayerState(4);
  check(replies.equals(List.of(false)),"cancelled capture revived");
  System.out.println("PASS: actual state acknowledgement, pending restart, timeout, replacement, invalid source, failure and cancellation");
 }
}'''.replace('METHODS',methods)
with tempfile.TemporaryDirectory(prefix='pili-capture-pause-') as temp:
 p=Path(temp)/'Check.java';p.write_text(fixture)
 subprocess.run(['javac','--release','17','-d',temp,str(p)],check=True)
 subprocess.run(['java','-ea','-cp',temp,'Check'],check=True)
