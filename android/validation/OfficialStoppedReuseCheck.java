package com.example.piliplus.official;

import android.os.*;
import dalvik.system.DexClassLoader;
import java.lang.reflect.Method;
import java.util.concurrent.*;

/** Exercises the runtime's async reset with controlled callbacks and cleanup failures. */
public final class OfficialStoppedReuseCheck {
    public static final class Player {
        Object changed, error, prepared;
        int releases, stops, detachments;
        boolean failStop, failDetach;
        public void setOnPreparedCallback(Object v) { prepared=v; }
        public void setOnStateChangedCallback(Object v) { changed=v; }
        public void setOnFirstFrameRenderedCallback(Object v) {}
        public void setOnCompletionCallback(Object v) {}
        public void setOnErrorCallback(Object v) { error=v; }
        public void setOnSeekCompleteCallback(Object v) {}
        public void setOnBufferingUpdateCallback(Object v) {}
        public void setOnVideoSizeChangedCallback(Object v) {}
        public void setOnQnUpdateCallback(Object v) {}
        public void setOnStreamSwitchStateChangedCallback(Object v) {}
        public void pause() {}
        public void stop() { stops++; if(failStop) throw new IllegalStateException("injected stop failure"); }
        public void release() { releases++; }
        public void setSurface(Object surface) { if(failDetach) throw new IllegalStateException("injected surface failure"); if(surface!=null)throw new AssertionError();detachments++; }
        public void setPreserveLastFrame(boolean keep) { if(keep)throw new AssertionError(); }
    }
    static <T>T on(Handler worker, Callable<T> action)throws Exception {
        FutureTask<T> task=new FutureTask<>(action);worker.post(task);return task.get(3,TimeUnit.SECONDS);
    }
    static void check(boolean value,String message) { if(!value)throw new AssertionError(message); }
    public static void main(String[] args)throws Exception {
        android.content.Context context=OfficialPreloadQueueCheck.context();
        HandlerThread thread=new HandlerThread("stopped-reuse-check");thread.start();Handler worker=new Handler(thread.getLooper());
        DexClassLoader loader=new DexClassLoader(args[0],"/data/local/tmp",null,OfficialStoppedReuseCheck.class.getClassLoader());
        Method box=loader.loadClass("com.bilibili.ijk.player.IJKState").getMethod("box-impl",int.class);
        try {
            for(String scenario:new String[]{"success","cancel","timeout","stop-error","callback-error","cleanup-error"}) {
                OfficialRuntime runtime=new OfficialRuntime(context,worker,event->{throw new AssertionError("Unexpected runtime event: "+event);});
                Player player=new Player();player.failStop=scenario.equals("stop-error");player.failDetach=scenario.equals("cleanup-error");
                OfficialPreparedStateCheck.set(runtime,"loader",loader);OfficialPreparedStateCheck.set(runtime,"player",player);
                CompletableFuture<Void> reset=on(worker, runtime::resetMedia);
                if(scenario.equals("success")||scenario.equals("cleanup-error")) {
                    check(!reset.isDone(),"Method return is not STOPPED");
                    OfficialPreparedStateCheck.invoke(player.prepared,player);
                    on(worker,()->{check(!(Boolean)OfficialPreloadQueueCheck.field("prepared").get(runtime),"Late prepared callback leaked");return null;});
                    OfficialPreparedStateCheck.invoke(player.changed,player,box.invoke(null,4),box.invoke(null,6));
                } else if(scenario.equals("cancel")) on(worker,()->{runtime.release();return null;});
                else if(scenario.equals("callback-error")) OfficialPreparedStateCheck.invoke(player.error,player,null);
                boolean failed=false;
                try {reset.get(3,TimeUnit.SECONDS);}catch(ExecutionException expected){failed=true;}
                check(failed==(scenario.equals("cancel")||scenario.equals("cleanup-error")),"Wrong reset result "+scenario);
                on(worker,()->{
                    check(OfficialPreloadQueueCheck.field("resettingPlayer").get(runtime)==null,"Pending reset leaked");
                    check(OfficialPreloadQueueCheck.field("player").get(runtime)==null,"Active player leaked");
                    check((OfficialPreloadQueueCheck.field("idlePlayer").get(runtime)==player)==scenario.equals("success"),"Wrong idle ownership");
                    return null;
                });
                OfficialPreparedStateCheck.invoke(player.changed,player,box.invoke(null,4),box.invoke(null,6));
                on(worker,()->{runtime.release();runtime.release();return null;});
                check(player.releases==1,"Duplicate or missing release "+scenario+": "+player.releases);
                check(player.stops==1,"Duplicate stop");
                System.out.println("PASS "+scenario);
            }
        } finally {worker.removeCallbacksAndMessages(null);thread.quitSafely();thread.join(3000);}
    }
}
