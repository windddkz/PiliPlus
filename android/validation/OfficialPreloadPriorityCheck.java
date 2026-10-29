package com.example.piliplus.official;

import android.os.Bundle;
import android.os.SystemClock;
import java.lang.reflect.*;
import java.util.*;

/** Exercise page-priority changes through the actual Runtime admission method. */
public final class OfficialPreloadPriorityCheck {
    static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    public static void main(String[] args) throws Exception {
        Class<?> type = Class.forName(OfficialRuntime.class.getName() + "$NativeMedia");
        Constructor<?> constructor = type.getDeclaredConstructor(Object.class, boolean.class, boolean.class);
        constructor.setAccessible(true);
        Object ready = constructor.newInstance(null, false, false);
        Object busy = constructor.newInstance(null, false, false);
        Map<Object, Integer> ranks = new IdentityHashMap<>();
        ranks.put(ready, 999);
        ranks.put(busy, 0);
        List<String> calls = new ArrayList<>();
        long[] removed = new long[2];
        OfficialPreloadCache<Object> cache = new OfficialPreloadCache<>(
                new OfficialPreloadCache.Backend<Object>() {
                    public void add(long request, long task, Object item) {}
                    public void detach(long request, long task, Object item) { throw new AssertionError(); }
                    public void interrupt(Object item) { calls.add("interrupt"); }
                    public void remove(long request, long task, Object item) {
                        check(item == busy, "Prepared data was discarded to free a preparation slot");
                        removed[0] = request; removed[1] = task; calls.add("remove");
                    }
                    public void release(Object item) { check(item == busy, "Wrong task released"); calls.add("release"); }
                    public void failed(Exception error) { throw new AssertionError(error); }
                }, (delay, action) -> {}, SystemClock::elapsedRealtime, 7, 1200000, ranks::get);
        cache.add("ready", ready); cache.event(0, 1, "READY", 0);
        cache.add("busy", busy);
        OfficialRuntime runtime = new OfficialRuntime(OfficialPreloadQueueCheck.context(), null, null);
        OfficialPreloadQueueCheck.field("preloads").set(runtime, cache);
        OfficialPreloadQueueCheck.field("preloader").set(runtime, new OfficialPreloadQueueCheck.Control());
        for (String field : List.of("preloadsEnabled", "coordinatedPreloads", "foregroundAllowsPreloads"))
            OfficialPreloadQueueCheck.field(field).setBoolean(runtime, true);
        OfficialPreloadQueueCheck.field("coordinatedParallelism").setInt(runtime, 1);
        OfficialPreloadQueueCheck.field("preloadPermitUntil").setLong(runtime, SystemClock.elapsedRealtime() + 15000);
        @SuppressWarnings("unchecked")
        Map<String, Integer> priorities = (Map<String, Integer>) OfficialPreloadQueueCheck.field("preloadPriorities").get(runtime);
        priorities.put("BV1VPBYBVEhy:34986329628", 0);
        @SuppressWarnings("unchecked")
        Map<String, Bundle> queue = (Map<String, Bundle>) OfficialPreloadQueueCheck.field("pendingPreloads").get(runtime);
        Bundle request = new Bundle();
        request.putLong("preloadQueuedAt", SystemClock.elapsedRealtime());
        request.putString("preloadCandidate", "BV1VPBYBVEhy:34986329628");
        queue.put("visible", request);
        Method drain = OfficialRuntime.class.getDeclaredMethod("drainPreloads"); drain.setAccessible(true);
        drain.invoke(runtime);
        check(calls.isEmpty(), "Equal priority preparation was interrupted");
        ranks.put(busy, 100);
        drain.invoke(runtime);
        check(calls.equals(List.of("interrupt", "remove")), "Lower page task was not interrupted");
        check(cache.preparing() == 1 && cache.size() == 2 && queue.size() == 1,
                "Unacknowledged cancellation freed a preparation slot");
        drain.invoke(runtime);
        cache.event(removed[0] + 1, removed[1], "REMOVED", 0);
        cache.event(0, removed[1], "READY", 0);
        drain.invoke(runtime);
        check(calls.size() == 2 && cache.preparing() == 1 && queue.size() == 1,
                "Repeated drain or stale event bypassed cancellation acknowledgement");
        cache.event(removed[0], removed[1], "REMOVED", 0);
        cache.event(removed[0], removed[1], "REMOVED", 0);
        check(calls.equals(List.of("interrupt", "remove", "release")) && cache.preparing() == 0
                        && cache.size() == 1 && cache.ready("ready") && queue.get("visible") == request,
                "Acknowledged removal lost prepared data or the waiting candidate");
        System.out.println("Actual Runtime: page priority preempts busy preparation; exact ACK owns the slot; ready data retained");
    }
}
