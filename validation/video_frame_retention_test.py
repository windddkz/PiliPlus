"""Run the actual retained-frame owner against a deterministic Android event loop."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
sources = {
    'com/example/piliplus/official/OfficialHdrFrame.java': '''package com.example.piliplus.official;
import android.graphics.Bitmap;import android.view.SurfaceView;import java.util.function.Consumer;
final class OfficialHdrFrame {static Bitmap bitmap(int w,int h,boolean hdr){return Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);}
static boolean enabled;static int visible,closed;static Bitmap last;static float[] lastLayout;static int draws;boolean showing;
static boolean isHdr(Bitmap b){return enabled&&android.os.Build.VERSION.SDK_INT>=34;}OfficialHdrFrame(SurfaceView v,Consumer<Bitmap> f){}void show(Bitmap b,float[] t,float[] l){last=b;lastLayout=l;draws++;if(!showing){showing=true;visible++;}}void clear(){if(showing){showing=false;visible--;}}void close(){clear();closed++;}}
''',
    'android/os/Build.java': 'package android.os;public class Build {public static class VERSION {public static int SDK_INT=36;}}',
    'android/util/Log.java': 'package android.util; public class Log { public static final int DEBUG=3; public static boolean isLoggable(String t,int l){return false;} public static int d(String t,String m){return 0;} }',
    'android/content/ComponentCallbacks2.java': '''package android.content;
public interface ComponentCallbacks2 { int TRIM_MEMORY_RUNNING_LOW=10;
void onTrimMemory(int level);void onLowMemory();void onConfigurationChanged(android.content.res.Configuration c); }''',
    'android/content/Context.java': '''package android.content;
public class Context { public void registerComponentCallbacks(ComponentCallbacks2 c){} public void unregisterComponentCallbacks(ComponentCallbacks2 c){} }''',
    'android/content/res/Configuration.java': 'package android.content.res; public class Configuration {}',
    'android/graphics/Color.java': 'package android.graphics; public class Color { public static final int BLACK=0; }',
    'android/graphics/Bitmap.java': '''package android.graphics;
public class Bitmap { public enum Config { ARGB_8888 } public boolean recycled; public int width,height;public int[] pixels;
public int getWidth(){return width;}public int getHeight(){return height;}
public static Bitmap createBitmap(int w,int h,Config c){Bitmap b=new Bitmap();b.width=w;b.height=h;b.pixels=new int[w*h];return b;} public void recycle(){recycled=true;} }''',
    'android/graphics/Paint.java': 'package android.graphics; public class Paint {public static final int FILTER_BITMAP_FLAG=2;public Paint(int flags){}}',
    'android/graphics/Matrix.java': 'package android.graphics; public class Matrix {float sx=1,sy=1,tx,ty;public void setScale(float x,float y){sx=x;sy=y;}public void postTranslate(float x,float y){tx=x;ty=y;}}',
    'android/graphics/Canvas.java': '''package android.graphics;
public class Canvas {Bitmap dst;public Canvas(Bitmap b){dst=b;}public void drawColor(int c){java.util.Arrays.fill(dst.pixels,c);}
public void drawBitmap(Bitmap src,Matrix m,Paint p){for(int y=0;y<dst.height;y++)for(int x=0;x<dst.width;x++){
int sx=(int)Math.floor((x+.5-m.tx)/m.sx),sy=(int)Math.floor((y+.5-m.ty)/m.sy);
if(sx>=0&&sx<src.width&&sy>=0&&sy<src.height)dst.pixels[y*dst.width+x]=src.pixels[sy*src.width+sx];}}}''',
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
public static Surface source; public static boolean edgePattern; public static boolean delayed; public static Listener pending; public static android.graphics.Bitmap bitmap;
public static void request(Surface s,android.graphics.Bitmap b,Listener l,android.os.Handler h){source=s;bitmap=b;for(int y=0;y<b.height;y++)for(int x=0;x<b.width;x++)b.pixels[y*b.width+x]=edgePattern?(x<b.width/5||x>=b.width*4/5?9:5):1+(x>=b.width/2?1:0)+(y>=b.height/2?2:0);if(delayed)pending=l;else l.done(SUCCESS);} }''',
    'android/widget/FrameLayout.java': '''package android.widget;
public class FrameLayout { public static final int VISIBLE=0,GONE=8; public static class LayoutParams {public LayoutParams(int a,int b){}}
public FrameLayout(android.content.Context c){} public void addView(Object v,LayoutParams p){} public int getWidth(){return 1200;} public int getHeight(){return 675;} }''',
    'android/widget/ImageView.java': '''package android.widget;
public class ImageView { public enum ScaleType {FIT_CENTER} public int visibility=8; public Object drawable; public float sx=1,sy=1;public void setScaleX(float x){sx=x;}public void setScaleY(float y){sy=y;}
public ImageView(android.content.Context c){} public void setScaleType(ScaleType s){} public void setBackgroundColor(int c){}
public void setImageBitmap(android.graphics.Bitmap b){drawable=b;} public void setImageDrawable(Object b){drawable=b;} public void setVisibility(int v){visibility=v;} }''',
    'com/example/piliplus/official/FlutterRootFrameHandoff.java': '''package com.example.piliplus.official;
 public class FlutterRootFrameHandoff { static boolean delayed; static Runnable pending;
 static void afterPendingFrame(Object v,Runnable done){if(delayed)pending=done;else done.run();} }''',
    'com/example/piliplus/official/Check.java': '''package com.example.piliplus.official;
import android.content.Context;import android.os.Handler;import android.widget.ImageView;import android.view.PixelCopy;
public class Check {
static void setSource(OfficialVideoFrames.Window w,android.view.Surface s)throws Exception {
w.setCaptureSurface(s,s==null?null:new float[]{1,1,0,0});
}
static void check(boolean b,String s){if(!b)throw new AssertionError(s);}
static android.graphics.Bitmap image(OfficialVideoFrames.Window w)throws Exception {var f=w.getClass().getDeclaredField("still");f.setAccessible(true);return (android.graphics.Bitmap)((ImageView)f.get(w)).drawable;}
static ImageView view(OfficialVideoFrames.Window w)throws Exception {var f=w.getClass().getDeclaredField("still");f.setAccessible(true);return (ImageView)f.get(w);}
static int pixel(OfficialVideoFrames.Window w,float x,float y)throws Exception {var b=image(w);return b.pixels[(int)(y*b.height)*b.width+(int)(x*b.width)];}
static boolean shown(OfficialVideoFrames.Window w)throws Exception {var f=w.getClass().getDeclaredField("still");f.setAccessible(true);var v=(ImageView)f.get(w);return v.visibility==0 && v.drawable!=null;}
public static void main(String[] args)throws Exception {
Context c=new Context();Handler h=new Handler();OfficialVideoFrames f=new OfficialVideoFrames(c,h);
var departing=f.new Window(c,1,"A","page-A");int[] done={0};f.capture(departing,"A",()->true,()->done[0]++);
check(done[0]==1&&shown(departing),"capture visible");departing.dispose();
var returning=f.new Window(c,2,"A","page-A");check(shown(returning),"return restores last frame");
h.advance(2500);check(shown(returning),"slow return must retain image until first frame");
returning.firstFrame(true);check(shown(returning),"paused preview must keep stopped image");
var pausedImage=image(returning);int[] pausedDone={0};PixelCopy.bitmap=null;f.capture(returning,"A",()->true,()->pausedDone[0]++);
check(PixelCopy.bitmap==null&&image(returning)==pausedImage&&pausedDone[0]==1,"Repeated paused departure captured hidden preview");
returning.layout(new float[]{-1,1,0,0,1});
check(image(returning)==pausedImage&&view(returning).sx==-1&&view(returning).sy==1,"Paused mirror must transform same SDR image");
returning.layout(new float[]{-1,-1,0,0,1});
check(image(returning)==pausedImage&&view(returning).sy==-1,"Second mirror axis lost");
f.capture(returning,"A",()->true,()->{});check(PixelCopy.bitmap==null,"Mirrored paused departure captured hidden preview");
var mirrorReturn=f.new Window(c,23,"A","page-A");mirrorReturn.layout(new float[]{-1,-1,0,0,1});mirrorReturn.firstFrame(true);
check(image(mirrorReturn)==pausedImage&&view(mirrorReturn).sx==-1&&view(mirrorReturn).sy==-1,"Repeated return lost mirror origin");
mirrorReturn.layout(new float[]{1,1,0,0,1});check(image(mirrorReturn)==pausedImage&&view(mirrorReturn).sx==1&&view(mirrorReturn).sy==1,"Unmirror changed image");mirrorReturn.dispose();
returning.advance();check(!shown(returning),"Playback did not release paused image");
var pausedAgain=f.new Window(c,20,"A","page-A");pausedAgain.firstFrame(true);pausedAgain.retarget("other");pausedAgain.firstFrame(true);
check(!shown(pausedAgain),"Different paused media retained old image");
var noCache=f.new Window(c,21,"missing","page-missing");noCache.firstFrame(true);check(!shown(noCache),"Missing cache blocked native preview");
var resumed=f.new Window(c,22,"A","page-A");resumed.firstFrame(false);check(!shown(resumed),"Playing return kept old image");
returning.reveal();check(!shown(returning),"first frame reveals output");
var failed=f.new Window(c,3,"A","page-A");f.release("A");check(!shown(failed),"failure clears visible frame");
check(!shown(f.new Window(c,4,"A","page-A")),"failure evicts cached frame");
f.capture(returning,"A",()->true,()->{});returning.retarget("B");check(shown(returning),"same-page handoff retains old pixels until new first frame");
f.release("A");check(shown(returning),"old media release cannot remove new owner still");
returning.retarget("C");check(shown(returning),"rapid second switch keeps pending still");
f.release("C");check(!shown(returning),"new media failure releases retained pixels");
returning.retarget("A");f.capture(returning,"A",()->true,()->{});
var trim=f.new Window(c,5,"A","page-A");check(shown(trim),"cached A exists");
f.onConfigurationChanged(new android.content.res.Configuration());
check(shown(trim)&&shown(f.new Window(c,6,"A","rotated-A")),"rotation discarded retained media pixels");
var beforeRotation=image(trim);PixelCopy.delayed=true;f.capture(trim,"A",()->true,()->{});
f.onConfigurationChanged(new android.content.res.Configuration());PixelCopy.pending.done(0);
check(PixelCopy.bitmap.recycled&&image(trim)==beforeRotation,"old-size capture survived rotation");PixelCopy.delayed=false;
var layoutImage=image(trim);PixelCopy.delayed=true;f.capture(trim,"A",()->true,()->{});
trim.layout(new float[]{-1,1,0,0,1});PixelCopy.pending.done(0);
check(PixelCopy.bitmap.recycled&&image(trim)==layoutImage,"Changed mirror accepted stale capture");PixelCopy.delayed=false;
f.onTrimMemory(10);check(!shown(trim),"memory pressure clears frame");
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
var deferred=new OfficialVideoFrames(c,h);var old=deferred.new Window(c,52,"old","old-page");
Runnable[] pending={null,null};int[] completed={0};PixelCopy.bitmap=null;
deferred.capture(old,"old",()->true,(copy,cancel)->{pending[0]=copy;pending[1]=cancel;},()->completed[0]++);
check(PixelCopy.bitmap==null&&completed[0]==0,"copy started before preparation completed");
var next=deferred.new Window(c,53,"new","new-page");pending[0].run();
check(shown(old)&&!shown(next)&&completed[0]==1,"deferred capture lost original window");
deferred.release("old");PixelCopy.bitmap=null;
deferred.capture(old,"old",()->true,(copy,cancel)->pending[0]=copy,()->completed[0]++);
h.advance(251);pending[0].run();
check(completed[0]==2&&PixelCopy.bitmap==null&&!shown(old),"late preparation revived timed out capture");
for(int mode=0;mode<7;mode++){
 var owner=new OfficialVideoFrames(c,h);var w=owner.new Window(c,80+mode,"A","page-A");
 boolean[] alive={true};PixelCopy.bitmap=null;int before=completed[0];
 owner.capture(w,"A",()->alive[0],(copy,cancel)->{pending[0]=copy;pending[1]=cancel;},()->completed[0]++);
 if(mode==0)w.dispose();else if(mode==1)w.captureGeneration++;else if(mode==2)w.retarget("B");
 else if(mode==3)owner.close();else if(mode==4)owner.onLowMemory();else if(mode==5)alive[0]=false;else pending[1].run();
 pending[0].run();pending[0].run();
 check(completed[0]==before+1&&PixelCopy.bitmap==null&&!shown(w),"invalid preparation started a copy: "+mode);owner.close();
}
PixelCopy.delayed=true;PixelCopy.bitmap=null;
deferred.capture(old,"old",()->true,(copy,cancel)->pending[0]=copy,()->completed[0]++);
h.advance(200);pending[0].run();check(PixelCopy.bitmap!=null,"valid delayed preparation never copied");
int beforePixelTimeout=completed[0];h.advance(51);PixelCopy.pending.done(0);
check(completed[0]==beforePixelTimeout+1&&PixelCopy.bitmap.recycled&&!shown(old),"copy timeout lost cancellation after preparation");
PixelCopy.delayed=false;deferred.close();

var hdr=new OfficialVideoFrames(c,h);var hw=hdr.new Window(c,60,"hdr","hdr-page");
var actualHdr=new android.view.Surface();setSource(hw,actualHdr);
hdr.capture(hw,"hdr",()->true,()->{});
check(PixelCopy.source==actualHdr&&shown(hw),"HDR retention copied empty ordinary Surface");
check(pixel(hw,.25f,.25f)==1&&pixel(hw,.75f,.75f)==4,"HDR identity changed pixels");
hw.setCaptureSurface(new android.view.Surface(),new float[]{-1,1,1,0});hdr.capture(hw,"hdr",()->true,()->{});
check(pixel(hw,.25f,.25f)==2&&pixel(hw,.75f,.75f)==3,"HDR horizontal mirror missing");
hw.setCaptureSurface(new android.view.Surface(),new float[]{1,-1,0,1});hdr.capture(hw,"hdr",()->true,()->{});
check(pixel(hw,.25f,.25f)==3&&pixel(hw,.75f,.75f)==2,"HDR vertical mirror missing");
hw.setCaptureSurface(new android.view.Surface(),new float[]{.5f,1,.25f,0});hdr.capture(hw,"hdr",()->true,()->{});
check(pixel(hw,.1f,.5f)==0&&pixel(hw,.9f,.5f)==0&&pixel(hw,.3f,.25f)==1&&pixel(hw,.7f,.25f)==2,"HDR letterbox/aspect lost");
hw.setCaptureSurface(new android.view.Surface(),new float[]{2,2,-.25f,-.75f});hdr.capture(hw,"hdr",()->true,()->{});
check(pixel(hw,.25f,.1f)==1&&pixel(hw,.9f,.9f)==4,"HDR crop/offset lost");
hw.setCaptureSurface(new android.view.Surface(),new float[]{-1,-1,1,1});hdr.capture(hw,"hdr",()->true,()->{});
check(pixel(hw,.25f,.25f)==4&&pixel(hw,.75f,.75f)==1,"HDR double mirror missing");
hdr.release("hdr");PixelCopy.delayed=true;hdr.capture(hw,"hdr",()->true,()->{});
hw.setCaptureSurface(new android.view.Surface(),new float[]{1,1,0,0});PixelCopy.pending.done(0);
check(PixelCopy.bitmap.recycled&&!shown(hw),"Changed HDR geometry accepted stale capture");PixelCopy.delayed=false;
hw.setCaptureSurface(new android.view.Surface(),null);int[] missingTransform={0};hdr.capture(hw,"hdr",()->true,()->missingTransform[0]++);
check(missingTransform[0]==1&&!shown(hw),"Unknown HDR geometry must not retain raw decoder pixels");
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
OfficialHdrFrame.enabled=true;
var colorFrames=new OfficialVideoFrames(c,h);var colorA=colorFrames.new Window(c,70,"pq","pq-page");
colorFrames.capture(colorA,"pq",()->true,()->{});
check(OfficialHdrFrame.visible==1&&!shown(colorA),"HDR image must use its layer without SDR overlay");
var colorB=colorFrames.new Window(c,71,"pq","pq-return");
check(OfficialHdrFrame.visible==2&&!shown(colorB),"Cached HDR must restore through its layer");
colorFrames.release("pq");check(OfficialHdrFrame.visible==0,"Cache release leaked HDR layer");
colorFrames.capture(colorA,"pq",()->true,()->{});colorFrames.onLowMemory();
check(OfficialHdrFrame.visible==0,"Low memory retained HDR layer");
colorA.dispose();colorB.dispose();colorFrames.close();check(OfficialHdrFrame.closed==2,"Window disposal did not detach HDR callbacks");
var uncropped=new OfficialVideoFrames(c,h);var crop=uncropped.new Window(c,72,"crop","crop-page");
crop.setCaptureSurface(new android.view.Surface(),new float[]{2,1,-.5f,0,16f/9});
PixelCopy.edgePattern=true;uncropped.capture(crop,"crop",()->true,()->{});
var raw=OfficialHdrFrame.last;check(raw.pixels[0]==9&&raw.pixels[raw.width/2]==5&&raw.pixels[raw.width-1]==9,"HDR cache discarded source edges needed by a returning window");
PixelCopy.edgePattern=false;
int draws=OfficialHdrFrame.draws;float[] contain={1,1,0,0,1};
uncropped.layout("other-page","crop",contain);uncropped.layout("crop-page","other-video",contain);
check(OfficialHdrFrame.draws==draws,"layout crossed page or media identity");
uncropped.layout("crop-page","crop",contain);
check(OfficialHdrFrame.draws==draws+1&&OfficialHdrFrame.lastLayout[4]==1,"current layout did not reach retained source");
uncropped.layout("crop-page","crop",contain);check(OfficialHdrFrame.draws==draws+1,"duplicate layout redrew hardware buffer");
contain[4]=0;check(OfficialHdrFrame.lastLayout[4]==1,"caller mutated retained layout");
crop.reveal();uncropped.layout("crop-page","crop",new float[]{2,1,0,0,0});
check(OfficialHdrFrame.draws==draws+1,"late layout revived released image");
crop.dispose();uncropped.close();
android.os.Build.VERSION.SDK_INT=33;
var oldApi=new OfficialVideoFrames(c,h);var low=oldApi.new Window(c,73,"low","low-page");
low.setCaptureSurface(new android.view.Surface(),new float[]{-1,1,1,0,4f/3});
oldApi.capture(low,"low",()->true,()->{});
check(shown(low)&&image(low).width==640&&image(low).height==360&&pixel(low,.25f,.25f)==2,"older Android lost its mirrored SDR fallback");
low.firstFrame(true);var lowImage=image(low);low.layout(new float[]{-1,1,0,0,1});
check(image(low)==lowImage&&view(low).sx==1,"Already mirrored fallback flipped twice");
low.layout(new float[]{1,1,0,0,1});check(image(low)==lowImage&&view(low).sx==-1,"Fallback unmirror did not preserve image");
low.dispose();oldApi.close();android.os.Build.VERSION.SDK_INT=36;

System.out.println("retained frame lifecycle checks passed");
} }''',
}
plugin = (root / 'android/app/src/main/java/com/example/piliplus/official/OfficialPlayerPlugin.java').read_text()
layout_parser = plugin[plugin.index('    private static float[] frameLayout('):plugin.index('    private Surface surface;')]
check_key = 'com/example/piliplus/official/Check.java'
sources[check_key] = sources[check_key].replace('public class Check {', 'public class Check {\n' + layout_parser.replace('List<?>', 'java.util.List<?>'))
sources[check_key] = sources[check_key].replace('Context c=new Context();', """
check(frameLayout(java.util.List.of(-1,-2,0,0,1))[1]==-2,"signed mirror layout rejected");
check(frameLayout(java.util.List.of(1,2,0.1,-0.2,1))[1]==2,"layout parser changed values");
for(Object bad:new Object[]{null,java.util.List.of(1),java.util.List.of(0,1,0,0,1),java.util.List.of(1,1,Float.NaN,0,1),java.util.List.of(1,1,Float.POSITIVE_INFINITY,0,1),java.util.List.of(1,1,1000001,0,1),java.util.List.of(1,1,0,0,2),java.util.List.of(1,1,0,0,true)}) {
 boolean rejected=false;try{frameLayout(bad);}catch(IllegalArgumentException expected){rejected=true;}
 check(rejected,"invalid layout crossed channel boundary");
}
Context c=new Context();""")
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
