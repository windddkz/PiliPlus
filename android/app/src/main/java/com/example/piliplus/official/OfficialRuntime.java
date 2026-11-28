package com.example.piliplus.official;

import android.content.Context;
import android.os.*;
import android.view.Surface;
import android.view.SurfaceControl;
import dalvik.system.DexClassLoader;
import org.json.JSONObject;
import java.io.*;
import java.lang.reflect.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.*;

/** One original player owns audio, video and timing in our dedicated process. */
@android.annotation.TargetApi(26) // The plugin rejects Android versions below 26.
final class OfficialRuntime {
    static final int PRELOAD_PARALLELISM = 4;
    interface Events {
        void send(Bundle data);
    }
    interface Action {
        void run() throws Exception;
    }
    private final Context context;
    private final Handler worker;
    private final Events events;
    private final long cacheBudget;
    private final File runtimeFiles;
    private DexClassLoader loader;
    private Object player, item, externalRenderer, externalOutput;
    private Object idlePlayer;
    private Object warmRenderer;
    private boolean codecQueryScheduled;
    private CompletableFuture<Void> resettingPlayer;
    private Object preloader, foregroundPreloader, awaitingPreloader;
    private OfficialPreloadCache<NativeMedia> preloads, foregroundPreloads;
    private NativeMedia awaitingOutput;
    private OfficialMediaCache mediaCache;
    private boolean mediaCacheAttempted;
    private final Map<Object, OfficialMediaCache.Lease> itemCaches = new IdentityHashMap<>();
    private final ThreadPoolExecutor preloadProbeWorker = new ThreadPoolExecutor(1, 1, 0L,
            TimeUnit.MILLISECONDS, new ArrayBlockingQueue<>(PRELOAD_PARALLELISM),
            r -> new Thread(r, "official-preload-probe"));
    private final Map<String, PreloadProbe> preloadProbes = new HashMap<>();
    private final Map<String, Bundle> pendingPreloads = new LinkedHashMap<>();
    private long preloadEpoch, awaitingPreload;
    private boolean preloadsEnabled = true, preloadsPaused, playbackBuffering;
    private long playbackBuffered;
    private boolean coordinatedPreloads, foregroundAllowsPreloads;
    private int coordinatedParallelism = 1;
    private long preloadTurnEnd;
    private int preloadPriorityCount = 6;
    private long preloadPermitUntil;
    private String preloadScope, nextListKey;
    private final Map<String, String> storedPreloads = new LinkedHashMap<>();
    private final Map<String, Integer> preloadPriorities = new HashMap<>();
    private final Map<String, String> mediaCandidates = new LinkedHashMap<>();
    private static final class NativeMedia {
        final Object asset;
        final boolean hdr, nativeMetadata;
        Object item;
        long preloadTarget = 2000;
        String preloadKey, mediaKey, candidate;
        boolean preloadComplete;
        NativeMedia(Object asset, boolean hdr, boolean nativeMetadata) {
            this.asset = asset;
            this.hdr = hdr;
            this.nativeMetadata = nativeMetadata;
        }
    }
    private static final class PreloadProbe {
        final long epoch;
        Future<DashSource[]> future;
        Bundle request;
        PreloadProbe(long epoch) {
            this.epoch = epoch;
        }
        DashSource[] await() throws InterruptedIOException {
            try {
                return future.get(300, TimeUnit.MILLISECONDS);
            } catch (ExecutionException | CancellationException | TimeoutException unavailable) {
                return null;
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                throw new InterruptedIOException("Preload probe wait interrupted");
            } finally {
                future.cancel(true);
            }
        }
    }

    private OfficialAudioRoute route;
    private Surface outputSurface;
    private SurfaceControl outputParent;
    private int windowWidth, windowHeight;
    private int outputWindowGeneration = -1;
    private OfficialHdrSurface hdrSurface;
    private OfficialHdrSurface retainedHdrSurface;
    private long hdrWindowRevision;
    private boolean hdrWindowReady;
    void outputWindow(Bundle data) throws Exception {
        if (hdrSurface != null) cancelInitialOutput();
        outputWindowGeneration = data.getInt("surfaceGeneration", -1);
        if (Build.VERSION.SDK_INT < 33)
            return;
        SurfaceControl next = data.getParcelable("parent");
        SurfaceControl previous = outputParent;
        outputParent = next;
        windowWidth = data.getInt("windowWidth");
        windowHeight = data.getInt("windowHeight");
        try {
            if (next == null || !next.isValid()) releaseRetainedHdrSurface();
            updateHdrSurface();
        } finally {
            if (previous != null)
                previous.release();
        }
    }
    private void updateHdrSurface() {
        if (hdrSurface != null && (outputParent == null || !outputParent.isValid()
                || (displayWidth > 0 && displayHeight > 0))) {
            long revision = ++hdrWindowRevision, token = generation, source = load;
            int window = outputWindowGeneration;
            OfficialHdrSurface target = hdrSurface;
            SurfaceControl parent = outputParent;
            hdrWindowReady = false;
            hdrSurface.update(parent, windowWidth, windowHeight, displayWidth, displayHeight,
                    openRequest, command -> worker.post(command), () -> run(token, () -> {
                        if (revision != hdrWindowRevision || source != load || target != hdrSurface
                                || window != outputWindowGeneration || parent != outputParent
                                || parent == null || !parent.isValid() || target.frameTransform == null
                                || parked) return;
                        hdrWindowReady = true;
                        if (retainedResume && !wantedPlaying && outputSurface != null
                                && outputSurface.isValid()) {
                            pendingFirstVideoFrame = true;
                            initialOutputReady = !waitForInitialOutput();
                            deliverFirstVideoFrame();
                        } else watchInitialOutput();
                    }));
            if (firstVideoFrameDelivered) emit("frame_transform");
        }
    }
    private void releaseRetainedHdrSurface() {
        if (retainedHdrSurface == null) return;
        retainedHdrSurface.close();
        retainedHdrSurface = null;
    }
    private Bundle openRequest;
    private volatile long generation, load;
    private final OfficialResourceRefresh<Bundle> resourceRefresh = new OfficialResourceRefresh<>();
    private AtomicInteger resourceUpdates = new AtomicInteger();
    private boolean initAttempted, prepared, graphActive, dspActive, awaitingMediaInfo;
    private volatile boolean wantedPlaying;
    private volatile long firstTextureGeneration = -1;
    private int observedPlayerState = -1;
    private boolean awaitingPlayingState;
    private java.util.function.Consumer<Boolean> capturePauseReply;
    private OfficialVideoTracks videoPolicy;
    private int actualVideoQuality;
    private boolean automaticVideoActive;
    private long videoControlRequest, lastVideoControlRequest;
    private int videoControlTarget;
    private boolean videoControlPreviousAuto;
    private float speed = 1, volume = 1;
    private long startPosition;
    private boolean initialSeekComplete, pendingFirstVideoFrame;
    private boolean firstVideoFrameDelivered;
    private long initialOutputPosition = -1;
    private boolean initialOutputReady;
    private InitialOutput initialOutput;
    private OfficialRetainedPlayback retention;
    private android.media.AudioTrack retainedAudio;
    private boolean parked, retainedResume;

    private final class InitialOutput implements Runnable, android.media.MediaCodec.OnFrameRenderedListener {
        final long token = generation, source = load;
        final Surface surface = outputSurface;
        final Object renderer = externalRenderer;
        final OfficialHdrSurface hdr = hdrSurface;
        final int window = outputWindowGeneration;
        private android.media.MediaCodec codec;
        volatile long baseline = initialOutputPosition, position = -1;
        private volatile boolean clockReady;
        private long clockWaitStarted = -1;
        private long lastTimestamp = Long.MIN_VALUE;
        private boolean cancelled, armed;

        synchronized boolean current() {
            return !cancelled && initialOutput == this && token == generation && source == load
                    && outputSurface == surface && player != null
                    && (hdr == null || (hdr == hdrSurface && window == outputWindowGeneration));
        }
        synchronized void cancel() { cancelled = true; }
        synchronized boolean armed() { return !cancelled && armed; }
        synchronized void frame(long timestamp) throws Exception {
            if (!current() || (hdr != null && !hdrWindowReady)) return;
            boolean fresh = timestamp != lastTimestamp;
            lastTimestamp = timestamp;
            if (!armed && fresh && baseline >= 0 && timestamp / 1000 >= baseline
                    && wantedPlaying && clockReady && position > baseline) {
                armed = true;
                // This callback precedes this frame's swap; the window listener follows glFinish.
                if (hdr == null) invoke(renderer, "resetHasCallFirstFrame");
                if (android.util.Log.isLoggable("PiliPreload", android.util.Log.DEBUG))
                    android.util.Log.d("PiliPreload", "OUTPUT_CANDIDATE load=" + source
                            + " pts=" + timestamp + " position=" + position + " baseline=" + baseline);
            }
        }
        void detachCodec() throws Exception {
            android.media.MediaCodec old = codec;
            codec = null;
            try {
                if (old != null) old.setOnFrameRenderedListener(null, null);
            } catch (IllegalStateException ignored) {
                // A quality switch may already have released the previous decoder.
            } finally {
                if (hdr != null) bridge("clearVideoCodec");
            }
        }
        void complete() throws Exception {
            if (!current() || !armed()) return;
            if (android.util.Log.isLoggable("PiliPreload", android.util.Log.DEBUG))
                android.util.Log.d("PiliPreload", "OUTPUT_WINDOW load=" + load
                        + " baseline=" + baseline);
            initialOutputReady = true;
            if (retainedResume) pendingFirstVideoFrame = true;
            cancel();
            worker.removeCallbacks(this);
            if (hdr != null) detachCodec();
            // Removing the SDR frame listener rebuilds filters; defer until output teardown.
            else invoke(externalOutput, "setOnFirstFrameListener", (Object) null);
            deliverFirstVideoFrame();
        }
        @Override public void onFrameRendered(android.media.MediaCodec sender, long pts, long nanos) {
            OfficialRuntime.this.run(token, () -> {
                if (!current() || sender != codec) return;
                // This library supplies media PTS in nanos too; only use the explicit PTS field.
                frame(pts);
                if (armed()) complete();
            });
        }
        @Override public void run() {
            if (!current() || armed() || !wantedPlaying || baseline < 0) return;
            OfficialRuntime.this.run(token, () -> {
                if (hdr != null) {
                    android.media.MediaCodec next = (android.media.MediaCodec) bridge("getVideoCodec");
                    if (next != null && next != codec) {
                        detachCodec();
                        try {
                            next.setOnFrameRenderedListener(this, worker);
                            codec = next;
                        } catch (IllegalStateException ignored) {
                            // Native quality changes can release this codec between GET and registration.
                            bridge("clearVideoCodec");
                        }
                    }
                }
                boolean observe = graphActive;
                clockReady = false;
                if (observe) bridge("beginOutputClockRead");
                long waitUs = 0;
                try {
                    position = (Long) invoke(player, "getCurrentPosition");
                } finally {
                    if (observe) waitUs = (Long) bridge("endOutputClockRead");
                }
                long now = SystemClock.uptimeMillis();
                if (waitUs > 0 && clockWaitStarted < 0) clockWaitStarted = now;
                // Keep the native clock's timeout as a fallback for unavailable timestamps.
                clockReady = waitUs <= 0
                        || now - clockWaitStarted >= Math.max(1, waitUs / 1000);
                if (retainedResume) {
                    android.media.AudioTimestamp stamp = new android.media.AudioTimestamp();
                    boolean valid = retainedAudio != null && bridge("getAudioTrack") == retainedAudio
                            && retainedAudio.getTimestamp(stamp);
                    long nanos = System.nanoTime();
                    clockReady &= retainedAudio != null && retention != null
                            && retention.outputReady(nanos, retainedAudio.getAudioSessionId(),
                                    stamp.framePosition, stamp.nanoTime, valid);
                    if (retention != null && retention.resumeExpired(nanos)) {
                        Bundle retry = new Bundle(openRequest);
                        retry.putBoolean("play", wantedPlaying);
                        retry.putBoolean("preserveOutput", true);
                        retry.putLong("position", Math.max(startPosition, position));
                        open(retry, outputSurface);
                        return;
                    }
                }
                worker.postDelayed(this, 10);
            });
        }
    }
    private int width, height, displayWidth, displayHeight, appliedEndpoint;
    private String loudnessMode = "off";
    private String preparationStage = "idle";
    private OfficialLoudness loudness = OfficialLoudness.resolve("off", null, null);

