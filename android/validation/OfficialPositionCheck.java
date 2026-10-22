package com.example.piliplus.official;

import android.os.Handler;
import android.os.HandlerThread;

/** Checkpoint queries must read the requested source rather than a cached heartbeat. */
public final class OfficialPositionCheck {
    public static final class Player {
        int calls;
        long value = 162540;
        public long getCurrentPosition() { calls++; return value; }
    }
    public static void main(String[] args) throws Exception {
        HandlerThread thread = new HandlerThread("position-check");
        thread.start();
        try {
            OfficialRuntime runtime = new OfficialRuntime(OfficialPreloadQueueCheck.context(),
                    new Handler(thread.getLooper()), event -> {});
            Player player = new Player();
            OfficialPreparedStateCheck.set(runtime, "player", player);
            OfficialPreparedStateCheck.set(runtime, "load", 7L);
            OfficialPreparedStateCheck.set(runtime, "prepared", true);
            if (runtime.position(7) != 162540) throw new AssertionError("Current position missing");
            player.value = 162750;
            if (runtime.position(7) != 162750) throw new AssertionError("Cached position reused");
            reject(runtime, 6);
            OfficialPreparedStateCheck.set(runtime, "prepared", false);
            reject(runtime, 7);
            OfficialPreparedStateCheck.set(runtime, "prepared", true);
            OfficialPreparedStateCheck.set(runtime, "player", null);
            reject(runtime, 7);
            if (player.calls != 2) throw new AssertionError("Invalid owner reached the player");
            System.out.println("PASS current/changing/stale/unprepared/released position checkpoints");
        } finally {
            thread.quitSafely();
            thread.join();
        }
    }
    private static void reject(OfficialRuntime runtime, long load) throws Exception {
        try { runtime.position(load); }
        catch (IllegalStateException expected) { return; }
        throw new AssertionError("Invalid position query accepted");
    }
}
