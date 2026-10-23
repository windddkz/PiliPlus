"""Run the actual retained-frame owner against a deterministic Android event loop."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
sources = {
    'android/util/Log.java': 'package android.util; public class Log { public static final int DEBUG=3; public static boolean isLoggable(String t,int l){return false;} public static int d(String t,String m){return 0;} }',
    'android/content/ComponentCallbacks2.java': '''package android.content;
public interface ComponentCallbacks2 { int TRIM_MEMORY_RUNNING_LOW=10;
void onTrimMemory(int level);void onLowMemory();void onConfigurationChanged(android.content.res.Configuration c); }''',
    'android/content/Context.java': '''package android.content;
public class Context { public void registerComponentCallbacks(ComponentCallbacks2 c){} public void unregisterComponentCallbacks(ComponentCallbacks2 c){} }''',
    'android/content/res/Configuration.java': 'package android.content.res; public class Configuration {}',
    'android/graphics/Color.java': 'package android.graphics; public class Color { public static final int BLACK=0; }',
    'android/graphics/Bitmap.java': '''package android.graphics;
public class Bitmap { public enum Config { ARGB_8888 } public boolean recycled;
public static Bitmap createBitmap(int w,int h,Config c){return new Bitmap();} public void recycle(){recycled=true;} }''',
    'android/os/Handler.java': '''package android.os;
import java.util.*;
public class Handler { long now; Map<Runnable,Long> tasks=new LinkedHashMap<>();
public void postDelayed(Runnable r,long delay){tasks.put(r,now+delay);} public void removeCallbacks(Runnable r){tasks.remove(r);}
public void advance(long ms){now+=ms; for(var e:new ArrayList<>(tasks.entrySet()))if(e.getValue()<=now && tasks.remove(e.getKey())!=null)e.getKey().run();} }''',
    'android/view/Surface.java': 'package android.view; public class Surface { public boolean released; public boolean isValid(){return !released;} public void release(){released=true;} }',
    'android/view/SurfaceView.java': '''package android.view;
public class SurfaceView { public SurfaceView(android.content.Context c){} public SurfaceView getHolder(){return this;} public Surface getSurface(){return new Surface();} }''',
    'android/view/PixelCopy.java': '''package android.view;
public class PixelCopy { public static final int SUCCESS=0; public interface Listener{void done(int r);}
public static Surface source; public static boolean delayed; public static Listener pending; public static android.graphics.Bitmap bitmap;
public static void request(Surface s,android.graphics.Bitmap b,Listener l,android.os.Handler h){source=s;bitmap=b;if(delayed)pending=l;else l.done(SUCCESS);} }''',
    'android/widget/FrameLayout.java': '''package android.widget;
public class FrameLayout { public static final int VISIBLE=0,GONE=8; public static class LayoutParams {public LayoutParams(int a,int b){}}
public FrameLayout(android.content.Context c){} public void addView(Object v,LayoutParams p){} public int getWidth(){return 1200;} public int getHeight(){return 675;} }''',
    'android/widget/ImageView.java': '''package android.widget;
public class ImageView { public enum ScaleType {FIT_CENTER} public int visibility=8; public Object drawable;
public ImageView(android.content.Context c){} public void setScaleType(ScaleType s){} public void setBackgroundColor(int c){}
public void setImageBitmap(android.graphics.Bitmap b){drawable=b;} public void setImageDrawable(Object b){drawable=b;} public void setVisibility(int v){visibility=v;} }''',
    'com/example/piliplus/official/FlutterRootFrameHandoff.java': '''package com.example.piliplus.official;
 public class FlutterRootFrameHandoff { static boolean delayed; static Runnable pending;
 static void afterPendingFrame(Object v,Runnable done){if(delayed)pending=done;else done.run();} }''',
    'com/example/piliplus/official/Check.java': '''package com.example.piliplus.official;
import android.content.Context;import android.os.Handler;import android.widget.ImageView;import android.view.PixelCopy;
public class Check {
static void setSource(OfficialVideoFrames.Window w,android.view.Surface s)throws Exception {
try {w.getClass().getDeclaredMethod("setCaptureSurface",android.view.Surface.class).invoke(w,s);}
catch(NoSuchMethodException ignored) {} // Replay pre-fix production class without the new handoff.
}
static void check(boolean b,String s){if(!b)throw new AssertionError(s);}
static boolean shown(OfficialVideoFrames.Window w)throws Exception {var f=w.getClass().getDeclaredField("still");f.setAccessible(true);var v=(ImageView)f.get(w);return v.visibility==0 && v.drawable!=null;}
public static void main(String[] args)throws Exception {
Context c=new Context();Handler h=new Handler();OfficialVideoFrames f=new OfficialVideoFrames(c,h);
var departing=f.new Window(c,1,"A","page-A");int[] done={0};f.capture(departing,"A",()->true,()->done[0]++);
check(done[0]==1&&shown(departing),"capture visible");departing.dispose();
var returning=f.new Window(c,2,"A","page-A");check(shown(returning),"return restores last frame");
h.advance(2500);check(shown(returning),"slow return must retain image until first frame");
returning.reveal();check(!shown(returning),"first frame reveals output");
var failed=f.new Window(c,3,"A","page-A");f.release("A");check(!shown(failed),"failure clears visible frame");
check(!shown(f.new Window(c,4,"A","page-A")),"failure evicts cached frame");
f.capture(returning,"A",()->true,()->{});returning.retarget("B");check(shown(returning),"same-page handoff retains old pixels until new first frame");
f.release("A");check(shown(returning),"old media release cannot remove new owner still");
returning.retarget("C");check(shown(returning),"rapid second switch keeps pending still");
f.release("C");check(!shown(returning),"new media failure releases retained pixels");
returning.retarget("A");f.capture(returning,"A",()->true,()->{});
var trim=f.new Window(c,5,"A","page-A");check(shown(trim),"cached A exists");f.onTrimMemory(10);check(!shown(trim),"memory pressure clears frame");
PixelCopy.delayed=true;f.capture(trim,"A",()->true,()->done[0]++);h.advance(51);PixelCopy.pending.done(0);
check(done[0]==2&&PixelCopy.bitmap.recycled&&!shown(trim),"late copy cannot revive expired capture");PixelCopy.delayed=false;
PixelCopy.delayed=true;f.capture(trim,"A",()->true,()->done[0]++);trim.retarget("D");PixelCopy.pending.done(0);
check(done[0]==3&&PixelCopy.bitmap.recycled&&!shown(trim),"late copy cannot attach to a new window owner");PixelCopy.delayed=false;trim.retarget("A");
f.capture(trim,"A",()->true,()->{});trim.dispose();check(!shown(trim),"dispose clears image");
for(int i=0;i<6;i++){var w=f.new Window(c,10+i,"K"+i,"p"+i);f.capture(w,"K"+i,()->true,()->{});w.dispose();}
check(!shown(f.new Window(c,30,"K0","p0")),"cache stays bounded");
var last=f.new Window(c,31,"K5","p5");check(shown(last),"newest frame remains");f.close();check(!shown(last),"close releases all");
// A failed load can schedule cleanup before a retry captures this same page again.
var retry=new OfficialVideoFrames(c,h);var a=retry.new Window(c,40,"A","page-A");
retry.capture(a,"A",()->true,()->{});FlutterRootFrameHandoff.delayed=true;
retry.releaseAfterHandoff("A");retry.capture(a,"A",()->true,()->{});
FlutterRootFrameHandoff.pending.run();check(shown(a),"old release removed newer captured frame");
retry.releaseAfterHandoff("A");PixelCopy.delayed=true;
retry.capture(a,"A",()->true,()->{});FlutterRootFrameHandoff.pending.run();PixelCopy.pending.done(0);
check(shown(a)&&!PixelCopy.bitmap.recycled,"old release cancelled newer capture");PixelCopy.delayed=false;
retry.releaseAfterHandoff("A");FlutterRootFrameHandoff.pending.run();check(!shown(a),"unchanged frame was not released");
retry.capture(a,"A",()->true,()->{});retry.releaseAfterHandoff("A");
var b=retry.new Window(c,41,"B","page-B");PixelCopy.delayed=true;retry.capture(b,"B",()->true,()->{});
FlutterRootFrameHandoff.pending.run();check(!shown(a),"unrelated capture blocked release");PixelCopy.pending.done(0);
check(shown(b),"release cancelled unrelated capture");PixelCopy.delayed=false;
retry.capture(a,"A",()->true,()->{});PixelCopy.delayed=true;
retry.capture(a,"A",()->true,()->done[0]++);int beforeRelease=done[0];retry.releaseAfterHandoff("A");
check(done[0]==beforeRelease+1&&shown(a),"release must cancel old capture but retain visible pixels until handoff");
PixelCopy.pending.done(0);check(PixelCopy.bitmap.recycled,"old capture survived release request");
FlutterRootFrameHandoff.pending.run();check(!shown(a),"old capture prevented final release");PixelCopy.delayed=false;
retry.capture(a,"A",()->true,()->{});retry.releaseAfterHandoff("A");a.dispose();
var replacement=retry.new Window(c,42,"A","page-A");retry.capture(replacement,"A",()->true,()->{});
FlutterRootFrameHandoff.pending.run();check(shown(replacement),"old window cleanup removed replacement capture");
retry.close();FlutterRootFrameHandoff.delayed=false;
var navigation=new OfficialVideoFrames(c,h);var outgoing=navigation.new Window(c,50,"old","old-page");
boolean[] active={true};PixelCopy.delayed=true;
navigation.capture(outgoing,"old",()->active[0],()->{});active[0]=false;
var incoming=navigation.new Window(c,51,"new","new-page");PixelCopy.pending.done(0);
check(shown(outgoing)&&!shown(incoming),"new page activation discarded valid outgoing-window capture");
PixelCopy.delayed=false;navigation.release("old");active[0]=true;PixelCopy.delayed=true;
navigation.capture(outgoing,"old",()->active[0],()->{});outgoing.captureGeneration++;PixelCopy.pending.done(0);
check(PixelCopy.bitmap.recycled&&!shown(outgoing),"replaced source surface accepted stale copy");
navigation.capture(outgoing,"old",()->active[0],()->{});outgoing.retarget("old");PixelCopy.pending.done(0);
check(PixelCopy.bitmap.recycled&&!shown(outgoing),"same-page reopen accepted stale copy");
PixelCopy.delayed=false;navigation.close();
var hdr=new OfficialVideoFrames(c,h);var hw=hdr.new Window(c,60,"hdr","hdr-page");
var actualHdr=new android.view.Surface();setSource(hw,actualHdr);
hdr.capture(hw,"hdr",()->true,()->{});
check(PixelCopy.source==actualHdr&&shown(hw),"HDR retention copied empty ordinary Surface");
hw.retarget("hdr");check(actualHdr.released,"reopen leaked borrowed HDR Surface");
var replacedHdr=new android.view.Surface();var currentHdr=new android.view.Surface();
setSource(hw,replacedHdr);setSource(hw,currentHdr);
check(replacedHdr.released&&!currentHdr.released,"capture source replacement ownership");
PixelCopy.delayed=true;hdr.capture(hw,"hdr",()->true,()->{});setSource(hw,null);PixelCopy.pending.done(0);
check(currentHdr.released&&PixelCopy.bitmap.recycled,"old HDR copy accepted after source replacement");
PixelCopy.delayed=false;var disposedHdr=new android.view.Surface();setSource(hw,disposedHdr);hw.dispose();
check(disposedHdr.released,"disposed window leaked HDR Surface");
var cw=hdr.new Window(c,61,"hdr2","hdr-page2");var closedHdr=new android.view.Surface();setSource(cw,closedHdr);hdr.close();
check(closedHdr.released,"closed owner leaked HDR Surface");
System.out.println("retained frame lifecycle checks passed");
} }''',
}
with tempfile.TemporaryDirectory(prefix='pili-frame-check-') as tmp:
    work = Path(tmp)
    files = []
    for name, content in sources.items():
        p = work / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content)
        files.append(str(p))
    actual = root / 'android/app/src/main/java/com/example/piliplus/official/OfficialVideoFrames.java'
    subprocess.run(['javac', '-d', str(work), *files, str(actual)], check=True)
    subprocess.run(['java', '-cp', str(work), 'com.example.piliplus.official.Check'], check=True)
