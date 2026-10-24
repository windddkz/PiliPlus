"""Exercise the production HDR snapshot owner against a counted Surface lifecycle."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
sources={
'android/annotation/TargetApi.java':'package android.annotation;public @interface TargetApi{int value();}',
'android/os/Build.java':'package android.os;public class Build{public static class VERSION{public static int SDK_INT=36;}}',
'android/graphics/ColorSpace.java':'''package android.graphics;public class ColorSpace{public enum Named{BT2020_PQ}static final ColorSpace PQ=new ColorSpace();public static ColorSpace get(Named n){return PQ;}}''',
'android/graphics/Color.java':'package android.graphics;public class Color{public static final int BLACK=0;}',
'android/graphics/Rect.java':'package android.graphics;public class Rect{public int right,bottom;public Rect(int l,int t,int r,int b){right=r;bottom=b;}}',
'android/graphics/RectF.java':'package android.graphics;public class RectF{public float left,top,right,bottom;public RectF(float l,float t,float r,float b){left=l;top=t;right=r;bottom=b;}}',
'android/graphics/Paint.java':'package android.graphics;public class Paint{public static final int FILTER_BITMAP_FLAG=2;public Paint(int f){}}',
'android/graphics/Bitmap.java':'''package android.graphics;public class Bitmap {
public enum Config{ARGB_8888,RGBA_F16,HARDWARE} public static boolean fail; int w,h;Config config;ColorSpace cs;public boolean recycled;
public static Bitmap createBitmap(int w,int h,Config c){return createBitmap(w,h,c,false,null);}
public static Bitmap createBitmap(int w,int h,Config c,boolean alpha,ColorSpace cs){Bitmap b=new Bitmap();b.w=w;b.h=h;b.config=c;b.cs=cs;return b;}
public int getWidth(){return w;}public int getHeight(){return h;}public Config getConfig(){return config;}public ColorSpace getColorSpace(){return cs;}
public Bitmap copy(Config c,boolean mutable){if(fail&&c==Config.HARDWARE)return null;return createBitmap(w,h,c,false,cs);}
public android.hardware.HardwareBuffer getHardwareBuffer(){return new android.hardware.HardwareBuffer();}public void recycle(){recycled=true;}}
''',
'android/graphics/Matrix.java':'''package android.graphics;public class Matrix{public float x,y,dx,dy;public void setScale(float x,float y){this.x=x;this.y=y;}public void postTranslate(float x,float y){dx=x;dy=y;}}''',
'android/graphics/Canvas.java':'''package android.graphics;public class Canvas{public static RectF dest;public Canvas(Bitmap b){}public void drawColor(int c){}public void drawBitmap(Bitmap b,Matrix m,Paint p){dest=new RectF(m.dx,m.dy,m.dx+b.getWidth()*m.x,m.dy+b.getHeight()*m.y);}}''',
'android/hardware/HardwareBuffer.java':'package android.hardware;public class HardwareBuffer implements AutoCloseable{public static int live;public HardwareBuffer(){live++;}public void close(){live--;}}',
'android/hardware/DataSpace.java':'package android.hardware;public class DataSpace{public static final int DATASPACE_BT2020_PQ=42;}',
'android/view/Surface.java':'package android.view;public class Surface{public boolean valid=true;public boolean isValid(){return valid;}}',
'android/view/SurfaceHolder.java':'''package android.view;public class SurfaceHolder {public interface Callback{void surfaceCreated(SurfaceHolder h);void surfaceChanged(SurfaceHolder h,int f,int w,int y);void surfaceDestroyed(SurfaceHolder h);}public Callback callback;public Surface surface=new Surface();public Surface getSurface(){return surface;}public void addCallback(Callback c){callback=c;}public void removeCallback(Callback c){if(callback==c)callback=null;}}''',
'android/view/SurfaceView.java':'''package android.view;public class SurfaceView {public int width=1200,height=675;public SurfaceHolder holder=new SurfaceHolder();public SurfaceControl parent=new SurfaceControl(false);public SurfaceHolder getHolder(){return holder;}public SurfaceControl getSurfaceControl(){return parent;}public int getWidth(){return width;}public int getHeight(){return height;}}''',
'android/view/SurfaceControl.java':'''package android.view;public class SurfaceControl {
public static int live,shown,dataSpace,z;public boolean valid=true,owned;public SurfaceControl(boolean o){owned=o;if(o)live++;}public boolean isValid(){return valid;}public void release(){if(owned){if(!valid)throw new AssertionError("double release");live--;}valid=false;}
public static class Builder{public Builder setName(String n){return this;}public SurfaceControl build(){return new SurfaceControl(true);}}
public static class Transaction implements AutoCloseable{
public Transaction setBuffer(SurfaceControl c,android.hardware.HardwareBuffer b){return this;}public Transaction setDataSpace(SurfaceControl c,int d){dataSpace=d;return this;}
public Transaction reparent(SurfaceControl c,SurfaceControl p){return this;}public Transaction setLayer(SurfaceControl c,int i){z=i;return this;}
public Transaction setVisibility(SurfaceControl c,boolean b){if(b)shown++;return this;}
public Transaction setGeometry(SurfaceControl c,android.graphics.Rect a,android.graphics.Rect b,int t){return this;}
public void apply(){}public void close(){}}}''',
'com/example/piliplus/official/OfficialVideoFrames.java':'package com.example.piliplus.official;final class OfficialVideoFrames{static void trace(String s){}}',
'com/example/piliplus/official/Check.java':'''package com.example.piliplus.official;
import android.graphics.*;import android.view.*;import android.hardware.*;public class Check {
static void check(boolean b){if(!b)throw new AssertionError();}static int fallback;
public static void main(String[] args){
android.os.Build.VERSION.SDK_INT=33;check(!OfficialHdrFrame.isHdr(OfficialHdrFrame.bitmap(640,360,true)));
android.os.Build.VERSION.SDK_INT=36;Bitmap hdr=OfficialHdrFrame.bitmap(640,360,true);check(OfficialHdrFrame.isHdr(hdr));check(!OfficialHdrFrame.isHdr(OfficialHdrFrame.bitmap(640,360,false)));
SurfaceView v=new SurfaceView();v.holder.surface.valid=false;OfficialHdrFrame f=new OfficialHdrFrame(v,b->{check(b.getConfig()==Bitmap.Config.ARGB_8888&&!b.recycled);fallback++;});
f.show(hdr,null,null);check(SurfaceControl.live==0);v.holder.surface.valid=true;f.surfaceCreated(v.holder);check(SurfaceControl.live==1&&SurfaceControl.dataSpace==42&&SurfaceControl.z==2&&HardwareBuffer.live==0);
check(Canvas.dest.left==0&&Canvas.dest.top==0&&Canvas.dest.right==640&&Canvas.dest.bottom==360);
v.width=600;v.height=600;f.surfaceChanged(v.holder,0,600,600);check(SurfaceControl.live==1&&Canvas.dest.top==131.25f&&Canvas.dest.bottom==468.75f);
// A landscape crop cannot constrain the pixels visible after a portrait return.
f.show(hdr,new float[]{2,1,-.5f,0},new float[]{1,1,0,0,1});
check(Canvas.dest.left==0&&Canvas.dest.top==131.25f&&Canvas.dest.right==600&&Canvas.dest.bottom==468.75f);
f.show(hdr,new float[]{-2,1,1.5f,0},new float[]{-1,1,0,0,1});
check(Canvas.dest.left==600&&Canvas.dest.right==0&&Canvas.dest.top==131.25f);
f.show(hdr,new float[]{1,-1,0,1},new float[]{2,-1,.25f,-.125f,0});
check(Canvas.dest.left==-150&&Canvas.dest.right==1050&&Canvas.dest.top==525&&Canvas.dest.bottom==-75);
f.show(hdr,new float[]{-2,-1,1.5f,1},new float[]{1,1,0,0,1});
check(Canvas.dest.left==0&&Canvas.dest.right==600&&Canvas.dest.top==131.25f&&Canvas.dest.bottom==468.75f);
f.show(hdr,new float[]{2,1,-.5f,0},null);
check(Canvas.dest.left==-300&&Canvas.dest.right==900&&Canvas.dest.top==0&&Canvas.dest.bottom==600);
f.surfaceDestroyed(v.holder);check(SurfaceControl.live==0);f.surfaceCreated(v.holder);check(SurfaceControl.live==1);
f.clear();check(SurfaceControl.live==0);int shown=SurfaceControl.shown;f.surfaceChanged(v.holder,0,600,600);check(SurfaceControl.shown==shown);
Bitmap.fail=true;f.show(hdr,null,null);check(fallback==1&&SurfaceControl.live==0&&HardwareBuffer.live==0);Bitmap.fail=false;
f.show(hdr,null,null);check(SurfaceControl.live==1);f.close();check(SurfaceControl.live==0&&v.holder.callback==null);f.close();check(!hdr.recycled);
System.out.println("HDR snapshot: API guard, PQ format, delayed surface, aspect, replacement, destruction, clear, fallback and release passed");}}
'''}
with tempfile.TemporaryDirectory(prefix='pili-hdr-frame-') as temp:
 t=Path(temp)
 for name,text in sources.items():
  f=t/name;f.parent.mkdir(parents=True,exist_ok=True);f.write_text(text)
 subprocess.run(['javac','--release','17','-d',str(t),*map(str,t.rglob('*.java')),str(root/'android/app/src/main/java/com/example/piliplus/official/OfficialHdrFrame.java')],check=True)
 subprocess.run(['java','-ea','-cp',str(t),'com.example.piliplus.official.Check'],check=True)
