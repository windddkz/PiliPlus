package com.example.piliplus.official;

import android.os.*;
import dalvik.system.DexClassLoader;
import java.io.IOException;
import java.lang.reflect.*;
import dev.piliplus.dspbridge.DspBridge;

/** The resume condition must reach the bridge before either fresh or retained items are switched. */
public final class OfficialInitialPreviewCheck {
    public static final class Item {
        public void setResourceUpdateListener(Object value) {}
    }
    public static final class Player {
        boolean expected;
        int switches;
        public boolean switchItem(Object item) {
            if (DspBridge.initialPreviewDeferred != expected)
                throw new AssertionError("Preview condition arrived after item switch");
            switches++;
            return false;
        }
    }
    public static void main(String[] args) throws Exception {
        HandlerThread thread = new HandlerThread("preview-order-check");
        thread.start();
        Handler worker = new Handler(thread.getLooper());
        try {
            OfficialRuntime runtime = new OfficialRuntime(
                    OfficialPreloadQueueCheck.context(), worker, event -> {});
            DexClassLoader loader = new DexClassLoader(args[0], "/data/local/tmp", null,
                    OfficialInitialPreviewCheck.class.getClassLoader());
            OfficialPreparedStateCheck.set(runtime, "loader", loader);
            OfficialPreparedStateCheck.set(runtime, "openRequest", new Bundle());
            Player player = new Player();
            OfficialPreparedStateCheck.set(runtime, "player", player);
            Method use = OfficialRuntime.class.getDeclaredMethod("useItem", Object.class, long.class);
            use.setAccessible(true);
            Item retained = new Item();
            for (long position : new long[] {3375, 0, 8875, 0}) {
                player.expected = position > 0;
                OfficialPreparedStateCheck.set(runtime, "startPosition", position);
                try {
                    use.invoke(runtime, retained, 0L);
                    throw new AssertionError("Switch rejection was lost");
                } catch (InvocationTargetException error) {
                    if (!(error.getCause() instanceof IOException)
                            || !"switchItem rejected".equals(error.getCause().getMessage()))
                        throw error;
                }
            }
            if (player.switches != 4) throw new AssertionError("Missing item switch");
            System.out.println("Initial-preview resume/zero switching order and failed switch propagation passed");
        } finally {
            worker.removeCallbacksAndMessages(null);
            thread.quitSafely();
            thread.join();
        }
    }
}
