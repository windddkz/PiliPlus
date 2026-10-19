"""Exercise callback ownership with a small Android event-loop substitute.

Run with a JDK on PATH. Device tests still establish actual pixel presentation.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
sources = {
    'android/graphics/SurfaceTexture.java': '''package android.graphics;
public class SurfaceTexture { public long timestamp=1; public long getTimestamp(){return timestamp;} }''',
    'android/view/View.java': '''package android.view;
import java.util.*;
public class View {
 public interface OnAttachStateChangeListener { void onViewAttachedToWindow(View v); void onViewDetachedFromWindow(View v); }
 public View parent; public View getParent(){return parent;}
 public boolean attached=true; public List<Runnable> tasks=new ArrayList<>(); public List<Runnable> animationTasks=new ArrayList<>(); public List<OnAttachStateChangeListener> listeners=new ArrayList<>();
 public boolean shown=false; public boolean isShown(){return shown;}
 public boolean isAttachedToWindow(){return attached;}
 public void addOnAttachStateChangeListener(OnAttachStateChangeListener l){listeners.add(l);}
 public void removeOnAttachStateChangeListener(OnAttachStateChangeListener l){listeners.remove(l);}
 public void postDelayed(Runnable r,long ms){if(ms<=0||ms>1000)throw new AssertionError();tasks.add(r);}
 public void removeCallbacks(Runnable r){tasks.remove(r);animationTasks.remove(r);}
 public void post(Runnable r){tasks.add(r);}
 public void postOnAnimation(Runnable r){animationTasks.add(r);}
 public void frame(){List<Runnable> pending=new ArrayList<>(animationTasks);animationTasks.clear();for(Runnable r:pending)r.run();}
 public void timeout(){for(Runnable r:new ArrayList<>(tasks))r.run();}
 public void detach(){attached=false;for(OnAttachStateChangeListener l:new ArrayList<>(listeners))l.onViewDetachedFromWindow(this);}
}''',
    'android/view/TextureView.java': '''package android.view;
import android.graphics.SurfaceTexture;
public class TextureView extends View {
 public interface SurfaceTextureListener {
  void onSurfaceTextureUpdated(SurfaceTexture s); void onSurfaceTextureAvailable(SurfaceTexture s,int w,int h);
  void onSurfaceTextureSizeChanged(SurfaceTexture s,int w,int h); boolean onSurfaceTextureDestroyed(SurfaceTexture s);
 }
 public SurfaceTexture surface=new SurfaceTexture(); public SurfaceTextureListener listener;
 public boolean isAvailable(){return surface!=null;} public SurfaceTexture getSurfaceTexture(){return surface;}
 public SurfaceTextureListener getSurfaceTextureListener(){return listener;} public void setSurfaceTextureListener(SurfaceTextureListener l){listener=l;}
}''',
    'io/flutter/embedding/android/FlutterTextureView.java': '''package io.flutter.embedding.android;
public class FlutterTextureView extends android.view.TextureView {}''',
    'io/flutter/embedding/android/FlutterView.java': '''package io.flutter.embedding.android;
import android.view.View; import java.util.*;
public class FlutterView extends View { public List<View> children=new ArrayList<>(); public int getChildCount(){return children.size();} public View getChildAt(int i){return children.get(i);} }''',
    'io/flutter/embedding/engine/renderer/FlutterUiDisplayListener.java': '''package io.flutter.embedding.engine.renderer;
public interface FlutterUiDisplayListener { void onFlutterUiDisplayed(); }''',
    'io/flutter/embedding/engine/renderer/FlutterRenderer.java': '''package io.flutter.embedding.engine.renderer;
public class FlutterRenderer { public void addIsDisplayingFlutterUiListener(FlutterUiDisplayListener l){l.onFlutterUiDisplayed();} }''',
    'com/example/piliplus/official/WaitCheck.java': '''package com.example.piliplus.official;
public class WaitCheck { public static void after(android.view.View v,Runnable r){FlutterRootFrameHandoff.afterPendingFrame(v,r);} }''',
    'Check.java': '''import android.graphics.SurfaceTexture;
import android.view.TextureView;
import io.flutter.embedding.android.*;
import io.flutter.embedding.engine.renderer.*;
import com.example.piliplus.official.FlutterRootFrameHandoff;
public class Check {
 static int callbacks, forwarded, settled;
 static FlutterView root; static FlutterTextureView texture; static TextureView.SurfaceTextureListener original;
 static void setup(){callbacks=forwarded=settled=0;root=new FlutterView();texture=new FlutterTextureView();root.children.add(texture);texture.parent=root;
  original=new TextureView.SurfaceTextureListener(){
   public void onSurfaceTextureUpdated(SurfaceTexture s){forwarded++;}
   public void onSurfaceTextureAvailable(SurfaceTexture s,int w,int h){forwarded++;}
   public void onSurfaceTextureSizeChanged(SurfaceTexture s,int w,int h){forwarded++;}
   public boolean onSurfaceTextureDestroyed(SurfaceTexture s){forwarded++;return false;}
  };texture.listener=original;
 }
 static void waitForFrame(){FlutterRootFrameHandoff.awaitFrame(new FlutterRenderer(),()->callbacks++,root);}
 static void check(boolean value){if(!value)throw new AssertionError();}
 static void clean(){check(root.tasks.isEmpty()&&root.animationTasks.isEmpty()&&root.listeners.isEmpty()&&texture.listener==original);}
 public static void main(String[] args){
  setup();waitForFrame();check(callbacks==0);texture.listener.onSurfaceTextureUpdated(texture.surface);check(callbacks==0&&forwarded==1);
  texture.surface.timestamp++;texture.listener.onSurfaceTextureUpdated(texture.surface);check(callbacks==0&&forwarded==2);root.timeout();check(callbacks==1);clean();root.timeout();check(callbacks==1);
  setup();waitForFrame();TextureView.SurfaceTextureListener old=texture.listener;waitForFrame();check(root.tasks.size()==1);old.onSurfaceTextureUpdated(texture.surface);check(callbacks==0);
  texture.surface.timestamp++;texture.listener.onSurfaceTextureUpdated(texture.surface);check(callbacks==0);root.timeout();check(callbacks==1);clean();
  setup();waitForFrame();root.detach();root.timeout();check(callbacks==0);clean();
  setup();waitForFrame();texture.surface.timestamp++;texture.listener.onSurfaceTextureUpdated(texture.surface);root.detach();root.timeout();check(callbacks==0);clean();
  setup();waitForFrame();texture.surface.timestamp++;texture.listener.onSurfaceTextureUpdated(texture.surface);waitForFrame();check(callbacks==0&&root.tasks.size()==1);texture.surface.timestamp++;texture.listener.onSurfaceTextureUpdated(texture.surface);root.timeout();check(callbacks==1);clean();
  setup();waitForFrame();check(!texture.listener.onSurfaceTextureDestroyed(texture.surface));check(callbacks==0&&forwarded==1);clean();
  setup();waitForFrame();root.timeout();check(callbacks==1);clean();
  setup();root.children.clear();waitForFrame();check(callbacks==1);clean();
  setup();waitForFrame();texture.listener.onSurfaceTextureAvailable(texture.surface,1,1);texture.listener.onSurfaceTextureSizeChanged(texture.surface,2,2);check(forwarded==2);root.timeout();clean();
  setup();waitForFrame();texture.listener.onSurfaceTextureUpdated(texture.surface);check(callbacks==0);texture.surface.timestamp++;root.frame();check(callbacks==1);clean();
  setup();waitForFrame();texture.listener.onSurfaceTextureUpdated(texture.surface);root.frame();check(callbacks==0&&root.animationTasks.size()==1);root.timeout();check(callbacks==1);clean();
  setup();waitForFrame();texture.listener.onSurfaceTextureUpdated(texture.surface);root.detach();texture.surface.timestamp++;root.frame();check(callbacks==0);clean();
  setup();waitForFrame();texture.listener.onSurfaceTextureUpdated(texture.surface);waitForFrame();texture.surface.timestamp++;root.frame();check(callbacks==0);texture.listener.onSurfaceTextureUpdated(texture.surface);root.frame();check(callbacks==1);clean();
  setup();com.example.piliplus.official.WaitCheck.after(texture,()->settled++);check(settled==1);clean();
  setup();waitForFrame();com.example.piliplus.official.WaitCheck.after(texture,()->{check(callbacks==1);settled++;});check(settled==0);texture.surface.timestamp++;texture.listener.onSurfaceTextureUpdated(texture.surface);root.frame();check(settled==1);clean();root.timeout();check(settled==1);
  setup();waitForFrame();com.example.piliplus.official.WaitCheck.after(texture,()->settled++);com.example.piliplus.official.WaitCheck.after(texture,()->settled++);root.timeout();check(callbacks==1&&settled==2);clean();
  setup();waitForFrame();com.example.piliplus.official.WaitCheck.after(texture,()->settled++);root.detach();root.timeout();check(callbacks==0&&settled==1);clean();
  setup();waitForFrame();com.example.piliplus.official.WaitCheck.after(texture,()->settled++);waitForFrame();check(callbacks==0&&settled==1);root.timeout();check(callbacks==1&&settled==1);clean();
  setup();waitForFrame();com.example.piliplus.official.WaitCheck.after(texture,()->settled++);texture.listener.onSurfaceTextureDestroyed(texture.surface);check(callbacks==0&&settled==1);clean();
  setup();check(!FlutterRootFrameHandoff.isPending(null)&&!FlutterRootFrameHandoff.isPending(root));waitForFrame();check(FlutterRootFrameHandoff.isPending(root));root.timeout();check(!FlutterRootFrameHandoff.isPending(root));clean();
  setup();FlutterRootFrameHandoff.awaitFrame(new FlutterRenderer(),()->{check(!FlutterRootFrameHandoff.isPending(root));callbacks++;},root);texture.surface.timestamp++;texture.listener.onSurfaceTextureUpdated(texture.surface);root.frame();check(callbacks==1);clean();
  setup();texture.shown=true;com.example.piliplus.official.WaitCheck.after(texture,()->settled++);check(settled==0);waitForFrame();texture.frame();check(settled==0);root.timeout();check(settled==1&&texture.tasks.isEmpty()&&texture.animationTasks.isEmpty());texture.timeout();check(settled==1);clean();
  setup();texture.shown=true;com.example.piliplus.official.WaitCheck.after(texture,()->settled++);texture.shown=false;texture.frame();check(settled==1&&texture.tasks.isEmpty());clean();
  setup();texture.shown=true;com.example.piliplus.official.WaitCheck.after(texture,()->settled++);texture.detach();texture.frame();check(settled==1&&texture.tasks.isEmpty());clean();
  setup();texture.shown=true;com.example.piliplus.official.WaitCheck.after(texture,()->settled++);texture.frame();check(settled==0);texture.timeout();check(settled==1&&texture.animationTasks.isEmpty());clean();
  setup();texture.shown=true;com.example.piliplus.official.WaitCheck.after(texture,()->settled++);waitForFrame();texture.frame();texture.timeout();check(settled==1);root.timeout();check(settled==1);clean();
  System.out.println("26 handoff, visibility, early-removal and timeout scenarios passed");
 }
}''',
}
with tempfile.TemporaryDirectory(prefix='pili-root-frame-') as directory:
    directory = Path(directory)
    for name, text in sources.items():
        path = directory / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    subprocess.run(['javac', '-d', str(directory), *map(str, directory.rglob('*.java')),
                    str(root / 'android/app/src/main/java/com/example/piliplus/official/FlutterRootFrameHandoff.java')], check=True)
    subprocess.run(['java', '-ea', '-cp', str(directory), 'Check'], check=True)
