package com.example.piliplus.official;

import android.os.*;
import java.lang.reflect.Method;
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;
import com.bilibili.ijk.callback.OnResourceUpdateListener;

/** Uses the production preparation/listener path before the native task is READY. */
public final class OfficialPreparationRefreshCheck {
    public static void main(String[] args) throws Exception {
        Looper.prepare();
        Handler worker = new Handler(Looper.myLooper());
        List<Bundle> events = new ArrayList<>();
        OfficialRuntime runtime = new OfficialRuntime(
                OfficialPreloadQueueCheck.context(), worker, events::add);
        var background = new OfficialForegroundPreloadCheck.Queue(3);
        var foreground = new OfficialForegroundPreloadCheck.Queue(1);
        for (Object[] entry : new Object[][] {{"preloads", background.cache},
                {"preloader", background}, {"foregroundPreloads", foreground.cache},
                {"foregroundPreloader", foreground}, {"player", new OfficialForegroundPreloadCheck.Handle()},
                {"openRequest", new Bundle()}, {"loader", new dalvik.system.DexClassLoader(
                        "", null, null, OfficialPreparationRefreshCheck.class.getClassLoader())}})
            OfficialForegroundPreloadCheck.field((String) entry[0]).set(runtime, entry[1]);
        OfficialForegroundPreloadCheck.field("generation").setLong(runtime, 7);
        OfficialForegroundPreloadCheck.field("awaitingPreload").setLong(runtime, 7);
        OfficialForegroundPreloadCheck.field("preloadsPaused").setBoolean(runtime, true);
        @SuppressWarnings("unchecked")
        OfficialResourceRefresh<Bundle> requests = (OfficialResourceRefresh<Bundle>)
                OfficialForegroundPreloadCheck.field("resourceRefresh").get(runtime);
        requests.open();
        var handle = new OfficialForegroundPreloadCheck.Handle();
        Object media = OfficialForegroundPreloadCheck.media(handle);
        OfficialForegroundPreloadCheck.prepare(runtime, media);
        OfficialForegroundPreloadCheck.check(handle.resourceListener != null);
        AtomicReference<Object> result = new AtomicReference<>("pending");
        AtomicReference<Throwable> failure = new AtomicReference<>();
        Thread nativeRequest = new Thread(() -> {
            try { result.set(((OnResourceUpdateListener) handle.resourceListener).onUpdate(null)); }
            catch (Throwable error) { failure.set(error); }
        });
        nativeRequest.start();
        long deadline = SystemClock.uptimeMillis() + 2000;
        worker.post(new Runnable() {
            boolean completed;
            public void run() {
                try {
                    OfficialForegroundPreloadCheck.check(SystemClock.uptimeMillis() < deadline);
                    if (!completed && !events.isEmpty()) {
                        OfficialForegroundPreloadCheck.check(events.size() == 1
                                && "resource_refresh".equals(events.get(0).getString("event"))
                                && foreground.moved.isEmpty());
                        Method bind = OfficialRuntime.class.getDeclaredMethod(
                                "bindResourceUpdates", Object.class, long.class);
                        bind.setAccessible(true);
                        bind.invoke(runtime, handle, 7L);
                        // Rebinding during handoff must not cancel the outstanding update ticket.
                        OfficialForegroundPreloadCheck.field("generation").setLong(runtime, 8);
                        OfficialForegroundPreloadCheck.check(requests.complete(
                                events.get(0).getLong("requestId"), new Bundle()));
                        completed = true;
                    }
                    if (!completed || nativeRequest.isAlive()) {
                        worker.postDelayed(this, 10);
                        return;
                    }
                    OfficialForegroundPreloadCheck.check(result.get() == null && failure.get() == null);
                    ((OnResourceUpdateListener) handle.resourceListener).onUpdate(null);
                    OfficialForegroundPreloadCheck.check(events.size() == 1);
                    runtime.release();
                    foreground.ack(media, "REMOVED");
                    OfficialForegroundPreloadCheck.check(handle.released == 1 && !requests.isOpen());
                    Looper.myLooper().quit();
                } catch (Throwable error) { throw new AssertionError(error); }
            }
        });
        Looper.loop();
        System.out.println("PASS preparation requests refresh before READY; handoff preserves pending ticket; stale callback and release cannot revive it");
    }
}
