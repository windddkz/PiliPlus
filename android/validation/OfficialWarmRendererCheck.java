package com.example.piliplus.official;

import android.os.Handler;
import android.os.HandlerThread;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/** Checks ownership of an unused renderer across client close, handoff, and reclamation. */
public final class OfficialWarmRendererCheck {
    public static final class Renderer {
        int releases;
        boolean fail;
        public void quitExternalRender() {
            releases++;
            if (fail) throw new IllegalStateException("injected renderer cleanup failure");
        }
    }
    public static final class Player {
        int releases;
        public void release() { releases++; }
    }
    private static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }
    public static void main(String[] args) throws Exception {
        HandlerThread thread = new HandlerThread("warm-renderer-check");
        thread.start();
        Handler worker = new Handler(thread.getLooper());
        Method take = OfficialRuntime.class.getDeclaredMethod("takeExternalRenderer");
        take.setAccessible(true);
        try {
            for (String scenario : new String[] {"close", "take", "trim", "release", "retry"}) {
                OfficialRuntime runtime = new OfficialRuntime(
                        OfficialPreloadQueueCheck.context(), worker, event -> {});
                Renderer renderer = new Renderer();
                OfficialPreparedStateCheck.set(runtime, "warmRenderer", renderer);
                OfficialStoppedReuseCheck.on(worker, () -> {
                    if (scenario.equals("close")) {
                        runtime.close();
                        runtime.close();
                        check(renderer.releases == 0, "Warm client close discarded its unused renderer");
                        check(OfficialPreloadQueueCheck.field("warmRenderer").get(runtime) == renderer,
                                "Warm renderer ownership changed on close");
                    } else if (scenario.equals("take")) {
                        check(take.invoke(runtime) == renderer, "Handoff replaced the prepared renderer");
                        check(OfficialPreloadQueueCheck.field("warmRenderer").get(runtime) == null,
                                "Handoff left two owners");
                        runtime.trimPreloads();
                        check(renderer.releases == 0, "Trim reclaimed a transferred renderer");
                        OfficialPreparedStateCheck.set(runtime, "externalRenderer", renderer);
                        runtime.close();
                    } else if (scenario.equals("trim")) {
                        runtime.trimPreloads();
                        runtime.trimPreloads();
                        check(renderer.releases == 1, "Trim did not release exactly once");
                    } else if (scenario.equals("retry")) {
                        Player player = new Player();
                        OfficialPreparedStateCheck.set(runtime, "player", player);
                        renderer.fail = true;
                        try {
                            runtime.release();
                            throw new AssertionError("Renderer cleanup failure was hidden");
                        } catch (InvocationTargetException expected) {
                            check(expected.getCause() instanceof IllegalStateException,
                                    "Unexpected cleanup failure");
                        }
                        check(player.releases == 1, "Idle cleanup failure prevented audio/player release");
                        check(OfficialPreloadQueueCheck.field("warmRenderer").get(runtime) == renderer,
                                "Failed cleanup lost the retry handle");
                        renderer.fail = false;
                    }
                    runtime.release();
                    runtime.release();
                    check(renderer.releases == (scenario.equals("retry") ? 2 : 1),
                            "Missing or duplicate renderer cleanup: " + scenario);
                    check(OfficialPreloadQueueCheck.field("warmRenderer").get(runtime) == null,
                            "Unused renderer survived full release");
                    return null;
                });
                System.out.println("PASS warm renderer " + scenario);
            }
        } finally {
            worker.removeCallbacksAndMessages(null);
            thread.quitSafely();
            thread.join(3000);
        }
    }
}
