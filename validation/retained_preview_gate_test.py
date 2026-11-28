"""Run retained preview callbacks against the production output-ready gate."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]).read_text() if len(sys.argv) > 1 else (root / 'android/app/src/main/java/com/example/piliplus/official/OfficialRuntime.java').read_text()
def method(signature):
    start = source.index(signature)
    opening = source.index('{', start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

fixture = r'''
import java.util.*;
import java.lang.reflect.*;
public class Check {
 public interface First { void onFirstFrame(); }
 static class Surface {}
 static class Bundle extends HashMap<String,Object> {boolean getBoolean(String k){return Boolean.TRUE.equals(get(k));}void putBoolean(String k,boolean v){put(k,v);}}
 static class Worker {List<Runnable> jobs=new ArrayList<>();void post(Runnable r){jobs.add(r);}void flush(){while(!jobs.isEmpty())jobs.remove(0).run();}}
 interface Action {void run() throws Exception;}
 static class Runtime {
  final ClassLoader loader=Check.class.getClassLoader();
  final Worker worker=new Worker();
  final Bundle openRequest=new Bundle();
  final List<String> events=new ArrayList<>();
  Object player=new Object(),externalOutput=new Object(),externalRenderer=new Object(),hdrSurface;
  Surface outputSurface=new Surface();
  long generation=7,startPosition=1000;
  boolean retainedResume=true,wantedPlaying,firstVideoFrameDelivered,initialOutputReady,pendingFirstVideoFrame,initialSeekComplete=true;
  int initialWatches;boolean watching;
  First listener;
  Class<?> cls(String name){return First.class;}
  Object invoke(Object receiver,String name,Object... args){if(name.equals("setOnFirstFrameListener"))listener=(First)args[0];return null;}
  void run(long token,Action action){if(token!=generation||player==null)return;try{action.run();}catch(Exception e){throw new RuntimeException(e);}}
  void emit(String name){events.add(name);}
  void releaseRetainedHdrSurface(){}
  void releaseExternalRenderer(){}
  void watchInitialOutput(){if(!watching){watching=true;initialWatches++;}}
  void cancelInitialOutput(){watching=false;}
  // METHODS
  First attach()throws Exception{watchResumedOutput(outputSurface);return listener;}
  void notify(First f){f.onFirstFrame();worker.flush();}
 }
 static void check(boolean value,String why){if(!value)throw new AssertionError(why);}
 public static void main(String[] args)throws Exception {
  Runtime auto=new Runtime();auto.openRequest.putBoolean("waitForPlaybackOutput",true);
  First first=auto.attach();auto.notify(first);
  check(auto.events.equals(List.of("retained_video_preview"))&&!auto.initialOutputReady&&!auto.firstVideoFrameDelivered,"Paused preview bypassed pending autoplay output gate");
  check(auto.pendingFirstVideoFrame&&auto.initialWatches==1,"Preview evidence was discarded instead of waiting for output");
  auto.notify(first);check(auto.initialWatches==1&&Collections.frequency(auto.events,"first_video_frame")==0,"Duplicate preview restarted output wait");
  auto.wantedPlaying=true;auto.initialOutputReady=true;auto.deliverFirstVideoFrame();
  check(Collections.frequency(auto.events,"first_video_frame")==1&&!auto.retainedResume,"Ready playback did not hand off once");
  Runtime cancel=new Runtime();cancel.openRequest.putBoolean("waitForPlaybackOutput",true);cancel.notify(cancel.attach());
  cancel.finishInitialOutputWait();check(cancel.events.equals(List.of("retained_video_preview","first_video_frame"))&&!cancel.watching,"Pause after preview left an indefinite cover");
  Runtime earlyPause=new Runtime();earlyPause.openRequest.putBoolean("waitForPlaybackOutput",true);First delayed=earlyPause.attach();
  earlyPause.finishInitialOutputWait();earlyPause.notify(delayed);
  check(earlyPause.events.equals(List.of("retained_video_preview","first_video_frame")),"Pause before preview lost paused frame");
  Runtime paused=new Runtime();paused.notify(paused.attach());
  check(paused.events.equals(List.of("retained_video_preview","first_video_frame"))&&paused.retainedResume,"Actually paused return must show its frame");
  Runtime playing=new Runtime();playing.wantedPlaying=true;playing.notify(playing.attach());
  check(playing.events.equals(List.of("retained_video_preview")),"Preview callback bypassed active resume wait");
  Runtime seeking=new Runtime();seeking.initialSeekComplete=false;seeking.notify(seeking.attach());
  check(seeking.events.isEmpty()&&!seeking.firstVideoFrameDelivered,"Unsettled seek displayed an old frame");
  Runtime moved=new Runtime();moved.wantedPlaying=true;First atOldPosition=moved.attach();moved.startPosition++;moved.notify(atOldPosition);
  check(moved.events.isEmpty(),"Previous position emitted a retained preview");
  Runtime shown=new Runtime();shown.retainedResume=false;shown.firstVideoFrameDelivered=true;shown.notify(shown.attach());
  check(shown.events.equals(List.of("first_video_frame")),"Existing playback lost replacement-window notification");
  for(int invalid=0;invalid<3;invalid++){
   Runtime stale=new Runtime();First old=stale.attach();old.onFirstFrame();
   if(invalid==0)stale.outputSurface=new Surface();else if(invalid==1)stale.generation++;else stale.player=null;
   stale.worker.flush();check(stale.events.isEmpty()&&!stale.pendingFirstVideoFrame,"Stale callback changed output state");
  }
  System.out.println("PASS: pending autoplay, duplicate preview, output ready, pause before/after preview, paused return, playing resume, reattachment and stale callbacks");
 }
}
'''.replace('// METHODS', '\n'.join(method(s) for s in ['private void watchResumedOutput(', 'private void deliverFirstVideoFrame()', 'private boolean waitForInitialOutput()', 'private void finishInitialOutputWait()']))
with tempfile.TemporaryDirectory(prefix='pili-retained-preview-') as temp:
    f=Path(temp)/'Check.java';f.write_text(fixture)
    subprocess.run(['javac','--release','17','-d',temp,str(f)],check=True)
    subprocess.run(['java','-ea','-cp',temp,'Check'],check=True)
