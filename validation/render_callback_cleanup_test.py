"""Exercise retained-context teardown; optional original 9.14 cache source verifies the fixture."""
from pathlib import Path
import argparse, subprocess, tempfile
p = argparse.ArgumentParser()
p.add_argument('--unwrapped', action='store_true')
p.add_argument('--official-cache', type=Path)
a = p.parse_args()
root = Path(__file__).resolve().parents[1]
base = 'tv/danmaku/ijk/media/player/render/'
files = {
'android/util/Log.java': '''package android.util; public class Log { public static int warnings; public static int w(String t,String s,Throwable e){warnings++;return 0;} }''',
'android/opengl/GLES20.java': '''package android.opengl; public class GLES20 {
 public static int live; public static void glDeleteTextures(int n,int[] ids,int offset){
  if(!tv.danmaku.ijk.media.player.render.core.BiliFrameBuffer.current)throw new AssertionError("Wrong GL context");
  if(n!=1||ids[offset]!=7)throw new AssertionError();live--;}
}''',
base+'core/BiliRenderOutput.java': '''package tv.danmaku.ijk.media.player.render.core;
public class BiliRenderOutput {protected BiliFrameBuffer mOutputFrameBuffer;
 public BiliFrameBuffer getOutputFrameBuffer(){return mOutputFrameBuffer;}}''',
base+'filter/BiliOESRetrieval.java': '''package tv.danmaku.ijk.media.player.render.filter;
import tv.danmaku.ijk.media.player.render.core.*;
public class BiliOESRetrieval extends BiliRenderOutput {
 private int gtmCurveTextureID=7;
 public BiliOESRetrieval(){mOutputFrameBuffer=BiliFrameBuffer.makeOESTexture(3840,2160);android.opengl.GLES20.live++;}
}''',
'android/graphics/Bitmap.java': 'package android.graphics; public class Bitmap {}',
base+'IExternalRenderCallback.java': '''package tv.danmaku.ijk.media.player.render;
public interface IExternalRenderCallback { void onSurfaceDestroyed(); boolean drawFrame(int texture,long time); }''',
base+'core/BiliFrameBuffer.java': '''package tv.danmaku.ijk.media.player.render.core;
import android.graphics.Bitmap;
public class BiliFrameBuffer {
 public static int live; public static boolean current; public boolean dead, fail;
 public static class BiliTextureOptions {} public enum FboModel {Fbo_FBO_AND_TEXTURE}
 public BiliFrameBuffer(int w,int h,FboModel m,int t,BiliTextureOptions o){live++;}
 public static String createHash(int w,int h,FboModel m,BiliTextureOptions o){return "frame";}
 public String getCacheHash(){return "frame";}
 public static BiliFrameBuffer makeOESTexture(int w,int h){return new BiliFrameBuffer(w,h,null,0,null);}
 public static BiliFrameBuffer makeTextureFromImage(Bitmap b){return makeOESTexture(1,1);}
 public static BiliFrameBuffer makeTextureHolder(int w,int h,int t){return makeOESTexture(w,h);}
 public void lock(){} public void clearAllLocks(){} public boolean isDestroy(){return dead;}
 public void destroy(){if(!current)throw new AssertionError("Wrong GL context");if(dead)return;
   if(fail)throw new IllegalStateException("injected cleanup failure");dead=true;live--;}
}''',
base+'cache/BiliFrameBufferCache.java': '''package tv.danmaku.ijk.media.player.render.cache;
import java.util.*; import tv.danmaku.ijk.media.player.render.core.BiliFrameBuffer;
public class BiliFrameBufferCache {
 private final Object _lock=new Object();
 private ArrayList<BiliFrameBuffer> _fbo_works=new ArrayList<>(),_fbo_local_list=new ArrayList<>(),_fbo_recycles=new ArrayList<>();
 public BiliFrameBuffer fetchFramebuffer(int w,int h){BiliFrameBuffer b=BiliFrameBuffer.makeOESTexture(w,h);_fbo_works.add(b);return b;}
 public void returnFramebufferToCache(BiliFrameBuffer b){_fbo_works.remove(b);_fbo_local_list.add(b);}
 // Original 9.14 clear behavior, checked against classes25.dex.
 public void destroy(){synchronized(_lock){_fbo_local_list.clear();_fbo_works.clear();for(BiliFrameBuffer b:_fbo_recycles)b.destroy();_fbo_recycles.clear();}}
}''',
base+'core/BiliRenderContext.java': '''package tv.danmaku.ijk.media.player.render.core;
import tv.danmaku.ijk.media.player.render.cache.BiliFrameBufferCache;
public class BiliRenderContext {
 public static BiliFrameBufferCache cache;
 public static BiliFrameBufferCache sharedFramebufferCache(){return cache;}
}''',
'com/example/piliplus/official/RenderCleanupTest.java': '''package com.example.piliplus.official;
import tv.danmaku.ijk.media.player.render.*; import tv.danmaku.ijk.media.player.render.core.*;
import tv.danmaku.ijk.media.player.render.cache.*;
public class RenderCleanupTest {
 public static class Render implements IExternalRenderCallback {
  private Object mOESRetrieval=new tv.danmaku.ijk.media.player.render.filter.BiliOESRetrieval();
  boolean ended, fail; public boolean drawFrame(int t,long time){if(t!=7||time!=9)throw new AssertionError();return true;}
  public void onSurfaceDestroyed(){ended=true;if(fail)throw new IllegalStateException("delegate");mOESRetrieval=null;if(BiliRenderContext.cache!=null)BiliRenderContext.cache.destroy();BiliRenderContext.cache=null;}
 }
 public static void main(String[] args)throws Exception {
  BiliFrameBuffer.current=true;
  for(int i=0;i<4;i++){
   BiliRenderContext.cache=new BiliFrameBufferCache();Render render=new Render();render.fail=i==2;
   BiliFrameBuffer local=BiliRenderContext.cache.fetchFramebuffer(3840,2160);
   BiliFrameBuffer work=BiliRenderContext.cache.fetchFramebuffer(3840,2160);
   BiliRenderContext.cache.returnFramebufferToCache(local);
   BiliRenderContext.cache.returnFramebufferToCache(local); // Duplicate references destroy once.
   if(i==3)local.fail=true;
   IExternalRenderCallback cb=args.length>0?render:(IExternalRenderCallback)OfficialRenderCallback.wrap(Render.class.getClassLoader(),render);
   assert cb.equals(cb);assert cb.drawFrame(7,9);assert BiliFrameBuffer.live==3;
   try{cb.onSurfaceDestroyed();assert !render.fail;}catch(IllegalStateException e){assert render.fail&&e.getMessage().equals("delegate");}
   assert render.ended;assert work.dead : "Working FBO leaked";
   if(i==3){assert !local.dead;assert android.util.Log.warnings==1;local.fail=false;local.destroy();}
   assert BiliFrameBuffer.live==0 : "Cached or direct OES FBO leaked";
   assert android.opengl.GLES20.live==0 : "OES tone mapping texture leaked";
   try{cb.onSurfaceDestroyed();assert !render.fail;}catch(IllegalStateException e){assert render.fail;}
   assert BiliFrameBuffer.live==0&&android.opengl.GLES20.live==0 : "Repeated failed teardown deleted a texture twice";
  }
  System.out.println("Retained GL cleanup, delegation, duplicate resources and failure isolation passed");
 }
}'''
}
if a.official_cache:
    files[base+'cache/BiliFrameBufferCache.java'] = a.official_cache.read_text()
with tempfile.TemporaryDirectory(prefix='pili-render-cleanup-') as tmp:
    d=Path(tmp)
    for name,src in files.items():
        f=d/name;f.parent.mkdir(parents=True,exist_ok=True);f.write_text(src)
    production=root/'android/app/src/main/java/com/example/piliplus/official/OfficialRenderCallback.java'
    subprocess.run(['javac','--release','17','-d',tmp,str(production),*[str(d/name) for name in files]],check=True)
    subprocess.run(['java','-ea','-cp',tmp,'com.example.piliplus.official.RenderCleanupTest',*(['old'] if a.unwrapped else [])],check=True)
