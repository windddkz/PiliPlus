package com.example.piliplus.official;

import android.os.*;
import dalvik.system.DexClassLoader;
import java.lang.reflect.*;
import java.util.*;

/** Runs the production callback ordering against the bundled Kotlin interfaces. */
public final class OfficialInitialFrameCheck {
    public static final class Player {
        public long getDuration() {
            return 1000000L;
        }
    }
    public static void main(String[] args) throws Exception {
        android.content.Context context = OfficialPreloadQueueCheck.context();
        HandlerThread thread = new HandlerThread("initial-frame-check");
        thread.start();
        Handler worker = new Handler(thread.getLooper());
        try {
            DexClassLoader loader = new DexClassLoader(args[0], "/data/local/tmp", null,
                    OfficialInitialFrameCheck.class.getClassLoader());
            Method factory = OfficialRuntime.class.getDeclaredMethod(
                    "callback", int.class, String.class, long.class);
            factory.setAccessible(true);
            for (long start : new long[] {0, 634080, 1100000}) {
                for (boolean firstBeforeSeek : new boolean[] {true, false}) {
                    for (boolean timedOut : new boolean[] {false, true}) {
                        List<String> events = new ArrayList<>();
                        OfficialRuntime runtime = new OfficialRuntime(context, worker,
                                event -> events.add(event.getString("event")));
                        Player player = new Player();
                        OfficialPreparedStateCheck.set(runtime, "loader", loader);
                        OfficialPreparedStateCheck.set(runtime, "player", player);
                        OfficialPreparedStateCheck.set(runtime, "generation", 7L);
                        OfficialPreparedStateCheck.set(runtime, "startPosition", start);
                        Object first = factory.invoke(runtime, 1, "first_frame", 7L);
                        Object seek = factory.invoke(runtime, 5, "seek_complete", 7L);
                        Object stale = factory.invoke(runtime, 5, "seek_complete", 6L);
                        long target = Math.min(start, player.getDuration());
                        OfficialPreparedStateCheck.invoke(first, 1);
                        OfficialPreparedStateCheck.flush(worker);
                        checkFrames(events, 0, "audio callback");
                        if (firstBeforeSeek) {
                            OfficialPreparedStateCheck.invoke(first, 0);
                            OfficialPreparedStateCheck.flush(worker);
                            checkFrames(events, start == 0 ? 1 : 0,
                                    "preview before accurate initial seek");
                        }
                        OfficialPreparedStateCheck.invoke(stale, player, target, target, true, false);
                        OfficialPreparedStateCheck.invoke(seek, player, target, target, false, false);
                        OfficialPreparedStateCheck.invoke(seek, player, target, target + 1, true, false);
                        OfficialPreparedStateCheck.invoke(seek, player, -1L, target, true, false);
                        OfficialPreparedStateCheck.flush(worker);
                        checkFrames(events, firstBeforeSeek && start == 0 ? 1 : 0,
                                "unrelated/invalid seek");
                        OfficialPreparedStateCheck.invoke(seek, player, target, target, true, timedOut);
                        OfficialPreparedStateCheck.flush(worker);
                        checkFrames(events, firstBeforeSeek ? 1 : 0, "matching seek");
                        if (!firstBeforeSeek) {
                            OfficialPreparedStateCheck.invoke(first, 0);
                            OfficialPreparedStateCheck.flush(worker);
                            checkFrames(events, 1, "first frame after seek");
                        }
                        OfficialPreparedStateCheck.invoke(seek, player, target, target, true, timedOut);
                        OfficialPreparedStateCheck.flush(worker);
                        checkFrames(events, 1, "duplicate seek");
                        OfficialPreparedStateCheck.set(runtime, "generation", 8L);
                        OfficialPreparedStateCheck.invoke(first, 0);
                        OfficialPreparedStateCheck.flush(worker);
                        OfficialPreparedStateCheck.set(runtime, "generation", 7L);
                        OfficialPreparedStateCheck.set(runtime, "player", null);
                        OfficialPreparedStateCheck.invoke(first, 0);
                        OfficialPreparedStateCheck.flush(worker);
                        checkFrames(events, 1, "stale/released first frame");
                        OfficialPreparedStateCheck.set(runtime, "pendingFirstVideoFrame", true);
                        Method release = OfficialRuntime.class.getDeclaredMethod("release", boolean.class);
                        release.setAccessible(true);
                        release.invoke(runtime, false);
                        if (OfficialPreloadQueueCheck.field("pendingFirstVideoFrame").getBoolean(runtime)
                                || OfficialPreloadQueueCheck.field("initialSeekComplete").getBoolean(runtime))
                            throw new AssertionError("Initial frame state survived release");
                    }
                }
            }
            System.out.println("Initial frame ordering, seek identity, EOF, timeout and stale callbacks passed");
        } finally {
            worker.removeCallbacksAndMessages(null);
            thread.quitSafely();
            thread.join();
        }
    }
    private static void checkFrames(List<String> events, int expected, String step) {
        if (events.contains("error")
                || Collections.frequency(events, "first_video_frame") != expected)
            throw new AssertionError(step + ": " + events);
    }
}
