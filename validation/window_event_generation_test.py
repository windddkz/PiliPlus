"""Exercise production window/event methods with a delayed service-to-UI message."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
plugin=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlayerPlugin.java').read_text()
runtime=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialRuntime.java').read_text()
def method(source,signature):
    start=source.index(signature);opening=source.index('{',start);depth=1;end=opening+1
    while depth:
        depth+=(source[end]=='{')-(source[end]=='}');end+=1
    return source[start:end]
body=method(plugin,'        } else if (message.what == OfficialPlaybackService.EVENT) {').split('{',1)[1].rsplit('}',1)[0]
assert 'emit(event);' in body
fixture=r'''
import java.util.*;
public class Check {
 static class OfficialVideoFrames {static void trace(String ignored){}}
 static class Bundle extends HashMap<String,Object> {
  Bundle(){} Bundle(Bundle b){super(b);}
  void putBoolean(String k,boolean v){put(k,v);} boolean getBoolean(String k){return Boolean.TRUE.equals(get(k));}
  void putFloatArray(String k,float[] v){put(k,v);} float[] getFloatArray(String k){return (float[])get(k);}
  void putParcelable(String k,Object v){put(k,v);} <T>T getParcelable(String k){return (T)get(k);}
  void putInt(String k,int v){put(k,v);} int getInt(String k){return getInt(k,0);} int getInt(String k,int fallback){return containsKey(k)?(Integer)get(k):fallback;}
  void putLong(String k,long v){put(k,v);} long getLong(String k){return getLong(k,0);} long getLong(String k,long fallback){return containsKey(k)?(Long)get(k):fallback;}
  void putString(String k,String v){put(k,v);} String getString(String k){return (String)get(k);} String getString(String k,String fallback){return containsKey(k)?(String)get(k):fallback;}
 }
 static class Build {static class VERSION {static int SDK_INT=33;}}
 static class Surface {boolean valid=true;boolean isValid(){return valid;}void release(){valid=false;}}
 static class SurfaceControl {boolean isValid(){return true;}void release(){}}
 static class HostView {SurfaceControl getSurfaceControl(){return new SurfaceControl();}int getWidth(){return 100;}int getHeight(){return 100;}}
 static class Window {String key="A";int reveals;Surface captured;float[] transform;boolean held;void firstFrame(boolean paused){held=paused;if(!paused)reveal();}void advance(){if(held)reveal();}void reveal(){held=false;reveals++;}void setCaptureSurface(Surface s,float[] t){transform=t;if(captured!=null)captured.release();captured=s;}}
 static class Frames {
  int releases;java.util.function.BooleanSupplier captureGuard;
  void release(String key){releases++;}
  Window bound;
  void capture(Window w,String key,java.util.function.BooleanSupplier guard,java.util.function.BiConsumer<Runnable,Runnable> prepare,Runnable done){bound=w;captureGuard=guard;if(prepare==null)done.run();else prepare.accept(done,done);}
 }
 static class Call {
  String method="retainVideoFrame";boolean pause;
  @SuppressWarnings("unchecked") <T>T argument(String key){return (T)(key.equals("pauseBeforeCapture")?Boolean.valueOf(pause):key.equals("frameKey")?"A":Long.valueOf(7));}
 }
 static class MethodChannel {interface Result {void success(Object value);void error(String code,String message,Object details);void notImplemented();}}
 static class Result implements MethodChannel.Result {public void success(Object value){}public void error(String c,String m,Object d){}public void notImplemented(){}}
 static class Plugin {
  int surfaceGeneration=1,frameReadySurfaceGeneration=-1;boolean frameRendered;boolean allowPausedFrame=true;
  long frameLoad=7,session=1;boolean closing;String frameKey="A",lastStage;
  Number number(Call call,String key,int fallback){return call.argument(key);}
  Surface surface=new Surface();HostView hostView=new HostView();Window frameWindow=new Window();Frames videoFrames=new Frames();
  MethodChannel.Result pauseResult;
  void send(String op,Bundle data,MethodChannel.Result result,Runnable success){if(!op.equals("pauseForCapture"))throw new AssertionError(op);pauseResult=result;}
  List<Map<String,Object>> forwarded=new ArrayList<>();
  void emit(Map<String,Object> event){forwarded.add(event);}
  // PLUGIN_METHODS
  boolean receiveEvent(Bundle data){
   Surface frameSurface=data.getParcelable("frameSurface");data.remove("frameSurface");
   float[] frameTransform=data.getFloatArray("frameTransform");data.remove("frameTransform");
   try {
    // EVENT_BODY
    return true;
   } finally {if(frameSurface!=null)frameSurface.release();}
  }
 }
 interface Events {void send(Bundle event);}
 static class Hdr {Surface surface=new Surface();float[] frameTransform={-1,1,1,0};}
 static class Native {
  Hdr hdrSurface;boolean wantedPlaying=true,parked,playbackBuffering;
  int cancellations;void cancelInitialOutput(){cancellations++;}
  int outputWindowGeneration=-1,windowWidth,windowHeight;long load=7;SurfaceControl outputParent;
  Bundle event;Events events=value->event=new Bundle(value);
  void releaseRetainedHdrSurface(){}void updateHdrSurface(){}
  // NATIVE_METHODS
 }
 static void check(boolean value,String message){if(!value)throw new AssertionError(message);}
 public static void main(String[] args) throws Exception {
  for(int api:new int[]{26,33,36}){
   Build.VERSION.SDK_INT=api;Plugin p=new Plugin();Native n=new Native();
   Bundle firstWindow=p.windowData(p.surface);p.frameLoad++;
   check(firstWindow.getLong("load")==7&&p.windowData(p.surface).getLong("load")==8,
     "Output window lost its media owner during replacement");p.frameLoad--;
   n.outputWindow(p.windowData(p.surface));n.emit("first_video_frame");
   p.receiveEvent(n.event);check(p.frameWindow.reveals==1&&p.forwarded.size()==1,"Current window not delivered");
   Bundle late=new Bundle(n.event);p.surfaceGeneration++;p.frameRendered=false;p.forwarded.clear();p.frameWindow=new Window();
   p.receiveEvent(late);check(p.frameWindow.reveals==0&&p.forwarded.isEmpty()&&!p.frameRendered,"Old window event revealed replacement window");
   n.outputWindow(p.windowData(p.surface));n.emit("first_video_frame");p.receiveEvent(n.event);
   check(p.frameWindow.reveals==1&&p.frameReadySurfaceGeneration==p.surfaceGeneration,"Replacement window not delivered");
   p.retain(new Call(),new Result());check(p.videoFrames.captureGuard.getAsBoolean(),"Current capture rejected");
   Window original=p.videoFrames.bound;p.surfaceGeneration++;
   check(p.videoFrames.captureGuard.getAsBoolean()&&p.videoFrames.bound==original,"New foreground window invalidated bound outgoing capture");
   n.outputWindow(p.windowData(p.surface));n.emit("first_video_frame");p.receiveEvent(n.event);
   check(p.videoFrames.captureGuard.getAsBoolean(),"Same source lost while window identity is checked by capture owner");
   p.frameLoad++;check(!p.videoFrames.captureGuard.getAsBoolean(),"Replaced media accepted old capture");p.frameLoad--;
   p.session++;check(!p.videoFrames.captureGuard.getAsBoolean(),"Replaced session accepted old capture");p.session--;
   p.retain(new Call(),new Result());check(p.videoFrames.captureGuard.getAsBoolean(),"Replacement capture rejected");
   Call departure=new Call();departure.pause=true;p.retain(departure,new Result());
   check(p.pauseResult!=null,"Departure did not request native pause");
   original=p.videoFrames.bound;p.frameWindow=new Window();
   check(p.videoFrames.bound==original&&p.videoFrames.captureGuard.getAsBoolean(),"Deferred request retargeted incoming window");
   p.pauseResult.success(null);
   int count=p.forwarded.size();Bundle missing=new Bundle(n.event);missing.remove("surfaceGeneration");p.receiveEvent(missing);
   check(p.forwarded.size()==count,"Missing window identity accepted");
   p.surface=null;p.receiveEvent(n.event);check(p.forwarded.size()==count,"Detached window accepted");
   p.surface=new Surface();p.surface.valid=false;p.receiveEvent(n.event);check(p.forwarded.size()==count,"Invalid surface accepted");
   p.surface.valid=true;p.frameWindow.key="B";p.receiveEvent(n.event);check(p.forwarded.size()==count,"Other page window accepted");
   p.frameWindow.key="A";p.surfaceGeneration++;n.outputWindow(p.windowData(null));
   check(n.outputWindowGeneration==p.surfaceGeneration,"Detach failed to advance service window identity");
   n.emit("buffering");p.receiveEvent(n.event);check(p.forwarded.size()==count+1,"Unrelated event lost");
   n.emit("error");p.receiveEvent(n.event);check(p.videoFrames.releases==1&&p.forwarded.size()==count+2,"Error forwarding changed");
  }
  Plugin p=new Plugin();Native n=new Native();n.hdrSurface=new Hdr();
  n.outputWindow(p.windowData(p.surface));n.emit("first_video_frame");
  check(n.cancellations==1,"Changed HDR window kept the previous output wait");
  p.receiveEvent(new Bundle(n.event));check(p.frameWindow.captured==n.hdrSurface.surface,"HDR capture source missing");
  check(!p.forwarded.get(0).containsKey("frameSurface"),"Android Surface leaked into Dart codec");
  check(p.frameWindow.transform[0]==-1&&!p.forwarded.get(0).containsKey("frameTransform"),"HDR geometry lost or leaked");
  n.hdrSurface=new Hdr();n.hdrSurface.frameTransform=new float[]{1,-1,0,1};n.emit("frame_transform");
  p.frameRendered=false;p.receiveEvent(new Bundle(n.event));
  check(p.frameWindow.transform[1]==-1&&p.frameWindow.reveals==1&&!p.frameRendered&&p.forwarded.size()==1,"Transform update revealed unrendered window or leaked into Dart");
  // A paused HDR decoder keeps its buffer when only the UI window is replaced.
  p.frameRendered=true;p.surfaceGeneration++;n.outputWindow(p.windowData(p.surface));
  n.hdrSurface=new Hdr();n.hdrSurface.frameTransform=new float[]{1,-1,0,1};n.emit("frame_transform");p.receiveEvent(new Bundle(n.event));
  p.retain(new Call(),new Result());
  check(p.videoFrames.captureGuard.getAsBoolean(),"Reattached HDR window rejected its already rendered decoder buffer");
  check(p.frameWindow.reveals==1&&p.forwarded.size()==1,"HDR geometry update manufactured a first-frame event");
  p.frameRendered=false;n.hdrSurface=new Hdr();n.hdrSurface.frameTransform=new float[]{1,-1,0,1};n.emit("frame_transform");p.receiveEvent(new Bundle(n.event));p.retain(new Call(),new Result());
  check(!p.videoFrames.captureGuard.getAsBoolean(),"HDR transform accepted before a real first frame");
  p.frameRendered=true;
  Surface wrongLoad=new Surface();Bundle wrong=new Bundle(n.event);wrong.putLong("load",6);wrong.putParcelable("frameSurface",wrongLoad);p.receiveEvent(wrong);
  check(!wrongLoad.valid&&p.frameWindow.transform[1]==-1,"Old load transform accepted or leaked");
  Surface stale=new Surface();Bundle late=new Bundle(n.event);late.putParcelable("frameSurface",stale);p.surfaceGeneration++;
  p.receiveEvent(late);check(!stale.valid,"Rejected HDR event leaked Surface");
  n.hdrSurface=null;n.outputWindow(p.windowData(p.surface));n.emit("first_video_frame");p.receiveEvent(new Bundle(n.event));
  check(p.frameWindow.captured==null,"SDR first frame retained old HDR capture source");
  Plugin paused=new Plugin();Native pausedNative=new Native();pausedNative.wantedPlaying=false;
  pausedNative.outputWindow(paused.windowData(paused.surface));pausedNative.emit("first_video_frame");
  paused.receiveEvent(new Bundle(pausedNative.event));check(paused.frameWindow.held&&paused.frameWindow.reveals==0,"Paused preview replaced retained pixels");
  Bundle state=new Bundle();state.putString("event","state");state.putLong("load",6);state.putBoolean("playing",true);
  paused.receiveEvent(state);check(paused.frameWindow.held,"Old playing state released current paused frame");
  state.putLong("load",7);paused.receiveEvent(state);check(!paused.frameWindow.held&&paused.frameWindow.reveals==1,"Real playback left stale paused overlay");
  paused.receiveEvent(new Bundle(pausedNative.event));Bundle seek=new Bundle();seek.putLong("load",7);seek.putString("event","seek_complete");
  paused.receiveEvent(seek);check(!paused.frameWindow.held,"Paused seek left stale overlay");
  paused.allowPausedFrame=false;paused.receiveEvent(new Bundle(pausedNative.event));check(!paused.frameWindow.held,"First frame ignored an earlier user seek/play");
  Native parked=new Native();parked.parked=true;parked.emit("first_video_frame");
  check(parked.event==null,"Parked session emitted a visible frame");
  parked.emit("error");check("error".equals(parked.event.getString("event")),"Parked failure hidden from owner");
  System.out.println("PASS: three API levels, current/late/missing/detached/invalid/mismatched windows and ordinary events");
 }
}
'''
fixture=fixture.replace('// PLUGIN_METHODS',method(plugin,'private boolean matchingFrameWindow(')+'\n'+method(plugin,'private Bundle windowData(')+'\n'+method(plugin,'private static String frameKey(')+'\nvoid retain(Call call,Result result){'+method(plugin,'        if (call.method.equals("retainVideoFrame")) {')+'}')
fixture=fixture.replace('// EVENT_BODY',body)
fixture=fixture.replace('// NATIVE_METHODS',method(runtime,'void outputWindow(')+'\n'+method(runtime,'private void emit(Bundle data)')+'\n'+method(runtime,'private void emit(String name)'))
with tempfile.TemporaryDirectory(prefix='pili-window-event-') as temp:
    path=Path(temp)/'Check.java';path.write_text(fixture)
    subprocess.run(['javac','--release','17','-Xlint:none','-d',temp,str(path)],check=True)
    subprocess.run(['java','-ea','-cp',temp,'Check'],check=True)