    OfficialRuntime(Context context, Handler worker, Events events) {
        this(context, worker, events, OfficialMediaCache.TOTAL_BYTES);
    }
    OfficialRuntime(Context context, Handler worker, Events events, long cacheBudget) {
        this(context, worker, events, cacheBudget, context.getFilesDir());
    }
    private final int preloadCapacity;
    OfficialRuntime(Context context, Handler worker, Events events, long cacheBudget, File runtimeFiles) {
        this(context, worker, events, cacheBudget, runtimeFiles, OfficialPlaybackBudget.preloads(0, 3));
    }
    OfficialRuntime(Context context, Handler worker, Events events, long cacheBudget, File runtimeFiles,
            int preloadCapacity) {
        if (preloadCapacity < 1 || preloadCapacity > OfficialPreloadCache.MAX_ENTRIES)
            throw new IllegalArgumentException("Invalid preload capacity");
        this.preloadCapacity = preloadCapacity;
        this.runtimeFiles = runtimeFiles;
        this.context = context;
        this.worker = worker;
        this.events = events;
        this.cacheBudget = cacheBudget;
    }
    private static String hash(byte[] bytes) throws Exception {
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(bytes);
        StringBuilder hex = new StringBuilder();
        for (byte b : digest)
            hex.append(String.format(Locale.ROOT, "%02x", b & 255));
        return hex.toString();
    }
    private static String hash(File file) throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        try (InputStream in = new FileInputStream(file)) {
            byte[] bytes = new byte[65536];
            for (int n; (n = in.read(bytes)) != -1;)
                digest.update(bytes, 0, n);
        }
        StringBuilder hex = new StringBuilder();
        for (byte b : digest.digest())
            hex.append(String.format(Locale.ROOT, "%02x", b & 255));
        return hex.toString();
    }
    private File materialize(File directory, String name, String expected) throws Exception {
        if (!name.matches("official\\.apk|audio-bridge-v1\\.dex|lib[a-zA-Z0-9_+.-]+\\.so")
                || !expected.matches("[0-9a-f]{64}"))
            throw new SecurityException("Invalid runtime manifest");
        File result = new File(directory, name);
        if (!result.exists()) {
            File temporary = File.createTempFile("runtime-", ".tmp", directory);
            try {
                try (InputStream in = context.getAssets().open("official_runtime/" + name);
                        OutputStream out = new FileOutputStream(temporary)) {
                    if (!temporary.setReadOnly())
                        throw new IOException("Cannot protect runtime");
                    byte[] bytes = new byte[65536];
                    for (int n; (n = in.read(bytes)) != -1;)
                        out.write(bytes, 0, n);
                }
                if (!expected.equals(hash(temporary)))
                    throw new SecurityException("Packaged runtime hash mismatch");
                if (!temporary.renameTo(result))
                    throw new IOException("Cannot install private runtime");
            } finally {
                temporary.delete();
            }
        }
        if (!expected.equals(hash(result)))
            throw new SecurityException("Cached runtime hash mismatch");
        return result;
    }
    // Android rejects restoring execute permission after modifying a file-backed code page.
    static File playerImage(File directory) throws Exception {
        byte[] bytes = Files.readAllBytes(new File(directory, "libijk.so").toPath());
        if (!hash(bytes).equals("d3971ffa09006581cf612f4d803fc8fd1677fe687f3712ae6d64953e55db5bc2"))
            throw new SecurityException("Unexpected player image");
        ByteBuffer code = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        int[][] changes = {{0x14898c, 0x97fffb92, 0xd503201f}, {0x1a93c4, 0x1b0a7d29, 0x9b0a7d29},
                {0x1a93c8, 0x1ac80928, 0x9ac80928}, {0x18b488, 0x540000ab, 0xd503201f},
                // Each stream reaches its own seek target/EOF/timeout; video completion must not reset audio.
                {0x148888, 0x394002a9, 0x39400269}, {0x148860, 0x940000e2, 0xd503201f},
                // Keep the last decoded buffer valid for EOF; replacement and destruction release it.
                {0x142c8c, 0x94013dac, 0xd503201f},
                // AudioGraph accepts 0.25x; the renderer otherwise silently rejects it before reaching the graph.
                {0x156c38, 0x1e2c1000, 0x1e2a1000},
                // Match the official legacy reader's 10ms EAGAIN retry; retain EOF and queue backpressure waits.
                {0x129390, 0x52800c89, 0x52800149}, {0x129398, 0x7101911f, 0x7100291f},
                // Count decoded frames of the limiting stream; otherwise queued audio can trigger false starvation.
                {0x139e98, 0x35000156, 0xd503201f}, {0x139ea4, 0xb90013ff, 0xb90013f6},
                // A guarded bridge suppresses only the prepare preview superseded by an accurate resume.
                {0x14d3ac, 0xf81e0ffe, 0xf0000c50}, {0x14d3b0, 0xa9014ff4, 0xf9456610},
                {0x14d3b4, 0xf9400813, 0xd61f0200},
                // Extend the final writable PT_LOAD by one pointer; original BSS ends at 0x2d8ac8.
                {0x110, 0x9ad8, 0x9ae0}};
        for (int[] change : changes) {
            if (code.getInt(change[0]) != change[1])
                throw new SecurityException("Player instruction mismatch");
            code.putInt(change[0], change[2]);
        }
        return writeImage(directory, "libijk.so", "player-", bytes);
    }
    static File demuxImage(File directory) throws Exception {
        byte[] bytes;
        try (InputStream in = new FileInputStream(new File(directory, "libijkffext.so"));
                ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) != -1;)
                out.write(buffer, 0, n);
            bytes = out.toByteArray();
        }
        if (!hash(bytes).equals("3fb5d9872b71c2fafe2dff810f6cc40fa30e379527df268db41d7e952fba7d3e"))
            throw new SecurityException("Unexpected demux image");
        ByteBuffer code = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        // Snapshot count and EOF under the queue lock; the producer may append its final batch when unlocked.
        int[][] changes = {{0x1b5288, 0x7100029f, 0xb94012b4}, {0x1b528c, 0x5400030d, 0x34000314},
                {0x1b52f8, 0xf9415ac8, 0xb9402ab3}, {0x1b52fc, 0xf9401100, 0xf94012a0},
                {0x1b530c, 0xb9402913, 0xd503201f},
                // Reuse small validated caches too; the original reader opens the network on a missing extent.
                {0x1bb01c, 0xf140c91f, 0xf100011f},
                // Relocate private pending/dispatch entries through the guarded import bridge before loading.
                {0x1b8f84, 0xb9407808, 0xd0001370}, {0x1b8f88, 0x7100011f, 0xf9419e10},
                {0x1b8f8c, 0x1a9f07e0, 0xd61f0200}, {0x1b8f90, 0xd65f03c0, 0xd503201f},
                {0x1b91f4, 0x52801908, 0xb0001370}, {0x1b91f8, 0xf9400c09, 0xf9419e10},
                {0x1b91fc, 0xd503201f, 0xd61f0200}, {0x1b9200, 0x9ba82428, 0xd503201f}};
        for (int[] change : changes) {
            if (code.getInt(change[0]) != change[1])
                throw new SecurityException("Demux instruction mismatch");
            code.putInt(change[0], change[2]);
        }
        return writeImage(directory, "libijkffext.so", "demux-", bytes);
    }
    static File networkImage(File directory) throws Exception {
        byte[] bytes;
        try (InputStream in = new FileInputStream(new File(directory, "libijksdl.so"));
                ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) != -1;)
                out.write(buffer, 0, n);
            bytes = out.toByteArray();
        }
        if (!hash(bytes).equals("2da376f9875d9bc7e375769a42481ab0a5af738acd6bf3a4d19d4aad954f427c"))
            throw new SecurityException("Unexpected network image");
        ByteBuffer code = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        // Mark private GCM calls in x17; ordinary SSL_read PLT calls set x17 to the dispatch address.
        int[][] changes = {{0x1d664c, 0xd10203ff, 0x10000011}, {0x1d6650, 0xa9077bfd, 0x90000610},
                {0x1d6654, 0x9101c3fd, 0xf9472210}, {0x1d6658, 0xf9400ba9, 0xd61f0200}};
        for (int[] change : changes) {
            if (code.getInt(change[0]) != change[1])
                throw new SecurityException("Network instruction mismatch");
            code.putInt(change[0], change[2]);
        }
        return writeImage(directory, "libijksdl.so", "network-", bytes);
    }
    private static File writeImage(File directory, String name, String prefix, byte[] bytes)
            throws Exception {
        String expected = hash(bytes);
        File folder = new File(directory, prefix + expected);
        if (!folder.isDirectory() && !folder.mkdirs())
            throw new IOException("Cannot create native image directory");
        File image = new File(folder, name);
        if (!image.exists()) {
            File temporary = File.createTempFile(prefix, ".tmp", folder);
            try {
                try (OutputStream out = new FileOutputStream(temporary)) {
                    if (!temporary.setReadOnly())
                        throw new IOException("Cannot protect native image");
                    out.write(bytes);
                }
                if (!expected.equals(hash(temporary)))
                    throw new SecurityException("Player image write mismatch");
                if (!temporary.renameTo(image))
                    throw new IOException("Cannot install native image");
            } finally {
                temporary.delete();
            }
        }
        if (!expected.equals(hash(image)))
            throw new SecurityException("Cached native image mismatch");
        return folder;
    }
    static void verifyMappedImage(File image, Reader maps) throws Exception {
        String expected = image.getCanonicalPath(), suffix = "/" + image.getName();
        boolean found = false;
        BufferedReader lines = new BufferedReader(maps);
        for (String line; (line = lines.readLine()) != null;) {
            int start = line.indexOf('/');
            if (start < 0)
                continue;
            String path = line.substring(start);
            if (!path.endsWith(suffix) && !path.endsWith(suffix + " (deleted)"))
                continue;
            if (!new File(path).getCanonicalPath().equals(expected))
                throw new SecurityException("Unexpected mapped native image");
            found = true;
        }
        if (!found)
            throw new SecurityException("Native image not mapped");
    }
    void initialize() throws Exception {
        if (loader != null)
            return;
        if (initAttempted)
            throw new IllegalStateException("Runtime initialization previously failed");
        initAttempted = true;
        stage("runtime_assets");
        byte[] bytes;
        try (InputStream in = context.getAssets().open("official_runtime/runtime-manifest.json");
                ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[4096];
            for (int n; (n = in.read(buffer)) != -1;)
                out.write(buffer, 0, n);
            bytes = out.toByteArray();
        }
        JSONObject manifest = new JSONObject(new String(bytes, "UTF-8"));
        JSONObject original = manifest.getJSONObject("files"),
                   owned = manifest.getJSONObject("owned"), code = manifest.getJSONObject("code");
        if (!"audio_engine".equals(manifest.getString("engine"))
                || !"arm64-v8a".equals(manifest.getString("abi")) || original.length() != 9
                || owned.length() != 3 || code.length() != 1 || !code.has("official.apk"))
            throw new SecurityException("Unexpected runtime set");
        File root = new File(runtimeFiles, "official-runtime");
        // Installation and pruning must not replace a file another process is loading.
        try (java.nio.channels.FileChannel guard = OfficialRuntimeCache.openLockChannel(root);
                java.nio.channels.FileLock ignored = guard.lock()) {
            File directory = new File(root, hash(("platform-loader-v2:" + hash(bytes)).getBytes("UTF-8")));
            if (!directory.isDirectory() && !directory.mkdirs())
                throw new IOException("Cannot create runtime directory");
            for (JSONObject group : new JSONObject[] {original, owned, code})
                for (Iterator<String> it = group.keys(); it.hasNext();) {
                    String name = it.next();
                    materialize(directory, name, group.getString(name));
                }
            stage("runtime_image");
            File playerDirectory = playerImage(directory);
            File demuxDirectory = demuxImage(directory);
            File networkDirectory = networkImage(directory);
            // Run before loading any native library; rollback rebuilds its own assets from its APK.
            OfficialRuntimeCache.Result cache =
                    OfficialRuntimeCache.prune(directory.getParentFile(), directory.getName());
            Bundle cacheEvent = new Bundle();
            cacheEvent.putString("event", "runtime_cache_cleanup");
            cacheEvent.putLong("removedBytes", cache.removedBytes);
            cacheEvent.putInt("removedDirectories", cache.removedDirectories);
            cacheEvent.putInt("failedDirectories", cache.failedDirectories);
            emit(cacheEvent);
            // Standard platform-parent loading preserves Java isolation and a compilable ART context.
            loader = new DexClassLoader(new File(directory, "official.apk").getPath()
                            + File.pathSeparator + new File(directory, "audio-bridge-v1.dex").getPath(),
                    context.getCodeCacheDir().getPath(),
                    playerDirectory.getPath() + File.pathSeparator + demuxDirectory.getPath()
                            + File.pathSeparator + networkDirectory.getPath() + File.pathSeparator
                            + directory.getPath(),
                    Context.class.getClassLoader());
            try {
                stage("foundation");
                invoke(cls("com.bilibili.lib.foundation.Foundation"), "init", context,
                        context.getSharedPreferences(
                                "official_runtime_foundation", Context.MODE_PRIVATE),
                        construct("com.bilibili.lib.foundation.Foundation$Configuration"));
                stage("library_load");
                invoke(cls("com.bilibili.ijk.utils.IJKLibLoader").getField("INSTANCE").get(null),
                        "ensureLoaded");
                File demux = new File(demuxDirectory, "libijkffext.so");
                try (Reader maps = new FileReader("/proc/self/maps")) {
                    verifyMappedImage(demux, maps);
                }
                android.util.Log.i("PiliRuntimeImage", "verified " + demux.getPath());
                File network = new File(networkDirectory, "libijksdl.so");
                try (Reader maps = new FileReader("/proc/self/maps")) {
                    verifyMappedImage(network, maps);
                }
                android.util.Log.i("PiliRuntimeImage", "verified " + network.getPath());
                Object logger = construct("com.bilibili.ijk.utils.IJKLog");
                invoke(logger, "initLogger", false, null, 2);
                Field singleton = logger.getClass().getDeclaredField("instance");
                singleton.setAccessible(true);
                singleton.set(null, logger);
                stage("dsp_register");
                bridge("registerDsp");
                bridge("installMediaInspection");
                bridge("installMediaCache",
                        new File(context.getCacheDir(), "official-media").getCanonicalPath());
                bridge("installFirstSeek");
                bridge("installMediaDash");
                bridge("installMediaSwitch");
                bridge("installMediaAdaptive");
                boolean networkReadBaseline =
                        "profile".equals(com.example.piliplus.BuildConfig.BUILD_TYPE)
                        && new File(context.getExternalFilesDir(null), "research259-network-baseline")
                                   .isFile();
                bridge("installNetworkRead", !networkReadBaseline);
                bridge("installTlsCrypto");
                Object params =
                        cls("com.bilibili.ijk.player.IJKNativeParams").getField("INSTANCE").get(null);
                List<?> keys = (List<?>) invoke(params, "nativeKeys$srcs_base_ijk_ijk_library_android");
                if (!keys.contains("ijk.audio_engine.enable"))
                    throw new IllegalStateException("Audio engine option unavailable");
                invoke(params, "nativeSetConfig$srcs_base_ijk_ijk_library_android",
                        "ijk.audio_engine.enable", "true");
                emit("runtime_ready");
            } catch (Exception | LinkageError error) {
                loader = null;
                throw error;
            }
        }
    }
    void warmUp() throws Exception {
        initialize();
        // The official bootstrap probes GPU capabilities before creating a playback window.
        invoke(cls("tv.danmaku.ijk.media.player.render.core.BiliRenderContext"), "init", context);
        if (player == null && externalRenderer == null && warmRenderer == null) {
            warmRenderer = createExternalRenderer();
            preloadTrace("RENDER_WARM");
        }
    }
    private Object createExternalRenderer() throws Exception {
        invoke(cls("tv.danmaku.ijk.media.player.render.core.BiliRenderContext"), "init", context);
        cls("tv.danmaku.ijk.media.player.render.IjkExternalRenderThread")
                .getField("EXTERNAL_RENDER_TYPE").setInt(null, 0);
        return construct("tv.danmaku.ijk.media.player.render.IjkExternalRenderThread");
    }
    private Object takeExternalRenderer() throws Exception {
        Object renderer = warmRenderer;
        warmRenderer = null;
        if (renderer != null) preloadTrace("RENDER_TAKE");
        return renderer != null ? renderer : createExternalRenderer();
    }
    private void releaseWarmRenderer() throws Exception {
        if (warmRenderer != null) {
            invoke(warmRenderer, "quitExternalRender");
            warmRenderer = null;
            preloadTrace("RENDER_DROP");
        }
    }
    private java.util.ArrayList<String> preferredVideoCodecs;
    private boolean queriedVideoCodecs;
    java.util.ArrayList<String> preferredVideoCodecs() {
        if (queriedVideoCodecs)
            return preferredVideoCodecs;
        queriedVideoCodecs = true;
        try {
            Class<?> helper = cls("tv.danmaku.ijk.media.player.IjkCodecHelper");
            java.util.ArrayList<String> codecs = new java.util.ArrayList<>();
            if (Boolean.TRUE.equals(helper.getMethod("isAv1SupportInternal").invoke(null)))
                codecs.add("AV1");
            String hevc = (String) helper.getMethod("getBestCodecNameEnter", String.class)
                                  .invoke(null, "video/hevc");
            if (hevc != null && !hevc.isEmpty())
                codecs.add("HEVC");
            codecs.add("AVC");
            preferredVideoCodecs = codecs;
        } catch (Exception | LinkageError error) {
            android.util.Log.w("PiliCodecCapability", "Official capability query unavailable");
        }
        return preferredVideoCodecs;
    }
    private Class<?> cls(String name) throws Exception {
        return loader.loadClass(name);
    }
    private static Class<?> boxed(Class<?> t) {
        if (t == int.class)
            return Integer.class;
        if (t == long.class)
            return Long.class;
        if (t == float.class)
            return Float.class;
        if (t == boolean.class)
            return Boolean.class;
        if (t == double.class)
            return Double.class;
        if (t == byte.class)
            return Byte.class;
        return t;
    }
    private static boolean matches(Class<?>[] types, Object[] args) {
        if (types.length != args.length)
            return false;
        for (int i = 0; i < types.length; i++)
            if (args[i] == null ? types[i].isPrimitive() : !boxed(types[i]).isInstance(args[i]))
                return false;
        return true;
    }
    private static Object invoke(Object target, String name, Object... args) throws Exception {
        if (target == null)
            throw new IllegalStateException("Player is not open");
        Class<?> type = target instanceof Class<?> ? (Class<?>) target : target.getClass();
        for (Method method : type.getDeclaredMethods())
            if (method.getName().equals(name) && matches(method.getParameterTypes(), args)) {
                method.setAccessible(true);
                return method.invoke(target instanceof Class<?> ? null : target, args);
            }
        throw new NoSuchMethodException(name);
    }
    private Object construct(String name, Object... args) throws Exception {
        for (Constructor<?> c : cls(name).getDeclaredConstructors())
            if (matches(c.getParameterTypes(), args)) {
                c.setAccessible(true);
                return c.newInstance(args);
            }
        throw new NoSuchMethodException(name + " constructor");
    }
    private Object bridge(String method, Object... args) throws Exception {
        return invoke(cls("dev.piliplus.dspbridge.DspBridge"), method, args);
    }
    private void emit(Bundle data) {
        if (parked && !"error".equals(data.getString("event"))
                && !"resource_error".equals(data.getString("event"))) return;
        data.putLong("load", load);
        if ("prepared".equals(data.getString("event"))
                || "retained_prepared".equals(data.getString("event")))
            data.putBoolean("buffering", playbackBuffering);
        if ("first_video_frame".equals(data.getString("event"))
                || "retained_video_preview".equals(data.getString("event"))
                || "frame_transform".equals(data.getString("event"))) {
            data.putInt("surfaceGeneration", outputWindowGeneration);
            data.putBoolean("pausedPreview", !wantedPlaying);
            // HDR bypasses the ordinary UI Surface; retain pixels from its decoder target.
            if (hdrSurface != null) {
                data.putParcelable("frameSurface", hdrSurface.surface);
                data.putFloatArray("frameTransform", hdrSurface.frameTransform);
            }
        }
        events.send(data);
    }
    private void emit(String name) {
        Bundle data = new Bundle();
        data.putString("event", name);
        emit(data);
    }
    private void stage(String name) {
        preparationStage = name;
        if (android.util.Log.isLoggable("PiliPreload", android.util.Log.DEBUG))
            android.util.Log.d("PiliRuntimeStage", name);
        Bundle event = new Bundle();
        event.putString("event", "preparation_stage");
        event.putString("stage", name);
        emit(event);
    }
    String failureCode(String operation, Throwable error) {
        while (error instanceof InvocationTargetException && error.getCause() != null)
            error = error.getCause();
        return operation + "_" + preparationStage + "_" + error.getClass().getSimpleName();
    }
    private void fail(Throwable error) {
        while (error instanceof InvocationTargetException && error.getCause() != null)
            error = error.getCause();
        Bundle data = new Bundle();
        data.putString("event", "error");
        data.putString("error", failureCode("callback", error));
        emit(data);
    }
    private void run(long token, Action action) {
        if (token != generation || player == null)
            return;
        try {
            action.run();
        } catch (Throwable error) {
            fail(error);
        }
    }
    private void updateDisplaySize() throws Exception {
        Object media = invoke(item, "getMediaInfo");
        if (videoPolicy != null) {
            int quality = (Integer) invoke(media, "getVideoQn");
            for (OfficialStream track : videoPolicy.tracks) {
                if (track.id == quality) {
                    actualVideoQuality = quality;
                    break;
                }
            }
        }
        int w = (Integer) invoke(media, "getWidth"), h = (Integer) invoke(media, "getHeight");
        // MediaCodec dimensions describe allocation; the page needs the source image dimensions.
        displayWidth = w > 0 && h > 0 ? w : width;
        displayHeight = w > 0 && h > 0 ? h : height;
        Bundle size = new Bundle();
        size.putString("event", "video_size");
        size.putInt("width", displayWidth);
        size.putInt("height", displayHeight);
        emit(size);
        updateHdrSurface();
    }
    private void deliverFirstVideoFrame() throws Exception {
        // The native preview can precede the accurate seek to the saved playback position.
        if (firstVideoFrameDelivered || !pendingFirstVideoFrame
                || (startPosition > 0 && !initialSeekComplete))
            return;
        if (waitForInitialOutput() && !initialOutputReady) {
            watchInitialOutput();
            return;
        }
        pendingFirstVideoFrame = false;
        firstVideoFrameDelivered = true;
        if (wantedPlaying) retainedResume = false;
        releaseRetainedHdrSurface();
        if (hdrSurface != null)
            releaseExternalRenderer();
        emit("first_video_frame");
    }
    private boolean waitForInitialOutput() {
        return (startPosition > 0 || retainedResume)
                && (hdrSurface == null ? externalRenderer != null : retainedResume)
                && openRequest != null && openRequest.getBoolean("waitForPlaybackOutput");
    }
    private void cancelInitialOutput() throws Exception {
        InitialOutput old = initialOutput;
        if (old == null) return;
        old.cancel();
        initialOutput = null;
        worker.removeCallbacks(old);
        if (old.hdr != null) old.detachCodec();
        if (externalOutput != null) {
            invoke(externalOutput, "setOnFrameRenderedListener", (Object) null);
            invoke(externalOutput, "setOnFirstFrameListener", (Object) null);
        }
    }
    private void watchInitialOutput() throws Exception {
        if (initialOutput != null || firstVideoFrameDelivered || !waitForInitialOutput()
                || outputSurface == null || !outputSurface.isValid()) return;
        InitialOutput watch = initialOutput = new InitialOutput();
        if (watch.hdr != null) {
            worker.post(watch);
            return;
        }
        Object each = Proxy.newProxyInstance(loader, new Class<?>[] {cls(
                "tv.danmaku.ijk.media.player.render.output.IJKEXTRendererInterface$OnFrameRenderedListener")},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "toString": return "PiliPlusInitialInput";
                        case "hashCode": return System.identityHashCode(proxy);
                        case "equals": return proxy == args[0];
                        case "invoke": watch.frame((Long) args[3]); return null;
                        default: throw new UnsupportedOperationException(method.getName());
                    }
                });
        Object first = Proxy.newProxyInstance(loader, new Class<?>[] {cls(
                "tv.danmaku.ijk.media.player.render.output.IJKEXTRendererInterface$OnFirstFrameListener")},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "toString": return "PiliPlusInitialOutput";
                        case "hashCode": return System.identityHashCode(proxy);
                        case "equals": return proxy == args[0];
                        case "onFirstFrame":
                            worker.post(() -> run(watch.token, () -> {
                                if (!watch.current()) return;
                                // Autoplay can replace the paused-window listener before its first frame.
                                if (retainedResume && initialSeekComplete && startPosition == watch.baseline)
                                    emit("retained_video_preview");
                                watch.complete();
                            }));
                            return null;
                        default: throw new UnsupportedOperationException(method.getName());
                    }
                });
        invoke(externalOutput, "setOnFrameRenderedListener", each);
        invoke(externalOutput, "setOnFirstFrameListener", first);
        worker.post(watch);
    }
    private void finishInitialOutputWait() throws Exception {
        if (openRequest != null) openRequest.putBoolean("waitForPlaybackOutput", false);
        cancelInitialOutput();
        deliverFirstVideoFrame();
    }
    private Object callback(int arity, String event, long token) throws Exception {
        Class<?> type = cls("kotlin.jvm.functions.Function" + arity);
        return Proxy.newProxyInstance(loader, new Class<?>[] {type}, (proxy, method, args) -> {
            switch (method.getName()) {
                case "toString":
                    return "PiliPlusOriginalPlayerCallback";
                case "hashCode":
                    return System.identityHashCode(proxy);
                case "equals":
                    return proxy == args[0];
                case "invoke":
                    break;
                default:
                    throw new UnsupportedOperationException(method.getName());
            }
            worker.post(() -> run(token, () -> {
                if (resettingPlayer != null) {
                    if (event.equals("state") && (Integer) invoke(args[2], "unbox-impl") == 6)
                        finishPlayerReset(true);
                    else if (event.equals("error")) finishPlayerReset(false);
                    return;
                }
                switch (event) {
                    case "state":
                        observePlayerState((Integer) invoke(args[2], "unbox-impl"));
                        if (observedPlayerState != 2)
                            break;
                        // Official state notifications survive an item-dependent prepared callback miss.
                    case "prepared":
                        if (prepared)
                            break;
                        updateDisplaySize();
                        if (videoPolicy != null) {
                            invoke(item, "updateDashAutoQnRange", videoPolicy.rangeMin(),
                                    videoPolicy.rangeMax());
                            invoke(player, "setDashAutoEnable", videoPolicy.automatic);
                            automaticVideoActive = videoPolicy.automatic;
                            emitQuality();
                        }
                        prepared = true;
                        stage("playback");
                        if (route.endpoint() != appliedEndpoint)
                            applyRoute();
                        speed(speed);
                        invoke(player, "setVolume", volume);
                        if (startPosition > 0)
                            invoke(player, "seekTo", true, startPosition, 5000L);
                        if (wantedPlaying) {
                            awaitingPlayingState = true;
                            invoke(player, "start");
                        }
                        emit("prepared");
                        heartbeat(token);
                        break;
                    case "first_frame":
                        if (Integer.valueOf(0).equals(args[0])) {
                            pendingFirstVideoFrame = true;
                            deliverFirstVideoFrame();
                        }
                        break;
                    case "quality":
                        if (((Number) args[3]).intValue() == 0) {
                            int quality = ((Number) args[2]).intValue();
                            if (videoPolicy != null)
                                videoPolicy.get(quality);
                            actualVideoQuality = quality;
                            emitQuality();
                        }
                        break;
                    case "video_control":
                        videoControlState(((Number) args[0]).longValue(),
                                ((Number) args[1]).intValue(), ((Number) args[2]).intValue(),
                                ((Number) args[4]).intValue(), ((Number) args[5]).intValue());
                        break;
                    case "completed":
                        wantedPlaying = false;
                        finishInitialOutputWait();
                        emit("completed");
                        break;
                    case "error":
                        int code = (Integer) args[1];
                        release();
                        Bundle failure = new Bundle();
                        failure.putString("event", "error");
                        failure.putString("error", "native_error_" + code);
                        emit(failure);
                        break;
                    case "video_size":
                        width = (Integer) args[1];
                        height = (Integer) args[2];
                        updateDisplaySize();
                        if (externalRenderer != null && hdrSurface == null
                                && displayWidth > 0 && displayHeight > 0)
                            invoke(externalRenderer, "setVideoSize", displayWidth, displayHeight);
                        if (width > 0 && height > 0 && outputSurface != null)
                            invoke(player, "setSurfaceSize", width, height);
                        break;
                    case "seek_complete":
                        Bundle seek = new Bundle();
                        seek.putString("event", "seek_complete");
                        seek.putLong("position", (Long) args[1]);
                        seek.putLong("target", (Long) args[2]);
                        seek.putLong("duration", (Long) invoke(player, "getDuration"));
                        seek.putBoolean("accurate", (Boolean) args[3]);
                        seek.putBoolean("timedOut", (Boolean) args[4]);
                        emit(seek);
                        long duration = seek.getLong("duration");
                        long initialTarget = duration > 0
                                ? Math.min(startPosition, duration) : startPosition;
                        if (seek.getBoolean("accurate")
                                && seek.getLong("position") >= 0
                                && seek.getLong("target") == initialTarget) {
                            initialSeekComplete = true;
                            initialOutputPosition = seek.getLong("position");
                            // A track can reach EOF before the requested position and produce no more frames.
                            if (seek.getBoolean("timedOut") || initialOutputPosition < initialTarget)
                                finishInitialOutputWait();
                            if (initialOutput != null) {
                                initialOutput.baseline = initialOutputPosition;
                                worker.removeCallbacks(initialOutput);
                                worker.post(initialOutput);
                            }
                            deliverFirstVideoFrame();
                        }
                        break;
                    case "buffering":
                        Bundle b = new Bundle();
                        b.putString("event", "buffering");
                        playbackBuffering = (Boolean) args[1];
                        b.putBoolean("buffering", playbackBuffering);
                        drainPreloads();
                        emit(b);
                        break;
                    default:
                        emit(event);
                }
            }));
            return cls("kotlin.Unit").getField("INSTANCE").get(null);
        });
    }

    private void emitQuality() {
        if (actualVideoQuality <= 0)
            return;
        Bundle event = new Bundle();
        event.putString("event", "quality");
        event.putInt("quality", actualVideoQuality);
        event.putInt("windowMaxQuality", videoPolicy == null ? 0 : videoPolicy.windowMaxQuality);
        event.putBoolean("automaticVideo", automaticVideoActive);
        emit(event);
    }
    void windowQuality(Bundle request) throws Exception {
        if (request.getLong("load", -1) != load || !prepared || player == null
                || videoPolicy == null)
            throw new IllegalStateException("Window range requires current prepared ladder");
        OfficialVideoTracks next = videoPolicy.growWindowRange(request.getInt("windowMaxQuality"));
        if (next == videoPolicy) return;
        if (automaticVideoActive)
            invoke(item, "updateDashAutoQnRange", next.rangeMin(), next.rangeMax());
        videoPolicy = next;
        openRequest.putInt("windowMaxQuality", next.windowMaxQuality);
        emitQuality();
    }
    void videoControl(Bundle request) throws Exception {
        long id = request.getLong("requestId", 0);
        if (request.getLong("load", -1) != load || !prepared || player == null
                || videoPolicy == null)
            throw new IllegalStateException("Video control requires current prepared ladder");
        if (id <= lastVideoControlRequest || videoControlRequest != 0)
            throw new IllegalStateException("Stale or pending video control");
        boolean automatic = request.getBoolean("automatic");
        int quality = request.getInt("quality", 0);
        if (automatic) {
            if (quality != 0)
                throw new IllegalArgumentException("Automatic video has no fixed target");
            for (OfficialStream track : videoPolicy.tracks)
                if (track.bandwidth <= 0)
                    throw new IllegalArgumentException("Automatic video requires bitrate metadata");
        } else
            videoPolicy.get(quality);
        lastVideoControlRequest = id;
        videoControlPreviousAuto = automaticVideoActive;
        if (automatic) {
            invoke(item, "updateDashAutoQnRange", videoPolicy.rangeMin(), videoPolicy.rangeMax());
            invoke(player, "setDashAutoEnable", true);
            automaticVideoActive = true;
            emitQuality();
            emitVideoControl(id, true);
            return;
        }
        // Same-qn requests still go through native: an automatic switch may already be in flight.
        invoke(player, "setDashAutoEnable", false);
        automaticVideoActive = false;
        emitQuality();
        videoControlRequest = id;
        videoControlTarget = quality;
        try {
            int result = ((Number) invoke(player, "switchStreamSmooth", id, 0, quality)).intValue();
            if (result != 0)
                finishVideoControl(false);
        } catch (Exception error) {
            finishVideoControl(false);
            throw error;
        }
    }
    void videoControlState(long request, int phase, int mediaType, int target, int error)
            throws Exception {
        if (request != videoControlRequest || request == 0 || mediaType != 0 || phase == 0)
            return;
        finishVideoControl(phase == 1 && error == 0 && target == videoControlTarget);
    }
    private void finishVideoControl(boolean success) throws Exception {
        long id = videoControlRequest;
        if (id == 0)
            return;
        videoControlRequest = 0;
        videoControlTarget = 0;
        if (!success) {
            invoke(player, "setDashAutoEnable", videoControlPreviousAuto);
            automaticVideoActive = videoControlPreviousAuto;
        }
        emitQuality();
        emitVideoControl(id, success);
    }
    private void emitVideoControl(long id, boolean success) {
        Bundle event = new Bundle();
        event.putString("event", "video_control");
        event.putLong("requestId", id);
        event.putBoolean("success", success);
        event.putBoolean("automaticVideo", automaticVideoActive);
        emit(event);
    }
    private static OfficialVideoTracks videoPolicy(Bundle request) {
        ArrayList<Bundle> list = request.getParcelableArrayList("videoTracks");
        if (list == null) {
            if (request.getBoolean("automaticVideo") || request.getInt("windowMaxQuality") != 0)
                throw new IllegalArgumentException("Missing video ladder");
            return null;
        }
        if (request.getBoolean("isLive") || request.getBoolean("audioOnly")
                || request.getString("audio") == null || list.size() > 20)
            throw new IllegalArgumentException(
                    "Video ladder requires network DASH video and audio");
        List<OfficialStream> tracks = new ArrayList<>();
        for (Bundle value : list) {
            if (value == null)
                throw new IllegalArgumentException("Missing ladder track");
            tracks.add(streamInfo(value, value.getString("source")));
        }
        OfficialStream audio =
                streamInfo(request.getBundle("audioTrack"), request.getString("audio"));
        if (audio == null)
            throw new IllegalArgumentException("Video ladder requires an identified audio track");
        return new OfficialVideoTracks(
                streamInfo(request.getBundle("sourceTrack"), request.getString("source")), tracks,
                request.getBoolean("automaticVideo"), request.getInt("windowMaxQuality"));
    }
    private List<Object> videoStreams(OfficialVideoTracks policy, OfficialStream single)
            throws Exception {
        List<Object> values = new ArrayList<>();
        for (OfficialStream track :
                policy == null ? Collections.singletonList(single) : policy.tracks)
            values.add(dashStream(track, 0));
        return values;
    }
    private int initialQuality(OfficialVideoTracks policy, OfficialStream single) throws Exception {
        if (policy == null || !policy.automatic)
            return single.id;
        int[] ids = new int[policy.tracks.size()];
        long[] rates = new long[ids.length];
        for (int i = 0; i < ids.length; i++) {
            ids[i] = policy.tracks.get(i).id;
            rates[i] = policy.tracks.get(i).bandwidth;
        }
        int low = Math.min(policy.max(), Math.max(32, policy.min())),
            high = Math.max(low, Math.min(116, policy.max()));
        if (policy.windowMaxQuality > 0) {
            low = policy.rangeMin();
            high = policy.rangeMax();
        }
        int chosen = (Integer) bridge("chooseStartup", single.id, low, high, ids, rates);
        policy.get(chosen);
        return chosen;
    }
    private NativeMedia media(Bundle request, DashSource[] tracks) throws Exception {
        String source = request.getString("source"), audio = request.getString("audio");
        String userAgent = request.getString("userAgent", "PiliPlus"),
               referer = request.getString("referer", "https://www.bilibili.com/");
        OfficialStream sourceTrack = streamInfo(request.getBundle("sourceTrack"), source);
        OfficialStream audioTrack = streamInfo(request.getBundle("audioTrack"), audio);
        boolean isLive = request.getBoolean("isLive", false);
        OfficialVideoTracks policy = videoPolicy(request);
        Map<String, String> options = new HashMap<>();
        options.put("user_agent", userAgent);
        options.put("referer", referer);
        if (!isLive && useNativeMetadata(sourceTrack, audioTrack)) {
            if (com.example.piliplus.BuildConfig.DEBUG)
                android.util.Log.d("PiliMedia",
                        "native DASH metadata video=" + sourceTrack.videoCodec() + " audio=-1");
            Object scheme =
                    cls("com.bilibili.ijk.media.MediaAssetScheme").getField("VOD").get(null);
            Object asset = construct("com.bilibili.ijk.media.MediaAsset$Dash", audioTrack.id,
                    initialQuality(policy, sourceTrack), videoStreams(policy, sourceTrack),
                    Collections.singletonList(dashStream(audioTrack, 1)), scheme, options, null);
            return new NativeMedia(asset, false, true);
        }
        if (policy != null)
            throw new IllegalArgumentException("Video ladder requires native metadata");
        Object asset;
        boolean hdr = false;
        if (audio != null && !audio.isEmpty()) {
            if (source.startsWith("/") != audio.startsWith("/"))
                throw new IllegalArgumentException("Mixed local/network DASH");
            if (tracks == null) {
                stage("dash_probe");
                tracks = DashSource.probePair(source,
                        sourceTrack == null ? Collections.emptyList() : sourceTrack.backups, audio,
                        audioTrack == null ? Collections.emptyList() : audioTrack.backups,
                        userAgent, referer);
            }
            DashSource video = tracks[0], sound = tracks[1];
            hdr = video.hdr;
            if (!Arrays.asList("H264", "HEVC", "AV1").contains(video.codec)
                    || !Arrays.asList("AAC", "FLAC", "AC3", "EAC3").contains(sound.codec))
                throw new IllegalArgumentException("DASH track types do not match");
            Object scheme = cls("com.bilibili.ijk.media.MediaAssetScheme")
                                    .getField(source.startsWith("/") ? "OFFLINE" : "VOD")
                                    .get(null);
            // Local or manually supplied tracks retain opaque adapter IDs when metadata is unavailable.
            int videoId = sourceTrack == null ? 80 : sourceTrack.id,
                audioId = audioTrack == null ? 30280 : audioTrack.id;
            asset = construct("com.bilibili.ijk.media.MediaAsset$Dash", audioId, videoId,
                    Collections.singletonList(dashStream(video, 0, videoId, sourceTrack)),
                    Collections.singletonList(dashStream(sound, 1, audioId, audioTrack)), scheme,
                    options, null);
        } else {
            // VOD and LIVE enable their respective original HTTP recovery hooks.
            Object scheme = cls("com.bilibili.ijk.media.MediaAssetScheme")
                                    .getField(isLive ? "LIVE"
                                                    : sourceTrack != null && !source.startsWith("/")
                                                    ? "VOD"
                                                    : "NORMAL")
                                    .get(null);
            asset = construct("com.bilibili.ijk.media.MediaAsset$Normal", source,
                    sourceTrack == null ? Collections.emptyList() : sourceTrack.backups, scheme,
                    options, null);
        }

        return new NativeMedia(asset, hdr, false);
    }
    private static boolean useNativeMetadata(OfficialStream video, OfficialStream audio) {
        return video != null && audio != null && video.videoCodec() >= 0;
    }
    static boolean canPrepareWithoutSurface(Bundle request) {
        return !request.getBoolean("isLive", false)
                && useNativeMetadata(
                        streamInfo(request.getBundle("sourceTrack"), request.getString("source")),
                        streamInfo(request.getBundle("audioTrack"), request.getString("audio")));
    }
    private Object dashStream(OfficialStream track, int mediaType) throws Exception {
        return construct("com.bilibili.ijk.media.IJKDashStream", mediaType,
                mediaType == 0 ? track.videoCodec() : -1, track.id, track.bandwidth, track.source,
                track.backups);
    }
    private Object nativeItem(Object asset, long position, Bundle request) throws Exception {
        Object render = cls("com.bilibili.ijk.player.RenderPath").getField("Direct").get(null);
        Object unit = cls("kotlin.time.DurationUnit").getField("MILLISECONDS").get(null);
        long duration = (Long) invoke(cls("kotlin.time.DurationKt"), "toDuration", position, unit);
        OfficialMediaCache.Lease cache = null;
        Object cachedItemOption = null;
        if (asset.getClass().getName().endsWith("$Dash")
                && "VOD".equals(invoke(asset, "getScheme").toString())
                && invoke(asset, "getDrm") == null) {
            try {
                ensureMediaCache();
                if (mediaCache != null) {
                    List<?> videos = (List<?>) invoke(asset, "getVideoStreamList");
                    List<?> audios = (List<?>) invoke(asset, "getAudioStreamList");
                    Set<Object> ids = new HashSet<>();
                    for (Object stream : videos)
                        ids.add(invoke(stream, "getQn"));
                    for (Object stream : audios)
                        ids.add(invoke(stream, "getQn"));
                    int count = videos.size() + audios.size();
                    if (ids.size() == count)
                        cache = acquireMediaCache(preloadKey(request, false), count,
                                context.getCacheDir().getUsableSpace());
                }
            } catch (IOException | SecurityException error) {
                android.util.Log.w(
                        "PiliMediaCache", "cache unavailable: " + error.getClass().getSimpleName());
            }
        }
        try {
            if (cache != null) {
                Object defaults = construct("com.bilibili.ijk.player.ItemOption");
                Object[] values = new Object[35];
                for (int i = 0; i < values.length; i++)
                    values[i] = invoke(defaults, "component" + (i + 1));
                values[14] = 0;
                Map<String, String> custom = new HashMap<>();
                for (Map.Entry<?, ?> entry : ((Map<?, ?>) values[34]).entrySet())
                    custom.put((String) entry.getKey(), (String) entry.getValue());
                custom.put("cache_max_capacity", Long.toString(cache.trackBytes));
                values[34] = custom;
                cachedItemOption = invoke(defaults, "copy", values);
                JSONObject encoded = new JSONObject((String) invoke(cachedItemOption, "toJson"));
                if (encoded.getInt("cache_file_close") != 0
                        || encoded.getLong("cache_max_capacity") != cache.trackBytes)
                    throw new IOException("Invalid cache options");
                Map<String, String> options = new HashMap<>();
                for (Map.Entry<?, ?> entry : ((Map<?, ?>) invoke(asset, "getOption")).entrySet())
                    options.put((String) entry.getKey(), (String) entry.getValue());
                options.put("cache_dir", cache.directory.getPath());
                asset = construct("com.bilibili.ijk.media.MediaAsset$Dash",
                        invoke(asset, "getCurAudioQn"), invoke(asset, "getCurVideoQn"),
                        invoke(asset, "getVideoStreamList"), invoke(asset, "getAudioStreamList"),
                        invoke(asset, "getScheme"), options, null);
            }
            Object descriptor = construct("com.bilibili.ijk.player.PlayerItem", asset, duration,
                    position > 0, 0, null, cache == null ? null : cachedItemOption, 0, 0, render,
                    cache == null ? 248 : 216, null);
            Object created =
                    construct("com.bilibili.ijk.player.AndroidNativePlayerItem", descriptor);
            if (cache != null) {
                itemCaches.put(created, cache);
                android.util.Log.i("PiliMediaCache", "allocated retained=" + mediaCache.retained());
            }
            return created;
        } catch (Exception | LinkageError error) {
            if (cache != null)
                try {
                    mediaCache.release(cache, false);
                } catch (IOException cleanup) {
                    error.addSuppressed(cleanup);
                }
            throw error;
        }
    }
    private void releaseItem(Object released) throws Exception {
        // Release only after the player or preloader has acknowledged losing its native ownership.
        invoke(released, "release");
        OfficialMediaCache.Lease cache = itemCaches.remove(released);
        if (cache != null) {
            try {
                mediaCache.release(cache, true);
                android.util.Log.i("PiliMediaCache", "released retained=" + mediaCache.retained());
            } catch (IOException | SecurityException error) {
                android.util.Log.w(
                        "PiliMediaCache", "cleanup deferred: " + error.getClass().getSimpleName());
            }
        }
    }
    private void scheduleMediaCachePrune() {
        worker.postDelayed(() -> {
            if (mediaCache == null)
                return;
            try {
                mediaCache.prune();
            } catch (IOException | SecurityException error) {
                android.util.Log.w("PiliMediaCache", "expiry cleanup deferred");
            }
            scheduleMediaCachePrune();
        }, 60000);
    }
    private void ensureMediaCache() throws IOException {
        if (mediaCacheAttempted)
            return;
        mediaCacheAttempted = true;
        mediaCache = new OfficialMediaCache(
                new File(context.getCacheDir(), "official-media").getCanonicalFile(),
                key -> preloadPriority(mediaCandidates.get(key)), cacheBudget);
        scheduleMediaCachePrune();
    }

    boolean preloadAvailable(Bundle request) throws Exception {
        // Acquire can detach an in-progress item; the cache still validates ownership and expiry.
        if (preloads == null) return false;
        String key = preloadKey(request);
        return preloads.peek(key, request.getBoolean("requireAccepted")) != null;
    }

    String reserveCacheTransfer(Bundle request) throws Exception {
        String key = transferKey(request);
        OfficialVideoTracks policy = videoPolicy(request);
        syncPreloadScope(request);
        ensureMediaCache();
        if (mediaCache == null)
            return null;
        OfficialMediaCache.Incoming incoming = mediaCache.reserveIncoming(
                key, (policy == null ? 1 : policy.tracks.size()) + 1,
                context.getCacheDir().getUsableSpace());
        return incoming == null ? null : incoming.directory.getPath();
    }

    private String transferKey(Bundle request) throws Exception {
        if (request.getString("cacheScope") == null || request.getBoolean("isLive")
                || !canPrepareWithoutSurface(request))
            throw new IllegalArgumentException("Cache transfer requires identified network DASH");
        String key = preloadKey(request, false);
        if (key == null)
            throw new IllegalArgumentException("Missing cache transfer identity");
        return key;
    }

    private File transferDirectory(String path) throws IOException {
        if (path == null)
            throw new IllegalArgumentException("Missing cache transfer reservation");
        File directory = new File(path);
        File cacheRoot = new File(context.getApplicationInfo().dataDir, "cache").getCanonicalFile();
        if (!directory.equals(directory.getCanonicalFile())
                || !directory.toPath().startsWith(cacheRoot.toPath()))
            throw new IOException("Cache transfer outside application cache");
        return directory;
    }

    boolean exportCacheTransfer(Bundle request, String path) throws Exception {
        return "transferred".equals(exportCacheTransferState(request, path));
    }

    String exportCacheTransferState(Bundle request, String path) throws Exception {
        String key = transferKey(request);
        File destination = transferDirectory(path);
        if (mediaCache == null)
            return "absent";
        OfficialMediaCache.Lease playing = itemCaches.get(item);
        if (playing != null && playing.directory.getName().equals(key))
            return "absent";
        for (Iterator<Bundle> values = pendingPreloads.values().iterator(); values.hasNext();)
            if (key.equals(preloadKey(values.next(), false)))
                values.remove();
        for (Iterator<PreloadProbe> values = preloadProbes.values().iterator(); values.hasNext();) {
            PreloadProbe probe = values.next();
            if (key.equals(preloadKey(probe.request, false))) {
                values.remove();
                probe.future.cancel(true);
                preloadProbeWorker.remove((Runnable) probe.future);
            }
        }
        if (preloads != null && preloads.discardMatching(media -> key.equals(media.mediaKey)))
            return "pending";
        if (!mediaCache.exportTo(key, destination))
            return "absent";
        storedPreloads.values().removeIf(key::equals);
        mediaCandidates.remove(key);
        return "transferred";
    }

    boolean finishCacheTransfer(Bundle request, String path, boolean accept) throws Exception {
        String key = transferKey(request);
        File directory = transferDirectory(path);
        return mediaCache != null && mediaCache.finishIncoming(key, directory, accept);
    }
    private OfficialMediaCache.Lease acquireMediaCache(String key, int tracks, long usableBytes)
            throws IOException {
        OfficialMediaCache.Lease lease = mediaCache.acquire(key, tracks, usableBytes);
        // A new writer can overwrite ranges that earlier prepared-position hints referred to.
        if (lease != null)
            storedPreloads.values().removeIf(lease.directory.getName()::equals);
        return lease;
    }
    private String preloadKey(Bundle request) throws Exception {
        return preloadKey(request, true);
    }
    private String preloadKey(Bundle request, boolean withPosition) throws Exception {
        String token = request.getString("preloadToken");
        if (token == null)
            return null;
        if (!token.matches("[A-Za-z0-9_-]{1,80}"))
            throw new IllegalArgumentException("Invalid preload token");
        OfficialVideoTracks policy = videoPolicy(request);
        JSONObject key = new JSONObject();
        String scope = request.getString("cacheScope");
        if (scope != null && !scope.matches("[A-Za-z0-9_-]{1,80}"))
            throw new IllegalArgumentException("Invalid cache scope");
        // Requests are transient; encoded files belong to the account and exact media identity.
        if (withPosition || scope == null)
            key.put("token", token);
        if (scope != null)
            key.put("scope", scope);
        if (withPosition)
            key.put("position", request.getLong("position", 0));
        for (String name : new String[] {"source", "audio", "userAgent", "referer"})
            key.put(name, request.getString(name, ""));
        for (String name : new String[] {"sourceTrack", "audioTrack"}) {
            Bundle info = request.getBundle(name);
            if (info == null)
                continue;
            JSONObject track = new JSONObject();
            track.put("source", info.getString("source"));
            track.put("id", info.getInt("id"));
            track.put("codecs", info.getString("codecs"));
            track.put("bandwidth", info.getInt("bandwidth"));
            track.put("backups", new org.json.JSONArray(info.getStringArrayList("backups")));
            key.put(name, track);
        }
        if (policy != null) {
            org.json.JSONArray tracks = new org.json.JSONArray();
            for (OfficialStream value : policy.tracks) {
                JSONObject track = new JSONObject();
                track.put("source", value.source);
                track.put("id", value.id);
                track.put("codecs", value.codecs);
                track.put("bandwidth", value.bandwidth);
                track.put("backups", new org.json.JSONArray(value.backups));
                tracks.put(track);
            }
            key.put("videoTracks", tracks);
            key.put("automaticVideo", policy.automatic);
            key.put("windowQuality", policy.windowMaxQuality > 0);
            if (withPosition) key.put("windowMaxQuality", policy.windowMaxQuality);
        }
        return hash(key.toString().getBytes(java.nio.charset.StandardCharsets.UTF_8));
    }
    private void preloadFailure(Exception error) {
        preloadFailure(preloader, error);
    }
    private void preloadFailure(Object owner, Exception error) {
        if (com.example.piliplus.BuildConfig.DEBUG)
            android.util.Log.w("PiliPreload", "disabled: " + error.getClass().getSimpleName());
        if (awaitingPreload != 0 && awaitingPreload == generation && awaitingPreloader == owner)
            fail(error);
    }
    private void preloadResult(Object owner, String method, Object... args) throws Exception {
        if (((Number) invoke(owner, method, args)).intValue() != 0)
            throw new IOException("Native preload command rejected");
    }
    private void ensurePreloader() throws Exception {
        if (preloads != null)
            return;
        if (preloader != null)
            throw new IOException("Preloader initialization previously failed");
        preloader = construct("com.bilibili.ijk.preload.IJKNativePreloader");
        preloads = createPreloadCache(
                preloader, preloadCapacity);
        watchPreloads();
    }
    private void watchPreloads() {
        worker.postDelayed(() -> {
            try {
                drainPreloads();
            } catch (Exception error) {
                preloadFailure(error);
            }
            if (preloads != null && !preloads.isBroken())
                watchPreloads();
        }, 1000);
    }
    private void ensureForegroundPreloader() throws Exception {
        if (foregroundPreloads != null)
            return;
        if (foregroundPreloader != null)
            throw new IOException("Metadata preloader initialization previously failed");
        // The native API has no destroy; keep one foreground queue for the process lifetime.
        foregroundPreloader = construct("com.bilibili.ijk.preload.IJKNativePreloader");
        foregroundPreloads = createPreloadCache(foregroundPreloader, 1);
    }
    private OfficialPreloadCache<NativeMedia> createPreloadCache(Object owner, int capacity)
            throws Exception {
        String add = Arrays.stream(owner.getClass().getDeclaredMethods())
                             .map(Method::getName)
                             .filter(name -> name.startsWith("addTask-"))
                             .findFirst()
                             .orElseThrow(() -> new NoSuchMethodException("addTask"));
        OfficialPreloadCache<NativeMedia> cache = new OfficialPreloadCache<>(
                new OfficialPreloadCache.Backend<NativeMedia>() {
                    public void add(long request, long task, NativeMedia media) throws Exception {
                        preloadTrace("ADD key=" + media.preloadKey + " media=" + media.mediaKey
                                + " task=" + task
                                + " foreground=" + (owner == foregroundPreloader));
                        preloadResult(owner, add, request, task, media.item, (byte) 50,
                                media.preloadTarget);
                        if (owner == preloader && player == null && !codecQueryScheduled) {
                            codecQueryScheduled = true;
                            worker.post(() -> {
                                if (player != null || preloadsPaused || !preloadsEnabled) {
                                    codecQueryScheduled = false;
                                    return;
                                }
                                try {
                                    // The official helper remembers the device codec; output routing stays per open.
                                    supportsHardwareDolby();
                                } catch (Exception | LinkageError ignored) {
                                    // Opening a source retries the normal probe and reports its own failure.
                                }
                            });
                        }
                    }
                    public void detach(long request, long task, NativeMedia media)
                            throws Exception {
                        preloadResult(owner, "detachTask", request, task, media.item);
                    }
                    public void interrupt(NativeMedia media) throws Exception {
                        Object handle = invoke(
                                media.item, "nativePtrOrNull$srcs_base_ijk_ijk_library_android");
                        if (!(handle instanceof Long))
                            throw new IllegalStateException("Missing native preload item");
                        bridge("interruptPreload", handle);
                    }
                    public void remove(long request, long task, NativeMedia media)
                            throws Exception {
                        preloadTrace("REMOVE key=" + media.preloadKey + " task=" + task);
                        preloadResult(owner, "removeTask", request, task, media.item);
                    }
                    public void release(NativeMedia media) throws Exception {
                        releaseItem(media.item);
                        if (media.preloadComplete && mediaCache != null
                                && mediaCache.contains(media.mediaKey)) {
                            preloadTrace(
                                    "STORED key=" + media.preloadKey + " media=" + media.mediaKey);
                            storedPreloads.put(media.preloadKey, media.mediaKey);
                            while (storedPreloads.size() > 128)
                                storedPreloads.remove(storedPreloads.keySet().iterator().next());
                        }
                    }
                    public void failed(Exception error) {
                        preloadFailure(owner, error);
                    }
                },
                (delay, action)
                        -> worker.postDelayed(action, delay),
                SystemClock::elapsedRealtime, capacity,
                capacity == 1 ? 30000 : OfficialMediaCache.TTL_MILLIS,
                media -> preloadPriority(media.candidate));
        Object cb = Proxy.newProxyInstance(loader,
                new Class<?>[] {cls("kotlin.jvm.functions.Function1")}, (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "toString":
                            return "PiliPlusPreloader";
                        case "hashCode":
                            return System.identityHashCode(proxy);
                        case "equals":
                            return proxy == args[0];
                        case "invoke":
                            Object event = args[0];
                            worker.post(() -> {
                                try {
                                    String type = invoke(event, "getType").toString();
                                    int error = (Integer) invoke(event, "getError");
                                    long request = (Long) invoke(event, "getRequestId"),
                                         task = (Long) invoke(event, "getTaskId");
                                    cache.event(request, task, type, error);
                                    NativeMedia ready = cache.ready(task);
                                    if (ready != null && owner == preloader)
                                        ready.preloadComplete = true;
                                    if (owner == preloader)
                                        drainPreloads();
                                    if (com.example.piliplus.BuildConfig.DEBUG
                                            || android.util.Log.isLoggable(
                                                    "PiliPreload", android.util.Log.DEBUG))
                                        android.util.Log.d("PiliPreload",
                                                type + " foreground="
                                                        + (owner == foregroundPreloader)
                                                        + " request=" + request + " task=" + task
                                                        + " error=" + error
                                                        + " retained=" + cache.size());
                                } catch (Exception error) {
                                    preloadFailure(owner, error);
                                }
                            });
                            return cls("kotlin.Unit").getField("INSTANCE").get(null);
                        default:
                            throw new UnsupportedOperationException(method.getName());
                    }
                });
        invoke(owner, "setEventCallback", cb);
        return cache;
    }
    private static void preloadTrace(String message) {
        if (com.example.piliplus.BuildConfig.DEBUG
                || android.util.Log.isLoggable("PiliPreload", android.util.Log.DEBUG))
            android.util.Log.d("PiliPreload", message);
    }
    Bundle preload(Bundle data) throws Exception {
        syncPreloadScope(data);
        String key = preloadKey(data);
        if (key == null || data.getLong("position", 0) < 0)
            throw new IllegalArgumentException("Invalid preload request");
        Bundle result = new Bundle();
        result.putString("preloadKey", key);
        result.putString("preloadState", enqueuePreload(data, key));
        return result;
    }
    private String enqueuePreload(Bundle data, String key) throws Exception {
        String source = data.getString("source"), audio = data.getString("audio");
        OfficialStream video = streamInfo(data.getBundle("sourceTrack"), source),
                       sound = streamInfo(data.getBundle("audioTrack"), audio);
        if (video == null || sound == null)
            throw new IllegalArgumentException("Preload requires two validated DASH streams");
        String ua = data.getString("userAgent", "PiliPlus"),
               referer = data.getString("referer", "https://www.bilibili.com/");
        for (String header : new String[] {ua, referer})
            if (header.length() > 4096 || header.contains("\r") || header.contains("\n"))
                throw new IllegalArgumentException("Invalid source header");
        String candidate = data.getString("preloadCandidate");
        if (candidate != null && !candidate.matches("BV[0-9A-Za-z]{10}:[1-9][0-9]{0,18}"))
            throw new IllegalArgumentException("Invalid preload candidate");
        String mediaKey = preloadKey(data, false);
        mediaCandidates.remove(mediaKey);
        mediaCandidates.put(mediaKey, candidate);
        while (mediaCandidates.size() > 256)
            mediaCandidates.remove(mediaCandidates.keySet().iterator().next());
        if (preloads != null) warmUp();
        preloadsEnabled = true;
        preloadPermitUntil = SystemClock.elapsedRealtime() + 15000;
        preloadTrace("SUBMIT key=" + key + " token=" + data.getString("preloadToken")
                + " position=" + data.getLong("position", 0));
        for (Iterator<Map.Entry<String, Bundle>> entries = pendingPreloads.entrySet().iterator();
                entries.hasNext();) {
            if (mediaKey.equals(preloadKey(entries.next().getValue(), false)))
                entries.remove();
        }
        if (preloads != null && preloads.retain(key)) {
            preloadTrace("RETAIN key=" + key + " ready=" + preloads.ready(key));
            return preloads.ready(key) ? "ready" : "queued";
        }
        String disk = storedPreloads.get(key);
        if (disk != null && mediaCache != null && mediaCache.contains(disk)) {
            preloadTrace("DISK key=" + key + " media=" + disk);
            return "stored";
        }
        storedPreloads.remove(key);
        if (preloads != null && preloads.isBroken())
            return "unavailable";
        if (preloadProbes.containsKey(key))
            return "queued";
        Bundle request = new Bundle(data);
        request.putLong("preloadQueuedAt", SystemClock.elapsedRealtime());
        if (pendingPreloads.size() >= 128)
            pendingPreloads.remove(pendingPreloads.keySet().iterator().next());
        pendingPreloads.put(key, request);
        drainPreloads();
        return "queued";
    }
    private int preloadPriority(String candidate) {
        int rank = preloadPriorities.getOrDefault(candidate, Integer.MAX_VALUE);
        return rank < preloadPriorityCount ? rank : rank == Integer.MAX_VALUE ? rank : 100 + rank;
    }
    void enablePreloads(boolean enabled) throws Exception {
        enablePreloads(enabled, Collections.emptyList(), 6);
    }
    void enablePreloads(boolean enabled, List<String> candidates, int priorityCount)
            throws Exception {
        if (candidates == null || candidates.size() > 64 || priorityCount < 0 || priorityCount > 64)
            throw new IllegalArgumentException("Invalid preload window");
        Map<String, Integer> ordered = new HashMap<>();
        for (String candidate : candidates) {
            if (candidate == null || !candidate.matches("BV[0-9A-Za-z]{10}:[1-9][0-9]{0,18}"))
                throw new IllegalArgumentException("Invalid preload candidate");
            ordered.putIfAbsent(candidate, ordered.size());
        }
        preloadPriorities.clear();
        preloadPriorities.putAll(ordered);
        preloadPriorityCount = Math.min(priorityCount, ordered.size());
        preloadTrace("PRIORITY count=" + preloadPriorityCount + " candidates=" + candidates);
        preloadTrace("CONTROL enabled=" + enabled + " waiting=" + pendingPreloads.size());
        preloadsEnabled = enabled;
        preloadPermitUntil = enabled ? SystemClock.elapsedRealtime() + 15000 : 0;
        // A page update supplies a newly ordered window; retain native data, replace waiting work.
        pendingPreloads.clear();
        if (preloads != null)
            drainPreloads();
    }
    void trimPreloads() throws Exception {
        releaseWarmRenderer();
        enablePreloads(false);
        takePreloadProbe(null);
        pendingPreloads.clear();
        if (preloads != null)
            preloads.discardExcept(null);
    }
    private void syncPreloadScope(Bundle request) throws Exception {
        String scope = request.getString("preloadScope");
        if (scope == null)
            return;
        if (!scope.matches("[A-Za-z0-9_-]{1,80}"))
            throw new IllegalArgumentException("Invalid preload scope");
        if (scope.equals(preloadScope))
            return;
        if (preloadScope != null) {
            trimPreloads();
            storedPreloads.clear();
            mediaCandidates.clear();
            if (mediaCache != null)
                mediaCache.clear();
        }
        preloadScope = scope;
    }
    void preloadPlayback(boolean allowed, int parallelism, String nextKey, long turnEnd) throws Exception {
        if (parallelism < 1 || parallelism > PRELOAD_PARALLELISM)
            throw new IllegalArgumentException("Invalid shared preload concurrency");
        if (!java.util.Objects.equals(nextKey, nextListKey)) {
            nextListKey = nextKey;
            if (preloads != null)
                preloads.reservePreparation(media -> nextKey != null && nextKey.equals(media.preloadKey));
        }
        coordinatedPreloads = true;
        foregroundAllowsPreloads = allowed;
        coordinatedParallelism = parallelism;
        preloadTurnEnd = turnEnd;
        drainPreloads();
    }
    private boolean mayPreload() {
        android.net.ConnectivityManager network =
                context.getSystemService(android.net.ConnectivityManager.class);
        android.net.NetworkCapabilities capabilities =
                network.getNetworkCapabilities(network.getActiveNetwork());
        return preloadsEnabled && SystemClock.elapsedRealtime() < preloadPermitUntil
                && capabilities != null
                && capabilities.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI)
                && (coordinatedPreloads ? foregroundAllowsPreloads
                        : player == null || (prepared && !playbackBuffering && playbackBuffered >= 5000));
    }
    private void drainPreloads() throws Exception {
        if (preloads == null) {
            // A cold worker may accept a queued request while foreground playback owns the budget.
            if (pendingPreloads.isEmpty() || (coordinatedPreloads && !foregroundAllowsPreloads)
                    || !preloadsEnabled || SystemClock.elapsedRealtime() >= preloadPermitUntil)
                return;
            warmUp();
            ensurePreloader();
        }
        if (preloads.isBroken())
            return;
        boolean allowed = mayPreload();
        if (preloadsPaused == allowed) {
            preloadTrace("GATE allowed=" + allowed + " player=" + (player != null)
                    + " prepared=" + prepared + " buffering=" + playbackBuffering
                    + " buffered=" + playbackBuffered + " pending=" + pendingPreloads.size());
            preloadResult(preloader, allowed ? "resumeAllTask" : "pauseAllTask");
            preloadsPaused = !allowed;
        }
        if (!allowed)
            return;
        while (!pendingPreloads.isEmpty()) {
            String key = pendingPreloads.keySet().iterator().next();
            Bundle request = pendingPreloads.get(key);
            if (SystemClock.elapsedRealtime() - request.getLong("preloadQueuedAt") >= 30000
                    || preloads.retain(key)) {
                preloadTrace("DEQUEUE key=" + key + " age="
                        + (SystemClock.elapsedRealtime() - request.getLong("preloadQueuedAt")));
                pendingPreloads.remove(key);
                continue;
            }
            String mediaKey = preloadKey(request, false);
            OfficialMediaCache.Lease playingCache = itemCaches.get(item);
            if (playingCache != null && playingCache.directory.getName().equals(mediaKey)) {
                pendingPreloads.remove(key);
                continue;
            }
            // Different resume points share one disk writer; replace the old task after its ACK.
            if (mediaKey != null
                    && preloads.discardMatching(media -> mediaKey.equals(media.mediaKey)))
                return;
            if (preloads.preparing() + preloadProbes.size()
                    >= (coordinatedPreloads ? coordinatedParallelism
                            : player == null ? PRELOAD_PARALLELISM : 1)) {
                if (preloads.preemptPreparation(preloadPriority(request.getString("preloadCandidate")), preloadTurnEnd)) {
                    preloadTrace("RESERVE key=" + nextListKey);
                    worker.postDelayed(() -> {
                        try { drainPreloads(); } catch (Exception error) { preloadFailure(error); }
                    }, OfficialPreloadCache.RETURN_GRACE_MS);
                }
                return;
            }
            if (preloads.size() + preloadProbes.size() >= preloads.capacity()) {
                preloads.makeRoom(preloadPriority(request.getString("preloadCandidate")));
                return;
            }
            pendingPreloads.remove(key);
            startPreload(key, request);
        }
    }
    private void identifyPreload(NativeMedia media, String key, Bundle request) throws Exception {
        media.preloadKey = key;
        media.candidate = request.getString("preloadCandidate");
        media.mediaKey = preloadKey(request, false);
    }
    private void startPreload(String key, Bundle request) throws Exception {
        String source = request.getString("source"), audio = request.getString("audio");
        OfficialStream video = streamInfo(request.getBundle("sourceTrack"), source),
                       sound = streamInfo(request.getBundle("audioTrack"), audio);
        String ua = request.getString("userAgent", "PiliPlus"),
               referer = request.getString("referer", "https://www.bilibili.com/");
        if (useNativeMetadata(video, sound)) {
            NativeMedia media = media(request, null);
            media.item = nativeItem(media.asset, request.getLong("position", 0), request);
            identifyPreload(media, key, request);
            preloads.add(key, media);
            return;
        }
        PreloadProbe probe = new PreloadProbe(preloadEpoch);
        probe.request = request;
        preloadProbes.put(key, probe);
        if (com.example.piliplus.BuildConfig.DEBUG)
            android.util.Log.d("PiliPreload", "probe queued");
        try {
            probe.future = preloadProbeWorker.submit(() -> {
                try {
                    // Formal playback may take over this task using the exact preload identity.
                    DashSource[] tracks = DashSource.probePair(
                            source, video.backups, audio, sound.backups, ua, referer);
                    worker.post(() -> {
                        if (preloadProbes.get(key) != probe)
                            return;
                        preloadProbes.remove(key);
                        if (probe.epoch != preloadEpoch || preloads.isBroken())
                            return;
                        try {
                            if (!mayPreload()) {
                                pendingPreloads.put(key, request);
                                return;
                            }
                            NativeMedia media = media(request, tracks);
                            media.item = nativeItem(
                                    media.asset, request.getLong("position", 0), request);
                            identifyPreload(media, key, request);
                            preloads.add(key, media);
                            drainPreloads();
                        } catch (Exception error) {
                            preloadFailure(error);
                        }
                    });
                    return tracks;
                } catch (Exception error) {
                    worker.post(() -> {
                        if (preloadProbes.get(key) == probe) {
                            preloadProbes.remove(key);
                            if (com.example.piliplus.BuildConfig.DEBUG)
                                android.util.Log.d("PiliPreload",
                                        "probe skipped: " + error.getClass().getSimpleName());
                            try {
                                drainPreloads();
                            } catch (Exception failure) {
                                preloadFailure(failure);
                            }
                        }
                    });
                    throw error;
                }
            });
        } catch (RejectedExecutionException full) {
            preloadProbes.remove(key);
        }
    }
    private PreloadProbe takePreloadProbe(String key) {
        ++preloadEpoch;
        PreloadProbe selected = preloadProbes.remove(key);
        for (Map.Entry<String, PreloadProbe> entry : preloadProbes.entrySet()) {
            PreloadProbe probe = entry.getValue();
            pendingPreloads.put(entry.getKey(), probe.request);
            probe.future.cancel(true);
            preloadProbeWorker.remove((Runnable) probe.future);
        }
        preloadProbes.clear();
        return selected;
    }
    void close() throws Exception {
        release(false, true);
        drainPreloads();
        // Unconfirmed native ownership is reclaimed by the existing failed-close process barrier.
        if ((preloads != null && preloads.isBroken())
                || (foregroundPreloads != null && foregroundPreloads.isBroken()))
            throw new IOException("Preload stop unconfirmed");
    }
    CompletableFuture<Void> resetMedia() throws Exception {
        if (player == null) {
            close();
            return CompletableFuture.completedFuture(null);
        }
        if (resettingPlayer != null) return resettingPlayer;
        cancelResourceRefresh();
        cancelInitialOutput();
        finishCapturePause(false);
        long token = ++generation;
        bindPlayerCallbacks(token);
        prepared = wantedPlaying = false;
        if (route != null) { route.stop(); route = null; }
        CompletableFuture<Void> result = resettingPlayer = new CompletableFuture<>();
        try {
            invoke(player, "pause");
            invoke(player, "stop");
        } catch (Exception | LinkageError failure) {
            finishPlayerReset(false);
        }
        worker.postDelayed(() -> {
            if (resettingPlayer == result) finishPlayerReset(false);
        }, 1500);
        return result;
    }
    private void finishPlayerReset(boolean stopped) {
        CompletableFuture<Void> reply = resettingPlayer;
        if (reply == null) return;
        resettingPlayer = null;
        Object retained = stopped ? player : null;
        if (stopped) player = null;
        try {
            close();
            if (retained != null) {
                invoke(retained, "setSurface", (Object) null);
                invoke(retained, "setPreserveLastFrame", false);
                idlePlayer = retained;
            }
            preloadTrace("PLAYER_RESET retained=" + stopped);
            reply.complete(null);
        } catch (Exception | LinkageError error) {
            if (retained != null) {
                try { invoke(retained, "release"); }
                catch (Exception | LinkageError cleanup) { error.addSuppressed(cleanup); }
            }
            reply.completeExceptionally(error);
        }
    }
    private static boolean pausedBeforeAudioOutput(android.media.AudioTrack track) {
        return track.getPlayState() == android.media.AudioTrack.PLAYSTATE_PAUSED
                && track.getPlaybackHeadPosition() == 0;
    }
    boolean park(long requestedLoad) throws Exception {
        if (parked) return requestedLoad == load;
        if (requestedLoad != load || player == null || !prepared
                || (hdrSurface == null ? externalRenderer == null : !hdrSurface.surface.isValid())
                || openRequest == null || openRequest.getBoolean("isLive")
                || openRequest.getBoolean("audioOnly") || awaitingPreload != 0
                || awaitingOutput != null || videoControlRequest != 0 || capturePending
                || resourceUpdates.get() != 0 || (startPosition > 0 && !initialSeekComplete))
            return false;
        Object observed = bridge("getAudioTrack");
        if (!(observed instanceof android.media.AudioTrack)) return false;
        android.media.AudioTrack track = (android.media.AudioTrack) observed;
        android.media.AudioTimestamp stamp = new android.media.AudioTimestamp();
        if (track.getState() != android.media.AudioTrack.STATE_INITIALIZED
                || (!track.getTimestamp(stamp) && !pausedBeforeAudioOutput(track))) return false;
        play(false);
        cancelResourceRefresh();
        ++generation;
        bindPlayerCallbacks(generation);
        if (route != null) {
            route.stop();
            route = null;
        }
        surface(null);
        outputWindow(new Bundle());
        retention = new OfficialRetainedPlayback();
        retainedAudio = track;
        parked = true;
        retainedState();
        return true;
    }

    Bundle retainedState() throws Exception {
        Bundle state = new Bundle();
        state.putLong("load", load);
        state.putBoolean("parked", parked && player != null && prepared);
        if (!state.getBoolean("parked")) return state;
        if (bridge("getAudioTrack") != retainedAudio
                || retainedAudio.getState() != android.media.AudioTrack.STATE_INITIALIZED) {
            retention.observe(SystemClock.elapsedRealtime(), -1, -1, -1, -1, false);
            return state;
        }
        android.media.AudioTimestamp stamp = new android.media.AudioTimestamp();
        boolean valid = retainedAudio.getTimestamp(stamp);
        boolean silent = !(Boolean) invoke(player, "isPlaying")
                && retainedAudio.getPlayState() == android.media.AudioTrack.PLAYSTATE_PAUSED;
        long position = (Long) invoke(player, "getCurrentPosition");
        boolean settled = retention.observe(SystemClock.elapsedRealtime(), position,
                Integer.toUnsignedLong(retainedAudio.getPlaybackHeadPosition()),
                valid ? stamp.framePosition : -1, retainedAudio.getAudioSessionId(), silent);
        state.putBoolean("silent", silent);
        state.putBoolean("settled", settled);
        state.putLong("position", position);
        return state;
    }

    private String retentionKey(Bundle request) throws Exception {
        String mediaKey = preloadKey(request, false);
        if (mediaKey == null || request.getString("cacheScope") == null) return null;
        JSONObject key = new JSONObject();
        key.put("media", mediaKey);
        for (String name : new String[] {"preloadScope", "hardware", "audioOnly", "isLive",
                     "endpoint", "virtualizer", "loudnessMode"})
            key.put(name, request.get(name));
        double[] values = request.getDoubleArray("loudnessValues");
        if (values != null) key.put("loudnessValues", new org.json.JSONArray(values));
        Bundle scenes = request.getBundle("loudnessScenes");
        if (scenes != null) {
            JSONObject sorted = new JSONObject();
            for (String name : new TreeSet<>(scenes.keySet())) sorted.put(name, scenes.getString(name));
            key.put("loudnessScenes", sorted);
        }
        return key.toString();
    }

    boolean restoreRetained(Bundle request, Surface surface) throws Exception {
        if (!parked || !retainedState().getBoolean("settled")) return false;
        String key = retentionKey(request);
        if (key == null || !key.equals(retentionKey(openRequest))
                || request.getLong("position", -1) != retention.position()
                || request.getBoolean("automaticVideo") != automaticVideoActive
                || (!automaticVideoActive && actualVideoQuality > 0
                        && (request.getBundle("sourceTrack") == null
                            || request.getBundle("sourceTrack").getInt("id") != actualVideoQuality)))
            return false;
        float rate = request.getFloat("speed", 1), gain = request.getFloat("volume", 1);
        if (!Float.isFinite(rate) || rate < .25f || rate > 4 || !Float.isFinite(gain)
                || gain < 0 || gain > 1) throw new IllegalArgumentException("Invalid playback controls");
        android.media.AudioTimestamp stamp = new android.media.AudioTimestamp();
        if (!retainedAudio.getTimestamp(stamp) && !pausedBeforeAudioOutput(retainedAudio)) return false;
        cancelInitialOutput();
        long token = ++generation;
        load = request.getLong("load", 1);
        openRequest = new Bundle(request);
        if (videoPolicy != null) {
            videoPolicy = videoPolicy.growWindowRange(request.getInt("windowMaxQuality"));
            openRequest.putInt("windowMaxQuality", videoPolicy.windowMaxQuality);
            if (automaticVideoActive)
                invoke(item, "updateDashAutoQnRange", videoPolicy.rangeMin(), videoPolicy.rangeMax());
        }
        parked = false;
        retainedResume = true;
        startPosition = initialOutputPosition = retention.position();
        initialSeekComplete = true;
        pendingFirstVideoFrame = false;
        firstVideoFrameDelivered = initialOutputReady = false;
        resourceUpdates = new AtomicInteger();
        resourceRefresh.open();
        bindPlayerCallbacks(token);
        bindResourceUpdates(item, token);
        route = new OfficialAudioRoute(context, worker, request.getInt("endpoint", 0),
                () -> run(token, this::applyRoute));
        route.start();
        applyRoute();
        speed(rate);
        volume(gain);
        applyDisplayTransform();
        surface(surface);
        updateDisplaySize();
        emitQuality();
        describeRoute("route_selected");
        Bundle ready = new Bundle();
        ready.putString("event", "retained_prepared");
        ready.putInt("windowMaxQuality", videoPolicy == null ? 0 : videoPolicy.windowMaxQuality);
        ready.putLong("position", startPosition);
        ready.putLong("target", request.getLong("position"));
        ready.putLong("duration", (Long) invoke(player, "getDuration"));
        emit(ready);
        heartbeat(token);
        if (request.getBoolean("play")) play(true);
        return true;
    }
    private void bindResourceUpdates(Object target, long token) throws Exception {
        invoke(target, "setResourceUpdateListener",
                resourceListener(token, new Bundle(openRequest), resourceUpdates));
    }
    private void useItem(Object next, long token) throws Exception {
        videoPolicy = videoPolicy(openRequest);
        item = next;
        awaitingPreload = 0;
        awaitingPreloader = null;
        AtomicInteger updates = resourceUpdates;
        bindResourceUpdates(item, token);
        bridge("deferInitialPreview", startPosition > 0);
        if (!Boolean.TRUE.equals(invoke(player, "switchItem", item)))
            throw new IOException("switchItem rejected");
        OfficialMediaCache.Lease cache = itemCaches.get(item);
        if (cache != null)
            mediaCache.markPlayed(cache);
        route.start();
        describeRoute("route_selected");
        worker.postDelayed(() -> run(token, () -> {
            if (prepared)
                return;
            if (updates.get() > 0)
                failResource();
            else {
                release();
                throw new IOException("Preparation timeout");
            }
        }), 20000);
    }

    private void bindPlayerCallbacks(long token) throws Exception {
        for (Object[] binding : new Object[][] {{"setOnPreparedCallback", 1, "prepared"},
                     {"setOnStateChangedCallback", 3, "state"},
                     {"setOnFirstFrameRenderedCallback", 1, "first_frame"},
                     {"setOnCompletionCallback", 1, "completed"},
                     {"setOnErrorCallback", 2, "error"},
                     {"setOnSeekCompleteCallback", 5, "seek_complete"},
                     {"setOnBufferingUpdateCallback", 2, "buffering"},
                     {"setOnVideoSizeChangedCallback", 3, "video_size"},
                     {"setOnQnUpdateCallback", 4, "quality"},
                     {"setOnStreamSwitchStateChangedCallback", 6, "video_control"}})
            invoke(player, (String) binding[0],
                    callback((Integer) binding[1], (String) binding[2], token));
    }

    private boolean supportsHardwareDolby() throws Exception {
        return (Boolean) invoke(cls("tv.danmaku.ijk.media.player.IjkCodecHelper"),
                "isEac3MediaCodecSupport");
    }
    void open(Bundle request, Surface surface) throws Exception {
        syncPreloadScope(request);
        stage("validate");
        String source = request.getString("source"), audio = request.getString("audio");
        if (source == null
                || (!source.startsWith("/") && !source.startsWith("https://")
                        && !source.startsWith("http://")))
            throw new IllegalArgumentException("Unsupported source");
        OfficialStream sourceTrack = streamInfo(request.getBundle("sourceTrack"), source);
        OfficialStream audioTrack = streamInfo(request.getBundle("audioTrack"), audio);
        String userAgent = request.getString("userAgent", "PiliPlus"),
               referer = request.getString("referer", "https://www.bilibili.com/");
        for (String header : new String[] {userAgent, referer})
            if (header.length() > 4096 || header.contains("\r") || header.contains("\n"))
                throw new IllegalArgumentException("Invalid source header");
        float rate = request.getFloat("speed", 1), gain = request.getFloat("volume", 1);
        long position = request.getLong("position", 0);
        boolean isLive = request.getBoolean("isLive", false);
        if (isLive && (source.startsWith("/") || audio != null || position != 0))
            throw new IllegalArgumentException("Live source cannot be split or seeked");
        int endpoint = request.getInt("endpoint", 0),
            virtualizer = request.getInt("virtualizer", 1);
        if (!Float.isFinite(rate) || rate < .25f || rate > 4 || !Float.isFinite(gain) || gain < 0
                || gain > 1 || position < 0 || endpoint < 0 || endpoint > 2 || virtualizer < 0
                || virtualizer > 1)
            throw new IllegalArgumentException("Invalid playback controls");
        String cacheKey = preloadKey(request);
        PreloadProbe pendingProbe = takePreloadProbe(cacheKey);
        Object reusable = idlePlayer;
        idlePlayer = null;
        try {
            release(request.getBoolean("preserveOutput"), true);
            load = request.getLong("load", 1);
            stage("runtime");
            initialize();
            long token = ++generation;
            speed = rate;
            volume = gain;
            startPosition = position;
            playbackBuffered = 0;
            playbackBuffering = false;
            wantedPlaying = request.getBoolean("play", false);
            openRequest = new Bundle(request);
            resourceUpdates = new AtomicInteger();
            resourceRefresh.open();
            outputSurface = surface;
            loudnessMode = request.getString("loudnessMode", "off");
            Bundle sceneBundle = request.getBundle("loudnessScenes");
            Map<String, String> scenes = null;
            if (sceneBundle != null) {
                scenes = new HashMap<>();
                for (String key : sceneBundle.keySet())
                    scenes.put(key, sceneBundle.getString(key));
            }
            loudness = OfficialLoudness.resolve(
                    loudnessMode, request.getDoubleArray("loudnessValues"), scenes);
            try {
                stage("audio_route");
                route = new OfficialAudioRoute(
                        context, worker, endpoint, () -> run(token, this::applyRoute));
                appliedEndpoint = route.endpoint();
                stage("graph_adapter");
                bridge("startGraphAdapter", !loudness.filter.isEmpty(), loudness.appInGainDb,
                        (com.example.piliplus.BuildConfig.DEBUG
                                && request.getBoolean("clockDiagnostics", false))
                                || android.util.Log.isLoggable("PiliClockTrace", android.util.Log.DEBUG),
                        com.example.piliplus.BuildConfig.DEBUG
                                && request.getBoolean("startupPrefill", false),
                        com.example.piliplus.BuildConfig.DEBUG
                                && request.getBoolean("videoTrace", false));
                graphActive = true;

                stage("dsp_route");
                boolean hardwareDolby = supportsHardwareDolby();
                bridge("startDspRoute", appliedEndpoint, virtualizer, hardwareDolby);
                dspActive = true;
                stage("player_create");
                player = reusable != null ? reusable : construct("com.bilibili.ijk.player.IJKMediaPlayer");
                if (reusable != null) preloadTrace("PLAYER_REUSE load=" + load);
                reusable = null;
                bindPlayerCallbacks(token);
                boolean audioOnly = request.getBoolean("audioOnly", false);
                invoke(player, "setAudioOnly", audioOnly);
                invoke(player, "setVolume", volume);
                speed(speed);
                drainPreloads();
                NativeMedia cached = preloads == null ? null : preloads.peek(cacheKey);
                preloadTrace("OPEN key=" + cacheKey + " media=" + preloadKey(request, false)
                        + " token=" + request.getString("preloadToken") + " position=" + position
                        + " retained=" + (cached != null) + " probe=" + (pendingProbe != null));
                DashSource[] tracks = null;
                if (cached == null && pendingProbe != null) {
                    stage("dash_probe");
                    tracks = pendingProbe.await();
                    if (com.example.piliplus.BuildConfig.DEBUG)
                        android.util.Log.d("PiliPreload",
                                tracks == null ? "probe takeover missed" : "probe takeover reused");
                }
                NativeMedia media = cached == null ? media(request, tracks) : cached;
                awaitingMediaInfo = media.nativeMetadata;
                stage("prepare");
                if (media.nativeMetadata) {
                    awaitingPreload = token;
                    String key = cacheKey == null ? "foreground-" + token : cacheKey;
                    prepareNativeMedia(key, media, cached != null, token, request,
                            SystemClock.elapsedRealtime() + 20000);
                    return;
                }
                configureOutput(media.hdr);
                if (cached != null) {
                    awaitingPreload = token;
                    awaitingPreloader = preloader;
                    boolean taken =
                            preloads.take(cacheKey, ready -> consumePreload(ready, token, request));
                    if (taken)
                        return;
                    awaitingPreload = 0;
                    awaitingPreloader = null;
                }
                useNewItem(media, token, request, SystemClock.elapsedRealtime() + 20000);
            } catch (Exception | LinkageError error) {
                try {
                    release();
                } catch (Exception | LinkageError cleanup) {
                    error.addSuppressed(cleanup);
                }
                throw error;
            }
        } finally {
            if (pendingProbe != null) {
                pendingProbe.future.cancel(true);
                preloadProbeWorker.remove((Runnable) pendingProbe.future);
            }
            if (reusable != null) invoke(reusable, "release");
        }
    }
    private boolean retireOtherPosition(Bundle request) throws Exception {
        String mediaKey = preloadKey(request, false);
        return mediaKey != null && preloads != null
                && preloads.discardMatching(media -> mediaKey.equals(media.mediaKey));
    }
    private void useNewItem(NativeMedia media, long token, Bundle request, long deadline)
            throws Exception {
        if (token != generation || player == null)
            return;
        if (SystemClock.elapsedRealtime() >= deadline)
            throw new IOException("Media cache ownership timeout");
        if (retireOtherPosition(request)) {
            worker.postDelayed(
                    () -> run(token, () -> useNewItem(media, token, request, deadline)), 20);
            return;
        }
        useItem(nativeItem(media.asset, request.getLong("position", 0), request), token);
    }

    private void consumePreload(NativeMedia media, long token, Bundle request) {
        media.preloadComplete = false;
        storedPreloads.remove(media.preloadKey);
        if (token != generation || player == null) {
            try {
                releaseItem(media.item);
            } catch (Exception error) {
                preloadFailure(error);
            }
            return;
        }
        run(token, () -> {
            item = media.item;
            // Media preparation is independent of Flutter's window; decoder startup is not.
            if (!request.getBoolean("audioOnly", false)
                    && (outputSurface == null || !outputSurface.isValid())) {
                awaitingOutput = media;
                stage("wait_output");
                return;
            }
            if (media.nativeMetadata) {
                Object handle = invoke(item, "nativePtrOrNull$srcs_base_ijk_ijk_library_android");
                if (!(handle instanceof Long))
                    throw new IOException("Missing prepared media handle");
                int kind = (Integer) bridge("classifyHdr", handle);
                if (kind == -1 && media.preloadTarget > 1) {
                    // A not-yet-opened preload may detach before it has metadata; prepare the same item once.
                    String key = preloadKey(request);
                    if (key == null)
                        key = "foreground-" + token;
                    stage("prepare_metadata");
                    prepareNativeMedia(key, media, false, token, request,
                            SystemClock.elapsedRealtime() + 20000);
                    return;
                }
                if (kind < 0 || kind > 3)
                    throw new IOException("Unknown prepared HDR metadata");
                configureOutput(kind != 0);
                awaitingMediaInfo = false;
                if (com.example.piliplus.BuildConfig.DEBUG)
                    android.util.Log.d("PiliMedia", "detached HDR type=" + kind);
            }
            useItem(item, token);
            if (com.example.piliplus.BuildConfig.DEBUG)
                android.util.Log.d("PiliPreload", "consumed same native item");
        });
    }
    private void prepareNativeMedia(String key, NativeMedia media, boolean cached, long token,
            Bundle request, long deadline) throws Exception {
        if (token != generation || player == null)
            return;
        if (!cached)
            ensureForegroundPreloader();
        OfficialPreloadCache<NativeMedia> queue = cached ? preloads : foregroundPreloads;
        awaitingPreloader = cached ? preloader : foregroundPreloader;
        if (queue.isBroken())
            throw new IOException("Native metadata preloader unavailable");
        if (SystemClock.elapsedRealtime() >= deadline)
            throw new IOException("Native metadata preparation timeout");
        if (!cached) {
            // A cancelled foreground item still owns its one slot until the exact native acknowledgement.
            if (queue.size() >= 1 || (media.item == null && retireOtherPosition(request))) {
                worker.postDelayed(()
                                           -> run(token,
                                                   ()
                                                           -> prepareNativeMedia(key, media, false,
                                                                   token, request, deadline)),
                        20);
                return;
            }
            if (media.item == null)
                media.item = nativeItem(media.asset, request.getLong("position", 0), request);
            // Metadata preparation can hit expired URLs before the item reaches the player.
            bindResourceUpdates(media.item, token);
            media.preloadTarget = 1;
            if (item == media.item)
                item = null;
            if (!queue.add(key, media))
                throw new IOException("Native metadata preload rejected");
            android.util.Log.i("PiliPreload",
                    "metadata foreground queued; background="
                            + (preloads == null ? 0 : preloads.size()));
        }
        // Like the official Acquire path, take an existing task without waiting for its buffer target.
        boolean taken = cached
                ? queue.take(key, ready -> consumePreload(ready, token, request))
                : queue.takeReady(key, ready -> consumePreload(ready, token, request));
        if (!taken)
            throw new IOException("Native metadata handoff unavailable");
    }
    private boolean rendererPaused(Object renderer, long token, Surface surface, int window) {
        if (!wantedPlaying) return true;
        if (firstTextureGeneration == token) {
            // 9.14 queries pause before discarding a texture whose size has not been published.
            // The worker owns the input callback, so its next turn sees the published state.
            worker.post(() -> {
                if (firstTextureGeneration != token || generation != token || renderer != externalRenderer
                        || window != outputWindowGeneration || surface != outputSurface
                        || !surface.isValid() || !wantedPlaying) return;
                try {
                    Field ready = renderer.getClass().getDeclaredField("mVideoSizeSyncState");
                    ready.setAccessible(true);
                    if (ready.getInt(renderer) != 1) return;
                    firstTextureGeneration = -1;
                    invoke(renderer, "refreshWindowNow");
                    preloadTrace("FIRST_TEXTURE_REDRAW");
                } catch (Exception unavailable) {
                    firstTextureGeneration = -1;
                    preloadTrace("FIRST_TEXTURE_REDRAW_UNAVAILABLE");
                }
            });
        }
        return false;
    }
    private void configureOutput(boolean hdr) throws Exception {
        Bundle request = openRequest;
        Surface surface = outputSurface;
        boolean audioOnly = request.getBoolean("audioOnly", false);
        boolean directHdr = hdr && Build.VERSION.SDK_INT >= 33;
        if (!audioOnly && surface != null && !directHdr) {
            if (externalRenderer == null) {
                externalRenderer = takeExternalRenderer();
                invoke(externalRenderer, "setDisableSurfaceAlign", true);
                Object render = externalOutput =
                        construct("tv.danmaku.ijk.media.player.render.output.IJKPlayerExternalRender");
                invoke(externalRenderer, "setRenderCallback", OfficialRenderCallback.wrap(loader, render));
                // Preserve the source ratio while Flutter is still laying out its new window.
                invoke(render, "aspectRatio", request.getBoolean("preserveAspect", true) ? 1 : 2);
                Object renderer = externalRenderer;
                long token = generation;
                int window = outputWindowGeneration;
                firstTextureGeneration = startPosition == 0 && !hdr && !request.getBoolean("preserveOutput")
                        ? token : -1;
                Object pauseCallback = Proxy.newProxyInstance(loader,
                        new Class<?>[] {cls(
                                "tv.danmaku.ijk.media.player.render.IjkExternalRenderThread$GetPlayerPauseStateCallback")},
                        (proxy, method, args) -> {
                            switch (method.getName()) {
                                case "toString":
                                    return "PiliPlusPlayerPauseState";
                                case "hashCode":
                                    return System.identityHashCode(proxy);
                                case "equals":
                                    return proxy == args[0];
                                case "isPlayerPause":
                                    return rendererPaused(renderer, token, surface, window);
                                default:
                                    throw new UnsupportedOperationException(method.getName());
                            }
                        });
                invoke(externalRenderer, "setPlayerPauseStateCallback", pauseCallback);
            }
            // A new renderer refreshes zero-sized input to black before its first decoded frame.
            invoke(externalOutput, "setOnFirstFrameListener", (Object) null);
            invoke(externalRenderer, "resetFirstFrame");
            invoke(externalRenderer, "resetHasCallFirstFrame");
            invoke(externalRenderer, "setDisableFlashBlack", request.getBoolean("preserveOutput"));
            invoke(externalRenderer, "setAspectRatio", 1, 1);
            watchInitialOutput();
            if (!Boolean.TRUE.equals(invoke(externalRenderer, "isInit"))
                    && !Boolean.TRUE.equals(invoke(externalRenderer, "createWindowSurface", surface)))
                throw new IOException("Official output window failed");
            mirror(request);
            Surface decoderSurface = (Surface) invoke(externalRenderer, "getAmcSurface");
            if (decoderSurface == null || !decoderSurface.isValid())
                throw new IOException("Official input surface invalid");
            invoke(player, "setSurface", decoderSurface);
        }
        if (!audioOnly && directHdr) {
            hdrSurface = retainedHdrSurface != null ? retainedHdrSurface : new OfficialHdrSurface();
            retainedHdrSurface = null;
            updateHdrSurface();
            invoke(player, "setSurface", hdrSurface.surface);
        }
        if (externalRenderer != null && !directHdr && displayWidth > 0 && displayHeight > 0)
            invoke(externalRenderer, "setVideoSize", displayWidth, displayHeight);
        if (width > 0 && height > 0 && surface != null)
            invoke(player, "setSurfaceSize", width, height);
        Bundle display = new Bundle();
        display.putString("event", "display_path");
        display.putBoolean("directHdr", !audioOnly && directHdr);
        emit(display);
    }
    private static OfficialStream streamInfo(Bundle info, String source) {
        return info == null
                ? null
                : new OfficialStream(source, info.get("source"), info.get("id"),
                          info.get("bandwidth"), info.get("backups"), info.get("codecs"));
    }
    void cancelResourceRefresh() {
        resourceRefresh.cancel();
    }
    boolean resourceUpdate(Bundle data) {
        return data.getLong("load", -1) == load
                && resourceRefresh.complete(data.getLong("requestId", -1), data);
    }
    private void failResource() throws Exception {
        release();
        Bundle event = new Bundle();
        event.putString("event", "resource_error");
        event.putString("error", "resource_unavailable");
        emit(event);
    }
    private Object resourceListener(long token, Bundle original, AtomicInteger resourceUpdates)
            throws Exception {
        return Proxy.newProxyInstance(loader,
                new Class<?>[] {cls("com.bilibili.ijk.callback.OnResourceUpdateListener")},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "toString":
                            return "PiliPlusResourceUpdate";
                        case "hashCode":
                            return System.identityHashCode(proxy);
                        case "equals":
                            return proxy == args[0];
                        case "onUpdate":
                            break;
                        default:
                            throw new UnsupportedOperationException(method.getName());
                    }
                    if (token != generation || !resourceRefresh.isOpen())
                        return null;
                    // Keep failures pending until the worker terminates this generation.
                    resourceUpdates.incrementAndGet();
                    try {
                        Bundle next = resourceRefresh.await(
                                20000, id -> worker.post(() -> run(token, () -> {
                                    Bundle event = new Bundle();
                                    event.putString("event", "resource_refresh");
                                    event.putLong("requestId", id);
                                    emit(event);
                                })));
                        if (token != generation || !resourceRefresh.isOpen())
                            return null;
                        if (next == null || !next.getBoolean("available"))
                            throw new IOException("Resource refresh unavailable");
                        Object old = invoke(args[0], "getCurrentAsset");
                        Object replacement = updatedAsset(old, original, next);
                        if (token != generation || !resourceRefresh.isOpen())
                            return null;
                        worker.post(() -> run(token, () -> {
                            resourceUpdates.decrementAndGet();
                            for (String key : new String[] {"source", "audio"})
                                openRequest.putString(key, next.getString(key));
                            for (String key : new String[] {"sourceTrack", "audioTrack"})
                                openRequest.putBundle(key, next.getBundle(key));
                            openRequest.putParcelableArrayList(
                                    "videoTracks", next.getParcelableArrayList("videoTracks"));
                            openRequest.putBoolean(
                                    "automaticVideo", next.getBoolean("automaticVideo"));
                            openRequest.putInt("windowMaxQuality", Math.max(
                                    openRequest.getInt("windowMaxQuality"), next.getInt("windowMaxQuality")));
                            videoPolicy = videoPolicy(openRequest);
                            if (original.getBoolean("isLive", false)) {
                                // A restarted live encoder may reset PTS; old queues then repeatedly starve video.
                                Bundle reopen = new Bundle(openRequest);
                                reopen.putLong("position", 0);
                                reopen.putBoolean("play", wantedPlaying);
                                reopen.putFloat("speed", speed);
                                reopen.putFloat("volume", volume);
                                open(reopen, outputSurface);
                            }
                            Bundle event = new Bundle();
                            event.putString("event", "resource_updated");
                            event.putLong("requestId", next.getLong("requestId"));
                            emit(event);
                        }));
                        return original.getBoolean("isLive", false) ? null : replacement;
                    } catch (Exception error) {
                        worker.post(() -> run(token, () -> {
                            // Returning null alone tells the original DASH director to retry the old URLs.
                            failResource();
                        }));
                        return null;
                    }
                });
    }
    private Object updatedAsset(Object old, Bundle original, Bundle next) throws Exception {
        OfficialStream source = streamInfo(next.getBundle("sourceTrack"), next.getString("source"));
        OfficialStream before =
                streamInfo(original.getBundle("sourceTrack"), original.getString("source"));
        if (source == null || before == null)
            throw new IOException("Refresh missing source track");
        OfficialVideoTracks policy = videoPolicy(original), replacement = videoPolicy(next);
        if (policy != null)
            policy.validateRefresh(replacement);
        else if (replacement != null || source.id != before.id)
            throw new IOException("Refresh changed single source policy");
        Object scheme = invoke(old, "getScheme"), options = invoke(old, "getOption");
        if (original.getBoolean("isLive", false)) {
            if (!old.getClass().getName().endsWith("$Normal") || !"LIVE".equals(scheme.toString())
                    || next.getString("audio") != null)
                throw new IOException("Refresh changed live source kind");
            // Continuous FLV/HLS has no finite MP4 index to probe before reconnecting.
            return construct("com.bilibili.ijk.media.MediaAsset$Normal", source.source,
                    source.backups, scheme, options, null);
        }
        String ua = original.getString("userAgent", "PiliPlus"),
               referer = original.getString("referer", "https://www.bilibili.com/");
        if (old.getClass().getName().endsWith("$Dash")) {
            OfficialStream audio =
                    streamInfo(next.getBundle("audioTrack"), next.getString("audio"));
            OfficialStream prior =
                    streamInfo(original.getBundle("audioTrack"), original.getString("audio"));
            if (audio == null || prior == null || audio.id != prior.id)
                throw new IOException("Refresh changed audio track");
            if (useNativeMetadata(before, prior) && useNativeMetadata(source, audio)) {
                Object oldVideo = ((List<?>) invoke(old, "getVideoStreamList")).get(0),
                       oldAudio = ((List<?>) invoke(old, "getAudioStreamList")).get(0);
                if (!invoke(oldVideo, "getCodecId").equals(source.videoCodec())
                        || !invoke(oldAudio, "getCodecId").equals(-1))
                    throw new IOException("Refresh changed codec");
                if (replacement != null) {
                    List<?> oldVideos = (List<?>) invoke(old, "getVideoStreamList");
                    if (oldVideos.size() != replacement.tracks.size())
                        throw new IOException("Refresh changed video ladder size");
                    for (Object candidate : oldVideos) {
                        OfficialStream value =
                                replacement.get((Integer) invoke(candidate, "getQn"));
                        if (!invoke(candidate, "getCodecId").equals(value.videoCodec()))
                            throw new IOException("Refresh changed ladder codec");
                    }
                    int current = (Integer) invoke(old, "getCurVideoQn");
                    replacement.get(current);
                    return construct("com.bilibili.ijk.media.MediaAsset$Dash", audio.id, current,
                            videoStreams(replacement, source),
                            Collections.singletonList(dashStream(audio, 1)), scheme, options, null);
                }
                return construct("com.bilibili.ijk.media.MediaAsset$Dash", audio.id, source.id,
                        Collections.singletonList(dashStream(source, 0)),
                        Collections.singletonList(dashStream(audio, 1)), scheme, options, null);
            }
            DashSource[] tracks = DashSource.probePair(
                    source.source, source.backups, audio.source, audio.backups, ua, referer);
            DashSource video = tracks[0], sound = tracks[1];
            Object oldVideo = ((List<?>) invoke(old, "getVideoStreamList")).get(0),
                   oldAudio = ((List<?>) invoke(old, "getAudioStreamList")).get(0);
            Object newVideo = dashStream(video, 0, source.id, source),
                   newAudio = dashStream(sound, 1, audio.id, audio);
            if (!invoke(oldVideo, "getCodecId").equals(invoke(newVideo, "getCodecId"))
                    || !invoke(oldAudio, "getCodecId").equals(invoke(newAudio, "getCodecId")))
                throw new IOException("Refresh changed codec");
            return construct("com.bilibili.ijk.media.MediaAsset$Dash", audio.id, source.id,
                    Collections.singletonList(newVideo), Collections.singletonList(newAudio),
                    scheme, options, null);
        }
        if (!old.getClass().getName().endsWith("$Normal") || next.getString("audio") != null)
            throw new IOException("Unsupported resource refresh");
        DashSource video = DashSource.probe(source.source, source.backups, ua, referer);
        return construct("com.bilibili.ijk.media.MediaAsset$Normal", video.url,
                source.alternativesFor(video.url), scheme, options, null);
    }
    private Object dashStream(DashSource source, int mediaType, int qn, OfficialStream track)
            throws Exception {
        Object codec = cls("com.bilibili.ijk.media.CodecID").getField(source.codec).get(null);
        return construct("com.bilibili.ijk.media.IJKDashStream", mediaType,
                (Integer) invoke(codec, "getId"), qn, track == null ? 0 : track.bandwidth,
                source.url,
                track == null ? Collections.emptyList() : track.alternativesFor(source.url));
    }
    private void applyRoute() throws Exception {
        applyEndpoint(route.endpoint());
        describeRoute("route_changed");
    }
    private void applyEndpoint(int endpoint) throws Exception {
        if (endpoint != appliedEndpoint && prepared) {
            bridge("updateDspEndpoint", endpoint);
            appliedEndpoint = endpoint;
        }
    }
    void testEndpoint(int endpoint) throws Exception {
        if (!com.example.piliplus.BuildConfig.DEBUG)
            throw new SecurityException("Debug only");
        applyEndpoint(endpoint);
    }
    private void describeRoute(String event) {
        Bundle data = new Bundle();
        data.putString("event", event);
        route.describe(data);
        emit(data);
    }
    private void describeActualOutput(Bundle data) {
        try {
            Object handle = bridge("getAudioTrack");
            if (!(handle instanceof android.media.AudioTrack))
                return;
            android.media.AudioTrack track = (android.media.AudioTrack) handle;
            if (track.getState() != android.media.AudioTrack.STATE_INITIALIZED)
                return;
            data.putInt("audioSession", track.getAudioSessionId());
            data.putInt("outputSampleRate", track.getSampleRate());
            data.putInt("outputChannels", track.getChannelCount());
            data.putInt("outputEncoding", track.getAudioFormat());
            android.media.AudioDeviceInfo device = track.getRoutedDevice();
            if (device != null) {
                data.putBoolean("actualRouteVerified", true);
                data.putInt("actualRouteType", device.getType());
                data.putInt("actualRouteId", device.getId());
            }
        } catch (Exception unavailable) { /* Output inspection must not interrupt playback. */
        }
    }

    private void heartbeat(long token) {
        worker.postDelayed(() -> run(token, () -> {
            route.refresh();
            if (token != generation)
                return;
            JSONObject graph = new JSONObject((String) bridge("getGraphState")),
                       dsp = new JSONObject((String) bridge("getDspState"));
            if (graph.getInt("errors") != 0 || graph.getInt("filter_error") != 0)
                throw new IOException("Audio adaptation failed");
            Bundle b = new Bundle();
            b.putString("event", "state");
            route.describe(b);
            b.putLong("position", (Long) invoke(player, "getCurrentPosition"));
            b.putLong("duration", (Long) invoke(player, "getDuration"));
            float coreSpeed = (Float) invoke(player, "getSpeed");
            JSONObject output = new JSONObject((String) bridge("getOutputState"));
            double engineSpeed = output.getDouble("rate");
            boolean verified = Double.isFinite(engineSpeed) && engineSpeed > 0;
            double nativeSpeed = verified ? engineSpeed : coreSpeed;
            b.putBoolean("playing", (Boolean) invoke(player, "isPlaying"));
            b.putDouble("speed",
                    speed == 2f && Math.abs(nativeSpeed - 1.99) < .00001 ? 2 : nativeSpeed);
            b.putBoolean("speedVerified", verified);
            b.putBoolean("speedPending", output.getBoolean("pending"));
            b.putInt("speedError", output.getInt("error"));
            b.putFloat("volume", volume);
            describeActualOutput(b);
            b.putInt("width", displayWidth);
            b.putInt("height", displayHeight);
            b.putInt("videoQuality", actualVideoQuality);
            b.putInt("windowMaxQuality", videoPolicy == null ? 0 : videoPolicy.windowMaxQuality);
            b.putBoolean("automaticVideo", automaticVideoActive);
            Object monitor = invoke(player, "getPlayerMonitor");
            long buffered = (Long) invoke(monitor, "getPacketQueueCacheDurationMs", 1);
            playbackBuffered = buffered;
            b.putLong("preloadBuffered", buffered);
            b.putBoolean("preloadBuffering", playbackBuffering);
            drainPreloads();
            long duration = b.getLong("duration"), position = b.getLong("position");
            b.putInt("bufferedPercent",
                    duration > 0 ? (int) Math.max(0,
                                           Math.min(100,
                                                   100.0 * (position + Math.max(0, buffered))
                                                           / duration))
                                 : 0);
            String audioCodec = graph.getString("audio_codec");
            b.putString("audioCodec", audioCodec);
            b.putBoolean("dolbyControlsApplicable",
                    audioCodec.equals("ijkac3") || audioCodec.equals("ijkeac3"));
            b.putLong("nativeDolbyEndpoint", dsp.getInt("endpoint"));
            b.putInt("appliedDolbyEndpoint", dsp.getInt("applied_endpoint"));
            b.putInt("dolbyEndpointUpdates", dsp.getInt("endpoint_updates"));
            b.putInt("sampleRate", graph.getInt("sample_rate"));
            b.putString("channelLayout", Integer.toString(graph.getInt("channels")));
            b.putString("loudnessMode", loudnessMode);
            b.putString("loudnessState",
                    graph.getBoolean("loudness_bypassed_for_codec") ? "dolby_codec_bypass"
                                                                    : loudness.reason);
            b.putString("requestedAudioFilter", loudness.filter);
            b.putDouble("requestedLoudnessGainDb", loudness.appInGainDb);
            if (Double.isFinite(loudness.target))
                b.putDouble("loudnessTarget", loudness.target);
            b.putString("nativeEngine", "audio_engine");
            b.putLong("adaptedFrames",
                    graph.getLong("filtered_frames") + graph.getLong("converted_frames"));
            emit(b);
            heartbeat(token);
        }), 250);
    }
    void surface(Surface surface) throws Exception {
        cancelInitialOutput();
        if (surface != outputSurface) firstTextureGeneration = -1;
        if (!firstVideoFrameDelivered) initialOutputReady = false;
        outputSurface = surface;
        if (parked) return;
        if (awaitingOutput != null && surface != null && surface.isValid()) {
            NativeMedia ready = awaitingOutput;
            awaitingOutput = null;
            consumePreload(ready, generation, openRequest);
            return;
        }
        if (awaitingMediaInfo)
            return;
        if (prepared && player != null && externalRenderer == null && hdrSurface == null
                && surface != null && !openRequest.getBoolean("audioOnly", false)) {
            configureOutput(false);
            return;
        }
        if (hdrSurface != null) {
            updateHdrSurface();
            if (retainedResume && wantedPlaying && surface != null && surface.isValid()) {
                wantedPlaying = false;
                play(true);
            }
            return;
        }
        if (externalRenderer != null) {
            if (surface == null)
                invoke(externalRenderer, "releaseWindowSurface");
            else {
                if (firstVideoFrameDelivered || (retainedResume && !wantedPlaying))
                    watchResumedOutput(surface);
                else
                    watchInitialOutput();
                if (!Boolean.TRUE.equals(invoke(externalRenderer, "createWindowSurface", surface)))
                    throw new IOException("Official output replacement failed");
                if (retainedResume && wantedPlaying) {
                    wantedPlaying = false;
                    play(true);
                }
            }
        } else if (player != null) {
            invoke(player, "setSurface", surface);
            if (surface != null && width > 0 && height > 0)
                invoke(player, "setSurfaceSize", width, height);
        }
    }
    private void watchResumedOutput(Surface surface) throws Exception {
        long token = generation;
        long position = startPosition;
        Object listener = Proxy.newProxyInstance(loader,
                new Class<?>[] {cls(
                        "tv.danmaku.ijk.media.player.render.output.IJKEXTRendererInterface$OnFirstFrameListener")},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "toString": return "PiliPlusResumedOutput";
                        case "hashCode": return System.identityHashCode(proxy);
                        case "equals": return proxy == args[0];
                        case "onFirstFrame":
                            // The official renderer calls this after swapBuffers and glFinish.
                            worker.post(() -> run(token, () -> {
                                if (outputSurface != surface) return;
                                // The retained frame is visible before fresh audio timestamps arrive.
                                if (retainedResume && initialSeekComplete && startPosition == position)
                                    emit("retained_video_preview");
                                if (retainedResume && !wantedPlaying) {
                                    pendingFirstVideoFrame = true;
                                    // Autoplay preparation precedes the separate play command from Dart.
                                    initialOutputReady = !waitForInitialOutput();
                                    deliverFirstVideoFrame();
                                } else if (firstVideoFrameDelivered) emit("first_video_frame");
                            }));
                            return null;
                        default: throw new UnsupportedOperationException(method.getName());
                    }
                });
        invoke(externalOutput, "setOnFirstFrameListener", listener);
        invoke(externalRenderer, "resetHasCallFirstFrame");
    }
    void mirror(Bundle request) throws Exception {
        if (openRequest == null || request.getLong("load", 1) != load)
            throw new IllegalStateException("Mirror requires current source");
        boolean x = request.getBoolean("flipX", false), y = request.getBoolean("flipY", false);
        openRequest.putBoolean("flipX", x);
        openRequest.putBoolean("flipY", y);
        applyDisplayTransform();
    }
    void viewport(Bundle request) throws Exception {
        if (openRequest == null || request.getLong("load", -1) != load)
            throw new IllegalStateException("Viewport requires current source");
        for (String key : new String[] {"scaleX", "scaleY", "offsetX", "offsetY"}) {
            float value = request.getFloat(key, Float.NaN);
            if (!Float.isFinite(value) || (key.startsWith("scale") && value <= 0)
                    || Math.abs(value) > 1000000)
                throw new IllegalArgumentException("Invalid viewport");
        }
        for (String key : new String[] {"scaleX", "scaleY", "offsetX", "offsetY"})
            openRequest.putFloat(key, request.getFloat(key));
        openRequest.putBoolean("preserveAspect", request.getBoolean("preserveAspect", true));
        applyDisplayTransform();
    }
    private void applyDisplayTransform() throws Exception {
        if (hdrSurface != null) {
            updateHdrSurface();
            return;
        }
        if (externalOutput == null)
            return;
        invoke(externalOutput, "aspectRatio", openRequest.getBoolean("preserveAspect", true) ? 1 : 2);
        // Crop in the original renderer instead of allocating a decoder-sized Android window.
        invoke(externalOutput, "translate", Math.round(openRequest.getFloat("offsetX", 0)),
                Math.round(openRequest.getFloat("offsetY", 0)));
        invoke(externalOutput, "scale",
                openRequest.getFloat("scaleX", 1)
                        * (openRequest.getBoolean("flipX", false) ? -1f : 1f),
                openRequest.getFloat("scaleY", 1)
                        * (openRequest.getBoolean("flipY", false) ? -1f : 1f));
    }
    void resize() throws Exception {
        if (externalRenderer != null && outputSurface != null && outputSurface.isValid()) {
            cancelInitialOutput();
            if (!firstVideoFrameDelivered) {
                initialOutputReady = false;
                watchInitialOutput();
            }
            // A paused EGL window can still report its old buffer size until it is reattached.
            invoke(externalRenderer, "releaseWindowSurface");
            if (!Boolean.TRUE.equals(
                        invoke(externalRenderer, "createWindowSurface", outputSurface)))
                throw new IOException("Official output resize failed");
        }
    }
    void play(boolean value) throws Exception {
        if (parked) throw new IllegalStateException("Restore the parked session before playback");
        if (!value) firstTextureGeneration = -1;
        if (value) {
            finishCapturePause(false);
            if (!wantedPlaying) awaitingPlayingState = true;
        }
        boolean startingRetained = value && !wantedPlaying && retainedResume;
        wantedPlaying = value;
        if (startingRetained) {
            if (outputSurface == null || !outputSurface.isValid()) return;
            android.media.AudioTimestamp stamp = new android.media.AudioTimestamp();
            boolean sameTrack = retainedAudio != null && bridge("getAudioTrack") == retainedAudio;
            boolean valid = sameTrack && retainedAudio.getTimestamp(stamp);
            if (retention == null || !sameTrack
                    || (!valid && !pausedBeforeAudioOutput(retainedAudio))
                    || !retention.resume(System.nanoTime(), retainedAudio.getAudioSessionId(),
                            stamp.framePosition, valid)) {
                Bundle retry = new Bundle(openRequest);
                retry.putBoolean("play", true);
                retry.putBoolean("preserveOutput", true);
                open(retry, outputSurface);
                return;
            }
            openRequest.putBoolean("waitForPlaybackOutput", true);
            firstVideoFrameDelivered = initialOutputReady = false;
            watchInitialOutput();
        }
        if (prepared)
            invoke(player, value ? "start" : "pause");
        if (!value) finishInitialOutputWait();
        else if (initialOutput != null) {
            worker.removeCallbacks(initialOutput);
            worker.post(initialOutput);
        }
    }
    private void observePlayerState(int state) {
        observedPlayerState = state;
        if (state == 3) awaitingPlayingState = false;
        if (state == 4 && !awaitingPlayingState && !wantedPlaying)
            finishCapturePause(true);
    }

    private void finishCapturePause(boolean paused) {
        java.util.function.Consumer<Boolean> reply = capturePauseReply;
        capturePauseReply = null;
        if (reply != null) reply.accept(paused);
    }

    void pauseForCapture(long requestedLoad, java.util.function.Consumer<Boolean> reply)
            throws Exception {
        finishCapturePause(false);
        if (requestedLoad != load || !prepared || player == null || parked) {
            reply.accept(false);
            return;
        }
        // isPaused reports the requested state before the native render loop stops.
        boolean paused = observedPlayerState == 4 && !awaitingPlayingState && !wantedPlaying;
        capturePauseReply = reply;
        try {
            play(false);
        } catch (Exception error) {
            finishCapturePause(false);
            return;
        }
        if (paused) finishCapturePause(true);
        else worker.postDelayed(() -> {
            if (capturePauseReply == reply) finishCapturePause(false);
        }, 220);
    }

    long position(long requestedLoad) throws Exception {
        if (requestedLoad != load || !prepared || player == null)
            throw new IllegalStateException("Position requires the current prepared source");
        long position = (Long) invoke(player, "getCurrentPosition");
        if (android.util.Log.isLoggable("PiliPreload", android.util.Log.DEBUG))
            android.util.Log.d("PiliPreload", "CHECKPOINT load=" + load + " position=" + position);
        return position;
    }
    void seek(long position) throws Exception {
        if (!prepared || position < 0)
            throw new IllegalStateException("Seek requires prepared player and valid position");
        if (openRequest.getBoolean("isLive", false))
            throw new IllegalStateException("Live playback cannot seek");
        firstTextureGeneration = -1;
        if (!firstVideoFrameDelivered && waitForInitialOutput()) {
            cancelInitialOutput();
            startPosition = position;
            initialSeekComplete = initialOutputReady = false;
            initialOutputPosition = -1;
            watchInitialOutput();
        }
        invoke(player, "seekTo", true, position, 5000L);
    }
    private long captureSerial;
    private boolean capturePending;

    void screenshot(long requestedLoad, java.util.function.Consumer<String> reply) {
        if (capturePending || requestedLoad != load || !prepared || player == null || width <= 0
                || height <= 0) {
            reply.accept(null);
            return;
        }
        final long token = generation, capture = ++captureSerial;
        capturePending = true;
        final boolean[] replied = {false};
        java.util.function.Consumer<android.graphics.Bitmap> finish = bitmap -> worker.post(() -> {
            File file = null;
            try {
                if (capture != captureSerial || !capturePending)
                    return;
                capturePending = false;
                if (replied[0])
                    return;
                replied[0] = true;
                if (token == generation && bitmap != null) {
                    file = File.createTempFile("official-capture-", ".png", context.getCacheDir());
                    try (OutputStream out = new FileOutputStream(file)) {
                        if (!bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out))
                            throw new IOException("Cannot encode screenshot");
                    }
                }
                reply.accept(file == null ? null : file.getAbsolutePath());
                file = null;
            } catch (Exception error) {
                reply.accept(null);
            } finally {
                if (bitmap != null)
                    bitmap.recycle();
                if (file != null)
                    file.delete();
            }
        });
        worker.postDelayed(() -> {
            if (capture == captureSerial && capturePending && !replied[0]) {
                // Keep the renderer busy until its callback arrives; it has only one listener.
                replied[0] = true;
                reply.accept(null);
            }
        }, 3000);
        try {
            if (externalOutput != null) {
                Object listener = Proxy.newProxyInstance(loader,
                        new Class<?>[] {cls(
                                "tv.danmaku.ijk.media.player.render.output.IImageCapture$OnCaptureFrameAvailableListener")},
                        (proxy, method, args) -> {
                            switch (method.getName()) {
                                case "onCaptureFrameAvailable":
                                    finish.accept((android.graphics.Bitmap) args[0]);
                                    return null;
                                case "toString":
                                    return "PiliPlusCapture";
                                case "hashCode":
                                    return System.identityHashCode(proxy);
                                case "equals":
                                    return proxy == args[0];
                                default:
                                    throw new UnsupportedOperationException(method.getName());
                            }
                        });
                invoke(externalOutput, "setCaptureFrameAvailableListener", listener);
                invoke(externalOutput, "captureOneImage");
            } else if (hdrSurface != null && hdrSurface.surface.isValid()) {
                // shortcut: PNG is SDR; HDR export needs a separate color-managed capture path.
                float scale = Math.min(1f, 1920f / Math.max(width, height));
                android.graphics.Bitmap bitmap =
                        android.graphics.Bitmap.createBitmap(Math.max(1, Math.round(width * scale)),
                                Math.max(1, Math.round(height * scale)),
                                android.graphics.Bitmap.Config.ARGB_8888);
                try {
                    android.view.PixelCopy.request(hdrSurface.surface, bitmap, result -> {
                        if (result == android.view.PixelCopy.SUCCESS)
                            finish.accept(bitmap);
                        else {
                            bitmap.recycle();
                            finish.accept(null);
                        }
                    }, worker);
                } catch (RuntimeException error) {
                    bitmap.recycle();
                    throw error;
                }
            } else
                finish.accept(null);
        } catch (Exception error) {
            finish.accept(null);
        }
    }

    void speed(float value) throws Exception {
        if (!Float.isFinite(value) || value < .25f || value > 4)
            throw new IllegalArgumentException("Invalid speed");
        // Official 9.14 setPlaySpeed uses 1.99 internally while displaying and saving 2x.
        if (player != null && resettingPlayer == null)
            invoke(player, "setSpeed", value == 2f ? 1.99f : value);
        speed = value;
    }
    void volume(float value) throws Exception {
        if (!Float.isFinite(value) || value < 0 || value > 1)
            throw new IllegalArgumentException("Invalid volume");
        if (player != null && resettingPlayer == null)
            invoke(player, "setVolume", value);
        volume = value;
    }
    void release() throws Exception {
        release(false);
    }
    private void releaseExternalRenderer() throws Exception {
        cancelInitialOutput();
        if (externalRenderer != null) {
            invoke(externalRenderer, "quitExternalRender");
            externalRenderer = null;
            externalOutput = null;
        }
    }
    private void release(boolean preserveOutput) throws Exception {
        release(preserveOutput, false);
    }
    private void release(boolean preserveOutput, boolean preserveWarmRenderer) throws Exception {
        CompletableFuture<Void> reset = resettingPlayer;
        resettingPlayer = null;
        if (reset != null) reset.completeExceptionally(new IOException("Player reset cancelled"));
        if (idlePlayer != null) {
            Object idle = idlePlayer;
            idlePlayer = null;
            invoke(idle, "release");
        }
        finishCapturePause(false);
        observedPlayerState = -1;
        awaitingPlayingState = false;
        cancelResourceRefresh();
        cancelInitialOutput();
        parked = retainedResume = false;
        ++hdrWindowRevision;
        hdrWindowReady = false;
        retention = null;
        retainedAudio = null;
        ++captureSerial;
        capturePending = false;
        ++generation;
        if (awaitingPreload != 0) {
            if (preloads != null && awaitingPreloader == preloader && openRequest != null)
                preloads.discard(preloadKey(openRequest));
            if (foregroundPreloads != null)
                foregroundPreloads.discardExcept(null);
        }
        awaitingPreload = 0;
        awaitingPreloader = null;
        awaitingOutput = null;
        prepared = false;
        initialSeekComplete = pendingFirstVideoFrame = false;
        firstVideoFrameDelivered = false;
        initialOutputPosition = -1;
        initialOutputReady = false;
        wantedPlaying = false;
        awaitingMediaInfo = false;
        if (route != null) {
            route.stop();
            route = null;
        }
        if (player != null) {
            invoke(player, "release");
            player = null;
        }
        if (item != null) {
            releaseItem(item);
            item = null;
        }
        releaseRetainedHdrSurface();
        if (hdrSurface != null) {
            // Keep the last HDR buffer in the same page while its next media item prepares.
            if (preserveOutput) retainedHdrSurface = hdrSurface;
            else hdrSurface.close();
            hdrSurface = null;
        }
        if (!preserveOutput)
            releaseExternalRenderer();
        if (graphActive) {
            JSONObject result = new JSONObject((String) bridge("finishGraphAdapter"));
            graphActive = false;
            if (com.example.piliplus.BuildConfig.DEBUG
                    && result.optBoolean("video_trace_enabled")) {
                int rows = (Integer) bridge("finishVideoTrace",
                        new File(context.getFilesDir(), "official-video-trace.tsv").getPath());
                Bundle audit = new Bundle();
                audit.putString("event", "video_trace_saved");
                audit.putBoolean("restored", result.getBoolean("restored"));
                audit.putInt("rows", rows);
                emit(audit);
            }
            if (!result.getBoolean("restored"))
                throw new IOException("Adapter not restored");
        }
        if (dspActive) {
            JSONObject result = new JSONObject((String) bridge("finishDspRoute"));
            dspActive = false;
            if (!result.getBoolean("slot_restored"))
                throw new IOException("DSP not restored");
        }
        videoPolicy = null;
        actualVideoQuality = 0;
        automaticVideoActive = false;
        videoControlRequest = lastVideoControlRequest = 0;
        videoControlTarget = 0;
        width = height = displayWidth = displayHeight = 0;
        openRequest = null;
        outputSurface = null;
        loudnessMode = "off";
        loudness = OfficialLoudness.resolve("off", null, null);
        if (!preserveWarmRenderer) releaseWarmRenderer();
    }
}
