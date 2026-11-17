package com.example.piliplus.official;

import android.media.ImageReader;
import android.graphics.PixelFormat;
import android.os.*;
import android.view.Surface;
import dalvik.system.DexClassLoader;
import java.lang.reflect.Method;
import java.util.*;

/** Exercises the production surface callback ownership without invoking a decoder. */
public final class OfficialResumedOutputCheck {
    public static final class Output {
        Object listener;
        public void setOnFirstFrameListener(Object listener) { this.listener = listener; }
        public void setOnFrameRenderedListener(Object listener) {}
    }
    public static final class Renderer {
        int resets;
        public void resetHasCallFirstFrame() { resets++; }
    }
    public static final class Player { public void release() {} }
    static void notify(Object listener, Handler worker) throws Exception {
        listener.getClass().getInterfaces()[0].getMethod("onFirstFrame").invoke(listener);
        OfficialPreparedStateCheck.flush(worker);
    }
    public static void main(String[] args) throws Exception {
        android.content.Context context = OfficialPreloadQueueCheck.context();
        HandlerThread thread = new HandlerThread("resumed-output-check");
        thread.start();
        Handler worker = new Handler(thread.getLooper());
        try (ImageReader first = ImageReader.newInstance(16,16,PixelFormat.RGBA_8888,2);
             ImageReader second = ImageReader.newInstance(16,16,PixelFormat.RGBA_8888,2)) {
            List<String> events = new ArrayList<>();
            OfficialRuntime runtime = new OfficialRuntime(context, worker,
                    event -> events.add(event.getString("event")));
            OfficialPreparedStateCheck.set(runtime,"loader",new DexClassLoader(args[0],
                    "/data/local/tmp",null,OfficialResumedOutputCheck.class.getClassLoader()));
            OfficialPreparedStateCheck.set(runtime,"player",new Player());
            OfficialPreparedStateCheck.set(runtime,"generation",7L);
            OfficialPreparedStateCheck.set(runtime,"outputSurface",first.getSurface());
            OfficialPreparedStateCheck.set(runtime,"firstVideoFrameDelivered",true);
            Output output = new Output(); Renderer renderer = new Renderer();
            OfficialPreparedStateCheck.set(runtime,"externalOutput",output);
            OfficialPreparedStateCheck.set(runtime,"externalRenderer",renderer);
            Method watch = OfficialRuntime.class.getDeclaredMethod("watchResumedOutput",Surface.class);
            watch.setAccessible(true);
            watch.invoke(runtime,first.getSurface());
            Object previous = output.listener;
            notify(previous,worker);
            if (!events.equals(List.of("first_video_frame")) || renderer.resets != 1)
                throw new AssertionError("current output not delivered: "+events);
            events.clear();
            OfficialPreparedStateCheck.set(runtime,"outputSurface",second.getSurface());
            notify(previous,worker);
            watch.invoke(runtime,second.getSurface());
            Object current = output.listener;
            OfficialPreparedStateCheck.set(runtime,"firstVideoFrameDelivered",false);
            notify(current,worker);
            Bundle request = new Bundle(); request.putBoolean("waitForPlaybackOutput",true);
            OfficialPreparedStateCheck.set(runtime,"openRequest",request);
            OfficialPreparedStateCheck.set(runtime,"retainedResume",true);
            OfficialPreparedStateCheck.set(runtime,"startPosition",1000L);
            OfficialPreparedStateCheck.set(runtime,"initialSeekComplete",true);
            watch.invoke(runtime,second.getSurface());
            current = output.listener;
            notify(current,worker);
            if (!events.equals(List.of("retained_video_preview"))
                    || OfficialPreloadQueueCheck.field("firstVideoFrameDelivered").getBoolean(runtime))
                throw new AssertionError("Retained preview was not delivered independently: "+events);
            events.clear();
            OfficialPreparedStateCheck.set(runtime,"initialSeekComplete",false);
            notify(current,worker);
            OfficialPreparedStateCheck.set(runtime,"initialSeekComplete",true);
            OfficialPreparedStateCheck.set(runtime,"startPosition",2000L);
            notify(current,worker);
            OfficialPreparedStateCheck.set(runtime,"startPosition",1000L);
            Method cancel = OfficialRuntime.class.getDeclaredMethod("cancelInitialOutput");
            cancel.setAccessible(true); cancel.invoke(runtime);
            OfficialPreparedStateCheck.set(runtime,"retainedResume",false);
            OfficialPreparedStateCheck.set(runtime,"firstVideoFrameDelivered",true);
            OfficialPreparedStateCheck.set(runtime,"generation",8L);
            notify(current,worker);
            OfficialPreparedStateCheck.set(runtime,"generation",7L);
            OfficialPreparedStateCheck.set(runtime,"outputSurface",null);
            notify(current,worker);
            OfficialPreparedStateCheck.set(runtime,"outputSurface",second.getSurface());
            OfficialPreparedStateCheck.set(runtime,"player",null);
            notify(current,worker);
            if (!events.isEmpty()) throw new AssertionError("stale output revealed: "+events);
            OfficialPreparedStateCheck.set(runtime,"externalRenderer",null);
            runtime.release();
            if (OfficialPreloadQueueCheck.field("firstVideoFrameDelivered").getBoolean(runtime))
                throw new AssertionError("output state survived release");
            System.out.println("Current output, old surface, initial load, newer source, detach and release checks passed");
        } finally {
            worker.removeCallbacksAndMessages(null);
            thread.quitSafely(); thread.join();
        }
    }
}
