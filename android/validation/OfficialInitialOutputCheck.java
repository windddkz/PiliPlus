package com.example.piliplus.official;

import android.graphics.PixelFormat;
import android.media.ImageReader;
import android.os.*;
import android.view.Surface;
import dalvik.system.DexClassLoader;
import java.lang.reflect.Method;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.BooleanSupplier;

/** Checks real Runtime callbacks; fake rendering separates input arrival from window submission. */
public final class OfficialInitialOutputCheck {
    public static final class Player {
        volatile long position;
        volatile int queries;
        final Handler worker;
        Player(Handler worker) { this.worker = worker; }
        public long getDuration() { return 10000L; }
        public long getCurrentPosition() {
            if (Looper.myLooper() != worker.getLooper())
                throw new AssertionError("Position queried on rendering thread");
            queries++;
            return position;
        }
        public void start() {}
        public void pause() {}
        public void seekTo(boolean accurate, long position, long timeout) {}
        public void release() {}
    }
    public static final class Output {
        volatile Object first, each;
        public void setOnFirstFrameListener(Object value) { first = value; }
        public void setOnFrameRenderedListener(Object value) { each = value; }
    }
    public static final class Renderer {
        volatile int resets;
        public void resetHasCallFirstFrame() { resets++; }
        public boolean createWindowSurface(Surface surface) { return true; }
        public void releaseWindowSurface() {}
        public void quitExternalRender() {}
    }
    interface Action { void run() throws Exception; }
    static void onWorker(Handler worker, Action action) throws Exception {
        FutureTask<Void> task = new FutureTask<>(() -> { action.run(); return null; });
        worker.post(task);
        task.get(2, TimeUnit.SECONDS);
    }
    static void waitFor(BooleanSupplier ready) throws Exception {
        long until = SystemClock.uptimeMillis() + 2000;
        while (!ready.getAsBoolean() && SystemClock.uptimeMillis() < until) Thread.sleep(5);
        if (!ready.getAsBoolean()) throw new AssertionError("Expected callback did not arrive");
    }
    static void frame(Object listener, long timestamp) throws Exception {
        listener.getClass().getInterfaces()[0].getMethod("invoke", int.class, int.class,
                int.class, long.class).invoke(listener, 1, 16, 16, timestamp);
    }
    static void window(Object listener, Handler worker) throws Exception {
        listener.getClass().getInterfaces()[0].getMethod("onFirstFrame").invoke(listener);
        onWorker(worker, () -> {});
    }
    static final class Case {
        final OfficialRuntime runtime;
        final Handler worker;
        final Player player;
        final Output output = new Output();
        final Renderer renderer = new Renderer();
        final List<String> events = new CopyOnWriteArrayList<>();
        final Method factory;
        Case(Handler worker, ClassLoader loader, Surface surface) throws Exception {
            this.worker = worker;
            player = new Player(worker);
            runtime = new OfficialRuntime(OfficialPreloadQueueCheck.context(), worker,
                    event -> events.add(event.getString("event")));
            Bundle request = new Bundle(); request.putBoolean("waitForPlaybackOutput", true);
            OfficialPreparedStateCheck.set(runtime, "openRequest", request);
            OfficialPreparedStateCheck.set(runtime, "loader", loader);
            OfficialPreparedStateCheck.set(runtime, "player", player);
            OfficialPreparedStateCheck.set(runtime, "generation", 7L);
            OfficialPreparedStateCheck.set(runtime, "startPosition", 1000L);
            OfficialPreparedStateCheck.set(runtime, "prepared", true);
            OfficialPreparedStateCheck.set(runtime, "pendingFirstVideoFrame", true);
            OfficialPreparedStateCheck.set(runtime, "outputSurface", surface);
            OfficialPreparedStateCheck.set(runtime, "externalOutput", output);
            OfficialPreparedStateCheck.set(runtime, "externalRenderer", renderer);
            factory = OfficialRuntime.class.getDeclaredMethod("callback", int.class, String.class, long.class);
            factory.setAccessible(true);
        }
        void seekComplete(long actual, long target) throws Exception {
            OfficialPreparedStateCheck.invoke(factory.invoke(runtime, 5, "seek_complete", 7L),
                    player, actual, target, true, false);
            onWorker(worker, () -> {});
        }
        void check(int frames) {
            if (events.contains("error") || Collections.frequency(events, "first_video_frame") != frames)
                throw new AssertionError("Unexpected delivery: " + events);
        }
        void clock(long position) throws Exception {
            int before = player.queries;
            player.position = position;
            waitFor(() -> player.queries > before);
            onWorker(worker, () -> {});
        }
        void candidate() throws Exception {
            onWorker(worker, () -> runtime.play(true));
            clock(1034);
            frame(output.each, 1066000);
            if (renderer.resets != 1) throw new AssertionError("Missing same-frame window arm");
        }
        void close() throws Exception {
            onWorker(worker, runtime::release);
            if (output.each != null || output.first != null)
                throw new AssertionError("Listener retained after release");
        }
    }
    public static void main(String[] args) throws Exception {
        HandlerThread thread = new HandlerThread("initial-output-check"); thread.start();
        Handler worker = new Handler(thread.getLooper());
        OfficialPreloadQueueCheck.context();
        ClassLoader loader = new DexClassLoader(args[0], "/data/local/tmp", null,
                OfficialInitialOutputCheck.class.getClassLoader());
        try (ImageReader first = ImageReader.newInstance(16,16,PixelFormat.RGBA_8888,2);
             ImageReader second = ImageReader.newInstance(16,16,PixelFormat.RGBA_8888,2)) {
            for (String action : List.of("playing", "seek", "load", "generation", "surface", "release")) {
                Case c = new Case(worker, loader, first.getSurface());
                c.seekComplete(1000, 1000);
                Object listener = c.output.first;
                onWorker(worker, () -> {
                    OfficialPreparedStateCheck.set(c.runtime, "retainedResume", true);
                    OfficialPreparedStateCheck.set(c.runtime, "wantedPlaying", true);
                    switch (action) {
                        case "seek": OfficialPreparedStateCheck.set(c.runtime, "initialSeekComplete", false); break;
                        case "load": OfficialPreparedStateCheck.set(c.runtime, "load", 8L); break;
                        case "generation": OfficialPreparedStateCheck.set(c.runtime, "generation", 8L); break;
                        case "surface": OfficialPreparedStateCheck.set(c.runtime, "outputSurface", second.getSurface()); break;
                        case "release": c.runtime.release(); break;
                    }
                });
                window(listener, worker);
                c.check(0);
                int expected = action.equals("playing") ? 1 : 0;
                if (Collections.frequency(c.events, "retained_video_preview") != expected)
                    throw new AssertionError("Autoplay preview handoff " + action + ": " + c.events);
                c.close();
            }
            for (String action : List.of("frame", "pause", "cancelStart", "completed", "surface",
                    "videoEnded", "sameSurface", "resize", "generation", "load", "release", "seek", "seekZero", "noSurface", "stalled",
                    "clockWarmup", "clockFallback", "clockPause")) {
                Case c = new Case(worker, loader, action.equals("noSurface") ? null : first.getSurface());
                boolean observeClock = action.startsWith("clock");
                if (observeClock) {
                    dev.piliplus.dspbridge.DspBridge.waitUs = action.equals("clockFallback") ? 50000 : 500000;
                    OfficialPreparedStateCheck.set(c.runtime, "graphActive", true);
                }
                if (action.equals("videoEnded")) {
                    OfficialPreparedStateCheck.set(c.runtime, "startPosition", 8875L);
                    c.seekComplete(1100, 8875);
                    c.check(1);
                    if (c.output.each != null)
                        throw new AssertionError("Waiting for input after video track ended");
                    c.close();
                    System.out.println("PASS " + action);
                    continue;
                }
                c.seekComplete(1033, 1000);
                c.check(0);
                if (action.equals("noSurface")) {
                    if (c.output.each != null) throw new AssertionError("Watching a detached surface");
                    onWorker(worker, () -> c.runtime.surface(first.getSurface()));
                }
                Object each = c.output.each, window = c.output.first;
                if (each == null || window == null) throw new AssertionError("Missing renderer listeners");
                window(window, worker); c.check(0);
                frame(each, 1033000); window(window, worker); c.check(0);
                if (observeClock) {
                    onWorker(worker, () -> c.runtime.play(true));
                    c.clock(1034); frame(each, 1066000); window(window, worker); c.check(0);
                    if (c.renderer.resets != 0)
                        throw new AssertionError("Clock convergence revealed the new frame too early");
                    if (action.equals("clockPause")) {
                        onWorker(worker, () -> c.runtime.play(false)); c.check(1);
                    } else {
                        if (action.equals("clockFallback")) Thread.sleep(80);
                        else dev.piliplus.dspbridge.DspBridge.waitUs = 0;
                        c.clock(1035); frame(each, 1083000); window(window, worker); c.check(1);
                    }
                    if (dev.piliplus.dspbridge.DspBridge.begins != dev.piliplus.dspbridge.DspBridge.ends)
                        throw new AssertionError("Unpaired clock observation");
                } else if (action.equals("frame")) {
                    onWorker(worker, () -> c.runtime.play(true));
                    c.clock(1033); frame(each, 1040000); window(window, worker); c.check(0);
                    c.clock(0); frame(each, 1050000); window(window, worker); c.check(0);
                    c.clock(1034); frame(each, 1050000); window(window, worker); c.check(0);
                    if (c.renderer.resets != 0) throw new AssertionError("Repeated frame armed output");
                    frame(each, 1066000); window(window, worker); c.check(1);
                    if (c.output.each != each || c.output.first != null)
                        throw new AssertionError("Handoff rebuilt the active filter chain");
                    int queries = c.player.queries;
                    onWorker(worker, () -> c.runtime.play(true));
                    Thread.sleep(40);
                    if (queries != c.player.queries)
                        throw new AssertionError("Finished handoff restarted clock polling");
                    frame(each, 1083000); window(window, worker); c.check(1);
                    if (c.renderer.resets != 1)
                        throw new AssertionError("Finished handoff rearmed the window");
                } else if (action.equals("cancelStart")) {
                    onWorker(worker, () -> c.runtime.play(false)); c.check(1);
                    frame(each, 1066000); window(window, worker); c.check(1);
                } else if (action.equals("stalled")) {
                    onWorker(worker, () -> c.runtime.play(true)); c.clock(0);
                    onWorker(worker, () -> c.runtime.play(false));
                    int queries = c.player.queries;
                    Thread.sleep(40);
                    if (queries != c.player.queries) throw new AssertionError("Cancelled clock still polls");
                    c.check(1);
                } else if (action.equals("seekZero")) {
                    onWorker(worker, () -> { c.runtime.play(true); c.runtime.seek(0); });
                    frame(each, 1066000); window(window, worker); c.check(0);
                    c.seekComplete(0, 0); c.check(1);
                } else if (action.equals("seek")) {
                    onWorker(worker, () -> { c.runtime.play(true); c.runtime.seek(3000); });
                    frame(each, 1066000); window(window, worker); c.check(0);
                    c.seekComplete(1033, 1000); c.check(0);
                    c.seekComplete(3033, 3000); c.clock(3034);
                    frame(c.output.each, 3066000); window(c.output.first, worker); c.check(1);
                } else {
                    c.candidate();
                    switch (action) {
                        case "pause": onWorker(worker, () -> c.runtime.play(false)); c.check(1); break;
                        case "completed":
                            OfficialPreparedStateCheck.invoke(c.factory.invoke(c.runtime, 1, "completed", 7L), c.player);
                            onWorker(worker, () -> {}); c.check(1); break;
                        case "generation": OfficialPreparedStateCheck.set(c.runtime, "generation", 8L); break;
                        case "load": OfficialPreparedStateCheck.set(c.runtime, "load", 8L); break;
                        case "release": c.close(); break;
                        case "surface":
                        case "sameSurface":
                        case "resize":
                            onWorker(worker, () -> {
                                if (action.equals("resize")) c.runtime.resize();
                                else {
                                    c.runtime.surface(null);
                                    c.runtime.surface(action.equals("sameSurface") ? first.getSurface() : second.getSurface());
                                }
                            });
                            frame(each, 1083000); window(window, worker); c.check(0);
                            c.clock(1034);
                            frame(c.output.each, 1100000); window(c.output.first, worker); c.check(1); break;
                        case "noSurface": window(window, worker); c.check(1); break;
                    }
                    frame(each, 1133000); window(window, worker);
                    c.check(List.of("generation", "load", "release").contains(action) ? 0 : 1);
                }
                c.close();
                System.out.println("PASS " + action);
            }
        } finally {
            worker.removeCallbacksAndMessages(null); thread.quitSafely(); thread.join();
        }
    }
}
