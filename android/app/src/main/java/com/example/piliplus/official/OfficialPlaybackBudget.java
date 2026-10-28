package com.example.piliplus.official;

import android.app.ActivityManager;
import android.content.Context;

/** Share the fixed media budget across the device's bounded playback slots. */
final class OfficialPlaybackBudget {
    static final int MAX_SLOTS = 4;
    static int slots(Context context) {
        ActivityManager manager = context.getSystemService(ActivityManager.class);
        if (manager == null) return 3;
        ActivityManager.MemoryInfo memory = new ActivityManager.MemoryInfo();
        manager.getMemoryInfo(memory);
        return slots(memory.totalMem, manager.isLowRamDevice());
    }
    static int slots(long totalMemory, boolean lowRam) {
        // A fourth isolated 4K player adds hundreds of MiB; keep the old limit on smaller devices.
        return !lowRam && totalMemory >= (12L << 30) ? MAX_SLOTS : 3;
    }
    private static void check(int slot, int count) {
        if (count < 3 || count > MAX_SLOTS || slot < 0 || slot >= count)
            throw new IllegalArgumentException("Invalid playback slot budget");
    }
    static int preloads(int slot, int count) {
        check(slot, count);
        return OfficialPreloadCache.MAX_ENTRIES / count
                + (slot < OfficialPreloadCache.MAX_ENTRIES % count ? 1 : 0);
    }
    static long diskBytes(int slot, int count) {
        check(slot, count);
        // Every slot owns preloads; the former sole-owner split starved the other writers.
        return OfficialMediaCache.TOTAL_BYTES / count
                + (slot < OfficialMediaCache.TOTAL_BYTES % count ? 1 : 0);
    }
}
