package com.example.piliplus.official;

import android.content.Context;
import android.os.Bundle;
import android.os.Looper;
import android.os.SystemClock;
import java.lang.reflect.*;
import java.util.*;

/** Checks the actual runtime's queue without creating a decoder or network request. */
public final class OfficialPreloadQueueCheck {
    static void check(boolean value) {
        if (!value)
            throw new AssertionError();
    }
    static Field field(String name) throws Exception {
        Field f = OfficialRuntime.class.getDeclaredField(name);
        f.setAccessible(true);
        return f;
    }
    private static Context context;
    static Context context() throws Exception {
        if (context == null) {
            if (Looper.myLooper() == null)
                Looper.prepareMainLooper();
            Class<?> type = Class.forName("android.app.ActivityThread");
            Object thread = type.getMethod("systemMain").invoke(null);
            Context system = (Context) type.getMethod("getSystemContext").invoke(thread);
            context = system.createPackageContext("com.android.shell", 0);
            Field operationPackage = context.getClass().getDeclaredField("mOpPackageName");
            operationPackage.setAccessible(true);
            operationPackage.set(context, "com.android.shell");
            Field attribution = context.getClass().getDeclaredField("mAttributionSource");
            attribution.setAccessible(true);
            attribution.set(context,
                    new android.content.AttributionSource.Builder(android.os.Process.myUid())
                            .setPackageName("com.android.shell")
                            .build());
        }
        return context;
    }
    public static final class Control {
        int pauses, resumes;
        public int pauseAllTask() {
            pauses++;
            return 0;
        }
        public int resumeAllTask() {
            resumes++;
            return 0;
        }
    }
    public static final class Handle {
        int releases;
        public void release() {
            releases++;
        }
    }
    static void selectedWithRetention() throws Exception {
        Class<?> mediaType = Class.forName(OfficialRuntime.class.getName() + "$NativeMedia");
        Constructor<?> constructor =
                mediaType.getDeclaredConstructor(Object.class, boolean.class, boolean.class);
        constructor.setAccessible(true);
        Field item = mediaType.getDeclaredField("item");
        item.setAccessible(true);
        Object[] media = new Object[3];
        Handle[] handles = {new Handle(), new Handle(), new Handle()};
        Map<Object, String> names = new IdentityHashMap<>();
        Map<Object, Long> tasks = new IdentityHashMap<>();
        List<String> calls = new ArrayList<>();
        for (int n = 0; n < 3; n++) {
            media[n] = constructor.newInstance(null, false, true);
            item.set(media[n], handles[n]);
            names.put(media[n], "m" + n);
        }
        OfficialPreloadCache<Object> cache =
                new OfficialPreloadCache<>(new OfficialPreloadCache.Backend<Object>() {
                    public void add(long r, long t, Object i) {
                        tasks.put(i, t);
                    }
                    public void detach(long r, long t, Object i) {
                        calls.add("detach:" + names.get(i));
                    }
                    public void interrupt(Object i) {
                        calls.add("interrupt:" + names.get(i));
                    }
                    public void remove(long r, long t, Object i) {
                        calls.add("remove:" + names.get(i));
                    }
                    public void release(Object i) throws Exception {
                        ((Handle) item.get(i)).release();
                    }
                    public void failed(Exception e) {
                        throw new AssertionError(e);
                    }
                }, (delay, action) -> {}, SystemClock::elapsedRealtime);
        for (int n = 0; n < 3; n++) {
            check(cache.add("m" + n, media[n]));
            cache.event(0, tasks.get(media[n]), "READY", 0);
        }
        OfficialRuntime runtime = new OfficialRuntime(context(), null, null);
        Handle player = new Handle();
        field("preloads").set(runtime, cache);
        field("player").set(runtime, player);
        field("generation").setLong(runtime, 7);
        field("awaitingPreload").setLong(runtime, 7);
        Method prepare = OfficialRuntime.class.getDeclaredMethod("prepareNativeMedia", String.class,
                mediaType, boolean.class, long.class, Bundle.class, long.class);
        prepare.setAccessible(true);
        prepare.invoke(runtime, "m0", media[0], true, 7L, new Bundle(),
                SystemClock.elapsedRealtime() + 20000);
        check(calls.equals(List.of("detach:m0")));
        check(cache.size() == 3 && handles[0].releases == 0 && handles[1].releases == 0
                && handles[2].releases == 0);
        cache.event(999, 1, "DETACHED", 0);
        check(cache.size() == 3);
        runtime.release();
        check(player.releases == 1 && handles[0].releases == 0);
        cache.event(7, 1, "DETACHED", 0);
        cache.event(7, 1, "DETACHED", 0);
        check(handles[0].releases == 1 && cache.size() == 2);
        check(calls.equals(List.of("detach:m0")));
        cache.discardExcept(null);
        cache.event(8, 3, "REMOVED", 0);
        cache.event(9, 5, "REMOVED", 0);
        check(cache.size() == 0 && handles[1].releases == 1 && handles[2].releases == 1);
        System.out.println(
                "Actual cached preparation: other candidates retained, ACK ownership and late cancellation passed");
    }
    private static void coldWorkerWaitsForBudget() throws Exception {
        AssertionError initializing = new AssertionError("Cold preload started runtime initialization");
        OfficialRuntime runtime = new OfficialRuntime(context(), null, event -> { throw initializing; });
        runtime.preloadPlayback(false, 1, null, 0);
        Bundle request = new Bundle();
        request.putString("preloadToken", "cold-worker");
        for (String kind : List.of("source", "audio")) {
            String url = "https://example.invalid/" + kind;
            request.putString(kind, url);
            Bundle stream = new Bundle();
            stream.putString("source", url);
            stream.putInt("id", kind.equals("audio") ? 30280 : 80);
            stream.putInt("bandwidth", 10000);
            stream.putStringArrayList("backups", new ArrayList<>());
            request.putBundle(kind.equals("audio") ? "audioTrack" : "sourceTrack", stream);
        }
        Map<?, ?> pending = (Map<?, ?>) field("pendingPreloads").get(runtime);
        Bundle initial = runtime.preload(request);
        check("queued".equals(initial.getString("preloadState")));
        String key = initial.getString("preloadKey");
        check(key != null && key.equals(runtime.preload(request).getString("preloadKey")));
        request.putLong("position", 6000);
        Bundle resumed = runtime.preload(request);
        check("queued".equals(resumed.getString("preloadState")));
        check(!key.equals(resumed.getString("preloadKey")) && pending.containsKey(resumed.getString("preloadKey")));
        check(pending.size() == 1 && field("preloader").get(runtime) == null);
        check(field("warmRenderer").get(runtime) == null);
        try {
            runtime.preloadPlayback(true, 1, null, 0);
            throw new AssertionError("Budget grant did not start pending work");
        } catch (AssertionError observed) {
            if (observed != initializing) throw observed;
        }
        runtime.trimPreloads();
        runtime.preloadPlayback(true, 1, null, 0);
        check(pending.isEmpty() && field("preloader").get(runtime) == null);
    }
    public static void main(String[] args) throws Exception {
        coldWorkerWaitsForBudget();
        checkQueue(30);
        checkQueue(10);
        checkQueue(8);
        checkQueue(7);
    }
    private static void checkQueue(int capacity) throws Exception {
        storedPositionsFollowWrites();
        changedPositionReleasesPreviousWriter();
        OfficialRuntime priorityRuntime = new OfficialRuntime(context(), null, null);
        Method priority = OfficialRuntime.class.getDeclaredMethod("preloadPriority", String.class);
        priority.setAccessible(true);
        List<String> candidates = new ArrayList<>();
        for (int i = 0; i < 12; i++)
            candidates.add("BV1Sc411U7m6:" + (i + 1));
        priorityRuntime.enablePreloads(true, candidates, 10);
        check((int) priority.invoke(priorityRuntime, candidates.get(9)) == 9);
        check((int) priority.invoke(priorityRuntime, candidates.get(10)) == 110);
        Collections.reverse(candidates);
        priorityRuntime.enablePreloads(true, candidates, 6);
        check((int) priority.invoke(priorityRuntime, candidates.get(0)) == 0);
        check((int) priority.invoke(priorityRuntime, candidates.get(6)) == 106);
        priorityRuntime.enablePreloads(false);
        check((int) priority.invoke(priorityRuntime, candidates.get(0)) == Integer.MAX_VALUE);
        List<String> calls = new ArrayList<>();
        Map<String, long[]> removals = new LinkedHashMap<>();
        OfficialPreloadCache<String> cache =
                new OfficialPreloadCache<>(new OfficialPreloadCache.Backend<String>() {
                    public void add(long r, long t, String i) {
                        calls.add("add:" + i);
                    }
                    public void detach(long r, long t, String i) {
                        throw new AssertionError();
                    }
                    public void interrupt(String i) {
                        calls.add("interrupt:" + i);
                    }
                    public void remove(long r, long t, String i) {
                        calls.add("remove:" + i);
                        removals.put(i, new long[] {r, t});
                    }
                    public void release(String i) {
                        calls.add("release:" + i);
                    }
                    public void failed(Exception e) {
                        throw new AssertionError(e);
                    }
                }, (delay, action) -> {}, SystemClock::elapsedRealtime, capacity);
        OfficialRuntime runtime = new OfficialRuntime(context(), null, null);
        field("preloads").set(runtime, cache);
        Control control = new Control();
        field("preloader").set(runtime, control);
        field("preloadsEnabled").setBoolean(runtime, true);
        field("preloadsPaused").setBoolean(runtime, true);
        field("preloadPermitUntil").setLong(runtime, SystemClock.elapsedRealtime() + 15000);
        @SuppressWarnings("unchecked")
        Map<String, Bundle> queue = (Map<String, Bundle>) field("pendingPreloads").get(runtime);
        Method drain = OfficialRuntime.class.getDeclaredMethod("drainPreloads");
        drain.setAccessible(true);
        Method take = OfficialRuntime.class.getDeclaredMethod("takePreloadProbe", String.class);
        take.setAccessible(true);
        String[] keys = new String[capacity];
        for (int i = 0; i < keys.length; i++)
            keys[i] = Character.toString((char) ('a' + i));
        Bundle request = new Bundle();
        request.putLong("preloadQueuedAt", SystemClock.elapsedRealtime());
        check(OfficialRuntime.PRELOAD_PARALLELISM == 4);
        for (int i = 0; i < 4; i++)
            check(cache.add(keys[i], keys[i]));
        queue.put("next", request);
        drain.invoke(runtime);
        check(cache.preparing() == 4 && queue.size() == 1 && calls.size() == 4);
        for (int i = 0; i < 3; i++)
            cache.event(0, 2L * i + 1, "READY", 0);
        field("player").set(runtime, new Handle());
        field("prepared").setBoolean(runtime, true);
        field("playbackBuffered").setLong(runtime, 5000);
        drain.invoke(runtime);
        check(cache.preparing() == 1 && queue.size() == 1 && calls.size() == 4);
        field("player").set(runtime, null);
        field("prepared").setBoolean(runtime, false);
        field("playbackBuffered").setLong(runtime, 0);
        queue.clear();
        for (int i = 0; i < keys.length; i++) {
            if (i >= 4)
                check(cache.add(keys[i], keys[i]));
            cache.event(0, 2L * i + 1, "READY", 0);
        }
        queue.put("next", request);
        drain.invoke(runtime);
        check(control.resumes == 1 && cache.size() == capacity && queue.size() == 1
                && calls.subList(capacity, calls.size()).equals(List.of("interrupt:a", "remove:a")));
        drain.invoke(runtime);
        check(calls.size() == capacity + 2 && queue.size() == 1);
        cache.event(999, 1, "REMOVED", 0);
        take.invoke(runtime, new Object[] {null});
        check(cache.size() == capacity && queue.size() == 1 && calls.size() == capacity + 2);
        queue.clear();
        Bundle expired = new Bundle();
        expired.putLong("preloadQueuedAt", SystemClock.elapsedRealtime() - 30001);
        queue.put("expired", expired);
        queue.put("b", request);
        drain.invoke(runtime);
        check(queue.isEmpty() && calls.size() == capacity + 2);
        field("player").set(runtime, new Handle());
        queue.put("next", request);
        drain.invoke(runtime);
        check(queue.size() == 1 && control.pauses == 1 && calls.size() == capacity + 2);
        field("prepared").setBoolean(runtime, true);
        field("playbackBuffered").setLong(runtime, 4999);
        drain.invoke(runtime);
        check(control.resumes == 1 && queue.size() == 1);
        field("playbackBuffered").setLong(runtime, 5000);
        drain.invoke(runtime);
        check(control.resumes == 2 && calls.size() == capacity + 2);
        field("preloadPermitUntil").setLong(runtime, 0);
        drain.invoke(runtime);
        check(control.pauses == 2 && queue.size() == 1);
        runtime.enablePreloads(false);
        check(queue.isEmpty() && cache.size() == capacity && calls.size() == capacity + 2);
        Method scope = OfficialRuntime.class.getDeclaredMethod("syncPreloadScope", Bundle.class);
        scope.setAccessible(true);
        Bundle account = new Bundle();
        account.putString("preloadScope", "account-a");
        scope.invoke(runtime, account);
        check(calls.size() == capacity + 2);
        account.putString("preloadScope", "account-b");
        scope.invoke(runtime, account);
        check(removals.size() == capacity && cache.size() == capacity && queue.isEmpty());
        for (long[] movement : removals.values())
            cache.event(movement[0], movement[1], "REMOVED", 0);
        check(cache.size() == 0);
        Method identity =
                OfficialRuntime.class.getDeclaredMethod("preloadKey", Bundle.class, boolean.class);
        identity.setAccessible(true);
        Bundle source = new Bundle();
        source.putString("preloadToken", "account-a-token");
        source.putString("source", "https://example.invalid/v");
        source.putString("audio", "https://example.invalid/a");
        String original = (String) identity.invoke(runtime, source, false);
        String beginning = (String) identity.invoke(runtime, source, true);
        Set<String> positions = new HashSet<>();
        positions.add(beginning);
        for (long position : new long[] {10000, 30000, 3000, 120000}) {
            source.putLong("position", position);
            check(original.equals(identity.invoke(runtime, source, false)));
            check(positions.add((String) identity.invoke(runtime, source, true)));
        }
        source.putLong("position", 0);
        check(beginning.equals(identity.invoke(runtime, source, true)));
        source.putLong("position", 12345);
        check(original.equals(identity.invoke(runtime, source, false)));
        for (String key : new String[] {"source", "audio", "preloadToken"}) {
            Bundle changed = new Bundle(source);
            changed.putString(key,
                    key.equals("preloadToken") ? "account-b-token"
                                               : "https://example.invalid/changed");
            check(!original.equals(identity.invoke(runtime, changed, false)));
        }
        source.putString("cacheScope", "account-a");
        String persistent = (String) identity.invoke(runtime, source, false);
        String taskIdentity = (String) identity.invoke(runtime, source, true);
        java.nio.file.Path directory = java.nio.file.Files.createTempDirectory(
                java.nio.file.Paths.get("/data/local/tmp"), "piliplus-cache-identity-");
        OfficialMediaCache disk = new OfficialMediaCache(directory.toFile());
        OfficialMediaCache.Lease saved = disk.acquire(persistent, 2, Long.MAX_VALUE);
        check(saved != null && !saved.reused);
        java.nio.file.Files.write(saved.directory.toPath().resolve("80.bin"), new byte[] {1, 2, 3});
        disk.release(saved, true);
        source.putString("preloadToken", "renewed-request");
        check(persistent.equals(identity.invoke(runtime, source, false)));
        check(!taskIdentity.equals(identity.invoke(runtime, source, true)));
        source.putString("preloadScope", "new-process-generation");
        check(persistent.equals(identity.invoke(runtime, source, false)));
        try {
            OfficialRuntime restarted = new OfficialRuntime(context(), null, null);
            disk = new OfficialMediaCache(directory.toFile());
            OfficialMediaCache.Lease restored = disk.acquire(
                    (String) identity.invoke(restarted, source, false), 2, Long.MAX_VALUE);
            check(restored != null && restored.reused);
            check(Arrays.equals(new byte[] {1, 2, 3},
                    java.nio.file.Files.readAllBytes(
                            restored.directory.toPath().resolve("80.bin"))));
            disk.release(restored, false);
        } finally {
            disk.clear();
            java.nio.file.Files.delete(directory);
        }
        for (String name : new String[] {"source", "audio", "userAgent", "referer"}) {
            Bundle changed = new Bundle(source);
            changed.putString(name, "changed");
            check(!persistent.equals(identity.invoke(runtime, changed, false)));
        }
        source.putString("cacheScope", "account-b");
        check(!persistent.equals(identity.invoke(runtime, source, false)));
        source.putString("cacheScope", "../invalid");
        try {
            identity.invoke(runtime, source, false);
            throw new AssertionError("Invalid persistent scope accepted");
        } catch (InvocationTargetException expected) {
            check(expected.getCause() instanceof IllegalArgumentException);
        }
        source.putString("cacheScope", "account-a");
        for (String name : new String[] {"sourceTrack", "audioTrack"}) {
            Bundle track = new Bundle();
            track.putString("source", "https://example.invalid/track");
            track.putStringArrayList("backups", new ArrayList<>());
            track.putInt("id", name.equals("sourceTrack") ? 80 : 30280);
            source.putBundle(name, track);
            String before = (String) identity.invoke(runtime, source, false);
            track.putInt("id", name.equals("sourceTrack") ? 120 : 30251);
            check(!before.equals(identity.invoke(runtime, source, false)));
        }
        selectedWithRetention();
        System.out.println(
                "Actual queue: bounded retention, wrong ACK, expiry, duplicates, foreground priority, permit expiry, account invalidation and media identity passed");
    }
    static void changedPositionReleasesPreviousWriter() throws Exception {
        OfficialRuntime runtime = new OfficialRuntime(context(), null, null);
        Bundle request = new Bundle();
        request.putString("preloadToken", "position-check");
        request.putString("source", "https://example.invalid/video");
        request.putString("audio", "https://example.invalid/audio");
        Method identity =
                OfficialRuntime.class.getDeclaredMethod("preloadKey", Bundle.class, boolean.class);
        identity.setAccessible(true);
        String mediaKey = (String) identity.invoke(runtime, request, false);
        Class<?> mediaType = Class.forName(OfficialRuntime.class.getName() + "$NativeMedia");
        Constructor<?> constructor =
                mediaType.getDeclaredConstructor(Object.class, boolean.class, boolean.class);
        constructor.setAccessible(true);
        Field mediaIdentity = mediaType.getDeclaredField("mediaKey");
        mediaIdentity.setAccessible(true);
        Object media = constructor.newInstance(null, false, true);
        mediaIdentity.set(media, mediaKey);
        List<String> calls = new ArrayList<>();
        long[] removal = new long[2];
        OfficialPreloadCache<Object> cache =
                new OfficialPreloadCache<>(new OfficialPreloadCache.Backend<Object>() {
                    public void add(long r, long t, Object i) {}
                    public void detach(long r, long t, Object i) {
                        throw new AssertionError();
                    }
                    public void interrupt(Object i) {
                        calls.add("interrupt");
                    }
                    public void remove(long r, long t, Object i) {
                        removal[0] = r;
                        removal[1] = t;
                        calls.add("remove");
                    }
                    public void release(Object i) {
                        calls.add("release");
                    }
                    public void failed(Exception e) {
                        throw new AssertionError(e);
                    }
                }, (delay, action) -> {}, SystemClock::elapsedRealtime);
        field("preloads").set(runtime, cache);
        check(cache.add("position-10000", media));
        Method retire =
                OfficialRuntime.class.getDeclaredMethod("retireOtherPosition", Bundle.class);
        retire.setAccessible(true);
        request.putLong("position", 30000);
        check(Boolean.TRUE.equals(retire.invoke(runtime, request)));
        check(calls.equals(List.of("interrupt", "remove")));
        check(Boolean.TRUE.equals(retire.invoke(runtime, request)) && calls.size() == 2);
        Bundle unrelated = new Bundle(request);
        unrelated.putString("preloadToken", "another-video");
        check(Boolean.FALSE.equals(retire.invoke(runtime, unrelated)));
        cache.event(removal[0] + 1, removal[1], "REMOVED", 0);
        check(Boolean.TRUE.equals(retire.invoke(runtime, request)));
        cache.event(removal[0], removal[1], "REMOVED", 0);
        check(Boolean.FALSE.equals(retire.invoke(runtime, request)));
        check(calls.equals(List.of("interrupt", "remove", "release")));
        System.out.println(
                "New resume point waits for previous media writer ACK; other media retained");
    }
    static void storedPositionsFollowWrites() throws Exception {
        java.nio.file.Path root = java.nio.file.Files.createTempDirectory(
                java.nio.file.Path.of("/data/local/tmp"), "piliplus-position-check-");
        OfficialMediaCache disk = new OfficialMediaCache(root.toFile());
        try {
            OfficialRuntime runtime = new OfficialRuntime(context(), null, null);
            field("mediaCache").set(runtime, disk);
            @SuppressWarnings("unchecked")
            Map<String, String> stored = (Map<String, String>) field("storedPreloads").get(runtime);
            String media = "a".repeat(64), other = "b".repeat(64);
            stored.put("position-0", media);
            stored.put("position-10000", media);
            stored.put("other-video", other);
            Method acquire = OfficialRuntime.class.getDeclaredMethod(
                    "acquireMediaCache", String.class, int.class, long.class);
            acquire.setAccessible(true);
            OfficialMediaCache.Lease writer = (OfficialMediaCache.Lease) acquire.invoke(
                    runtime, media, 2, 100L * 1024 * 1024 * 1024);
            check(writer != null);
            // A writer may replace cached ranges; previous target positions need preparation again.
            check(!stored.containsKey("position-0") && !stored.containsKey("position-10000"));
            check(stored.get("other-video").equals(other));
            stored.put("new-position", media);
            check(acquire.invoke(runtime, media, 2, 100L * 1024 * 1024 * 1024) == null);
            check(stored.get("new-position").equals(media));
            disk.release(writer, false);
        } finally {
            disk.clear();
            try (var paths = java.nio.file.Files.walk(root)) {
                for (java.nio.file.Path path : paths.sorted(Comparator.reverseOrder()).toList())
                    java.nio.file.Files.delete(path);
            }
        }
        System.out.println(
                "Stored positions invalidated by new media writes; other videos and denied leases retained");
    }
}
