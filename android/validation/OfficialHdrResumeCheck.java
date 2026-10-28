package com.example.piliplus.official;

import android.media.ImageReader;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.*;
import dalvik.system.DexClassLoader;
import java.lang.reflect.Method;
import java.util.List;

/** Runtime ownership and output gates; physical HDR output is tested separately in the app. */
public final class OfficialHdrResumeCheck {
    private static Object call(Object target, String name) throws Exception {
        Method method = target.getClass().getDeclaredMethod(name);
        method.setAccessible(true);
        return method.invoke(target);
    }
    private static void set(Object target, String name, Object value) throws Exception {
        var field = target.getClass().getDeclaredField(name);
        field.setAccessible(true);
        field.set(target, value);
    }
    public static void main(String[] args) throws Exception {
        OfficialPreloadQueueCheck.context();
        HandlerThread thread = new HandlerThread("hdr-resume-check"); thread.start();
        Handler worker = new Handler(thread.getLooper());
        ClassLoader loader = new DexClassLoader(args[0], "/data/local/tmp", null,
                OfficialHdrResumeCheck.class.getClassLoader());
        try (ImageReader reader = ImageReader.newInstance(320, 240, android.graphics.ImageFormat.PRIVATE, 2)) {
            for (String action : List.of("frame", "clock", "position", "olderPTS", "windowPending",
                    "generation", "load", "window", "surface", "pause", "cancel", "codec", "replacement", "releasedCodec")) {
                var c = new OfficialInitialOutputCheck.Case(worker, loader, reader.getSurface());
                MediaCodec codec = MediaCodec.createDecoderByType("video/avc");
                MediaCodec other = MediaCodec.createDecoderByType("video/avc");
                try {
                    codec.configure(MediaFormat.createVideoFormat("video/avc", 320, 240),
                            reader.getSurface(), null, 0);
                    other.configure(MediaFormat.createVideoFormat("video/avc", 320, 240),
                            null, null, 0);
                    if (action.equals("releasedCodec")) codec.release();
                    OfficialInitialOutputCheck.onWorker(worker, () -> {
                        set(c.runtime, "hdrSurface", new OfficialHdrSurface());
                        set(c.runtime, "externalRenderer", null);
                        set(c.runtime, "externalOutput", null);
                        set(c.runtime, "retainedResume", true);
                        set(c.runtime, "initialSeekComplete", true);
                        set(c.runtime, "initialOutputPosition", 1000L);
                        if (!Boolean.TRUE.equals(call(c.runtime, "waitForInitialOutput")))
                            throw new AssertionError("HDR retained playback bypasses output readiness");
                        set(c.runtime, "hdrWindowReady", true);
                        set(c.runtime, "outputWindowGeneration", 1);
                        set(c.runtime, "wantedPlaying", true);
                        dev.piliplus.dspbridge.DspBridge.videoCodec = codec;
                        call(c.runtime, "watchInitialOutput");
                    });
                    OfficialInitialOutputCheck.waitFor(() -> dev.piliplus.dspbridge.DspBridge.codecReads > 0);
                    OfficialInitialOutputCheck.onWorker(worker, () -> {
                        Object watch = OfficialPreloadQueueCheck.field("initialOutput").get(c.runtime);
                        worker.removeCallbacks((Runnable) watch);
                        set(watch, "clockReady", true);
                        set(watch, "position", 1034L);
                        if (action.equals("replacement")) {
                            dev.piliplus.dspbridge.DspBridge.videoCodec = other;
                            ((Runnable) watch).run();
                            worker.removeCallbacks((Runnable) watch);
                            set(watch, "clockReady", true);
                            set(watch, "position", 1034L);
                        }
                        long pts = 1066000;
                        switch (action) {
                            case "clock": set(watch, "clockReady", false); break;
                            case "position": set(watch, "position", 1000L); break;
                            case "olderPTS": pts = 999000; break;
                            case "windowPending": set(c.runtime, "hdrWindowReady", false); break;
                            case "generation": set(c.runtime, "generation", 8L); break;
                            case "load": set(c.runtime, "load", 8L); break;
                            case "window": set(c.runtime, "outputWindowGeneration", 2); break;
                            case "surface": set(c.runtime, "outputSurface", null); break;
                            case "pause": set(c.runtime, "wantedPlaying", false); break;
                            case "cancel": call(c.runtime, "cancelInitialOutput"); break;
                        }
                        ((MediaCodec.OnFrameRenderedListener) watch).onFrameRendered(
                                action.equals("codec") ? other : codec, pts, pts * 1000);
                        c.check(action.equals("frame") ? 1 : 0);
                        if (action.equals("replacement")) {
                            ((MediaCodec.OnFrameRenderedListener) watch).onFrameRendered(other, pts, pts * 1000);
                            c.check(1);
                        }
                        call(c.runtime, "cancelInitialOutput");
                        ((MediaCodec.OnFrameRenderedListener) watch).onFrameRendered(codec, 1100000, 1100000000);
                        c.check(action.equals("frame") || action.equals("replacement") ? 1 : 0);
                        if (dev.piliplus.dspbridge.DspBridge.videoCodec != null)
                            throw new AssertionError("Codec reference survived cancellation");
                    });
                    System.out.println("PASS HDR " + action);
                } finally {
                    c.close();
                    if (!action.equals("releasedCodec")) codec.release();
                    other.release();
                    dev.piliplus.dspbridge.DspBridge.videoCodec = null;
                    dev.piliplus.dspbridge.DspBridge.codecReads = 0;
                }
            }
            for (String action : List.of("preview", "autoplay", "newGeneration", "newWindow", "detach")) {
                var c = new OfficialInitialOutputCheck.Case(worker, loader, reader.getSurface());
                android.view.SurfaceControl parent = new android.view.SurfaceControl.Builder()
                        .setName("PiliPlus HDR check").setBufferSize(320, 240).build();
                try {
                    OfficialInitialOutputCheck.onWorker(worker, () -> {
                        set(c.runtime, "hdrSurface", new OfficialHdrSurface());
                        set(c.runtime, "externalRenderer", null);
                        set(c.runtime, "externalOutput", null);
                        set(c.runtime, "retainedResume", true);
                        set(c.runtime, "initialSeekComplete", true);
                        set(c.runtime, "pendingFirstVideoFrame", false);
                        set(c.runtime, "displayWidth", 320);
                        set(c.runtime, "displayHeight", 240);
                        Bundle request = new Bundle();
                        request.putBoolean("waitForPlaybackOutput", action.equals("autoplay"));
                        set(c.runtime, "openRequest", request);
                        Bundle window = new Bundle();
                        window.putInt("surfaceGeneration", 1);
                        window.putInt("windowWidth", 320); window.putInt("windowHeight", 240);
                        window.putParcelable("parent", parent);
                        c.runtime.outputWindow(window);
                        if (action.equals("newGeneration")) set(c.runtime, "generation", 8L);
                        if (action.equals("newWindow")) set(c.runtime, "outputWindowGeneration", 2);
                        if (action.equals("detach")) c.runtime.surface(null);
                    });
                    if (action.equals("preview"))
                        OfficialInitialOutputCheck.waitFor(() -> c.events.contains("first_video_frame"));
                    else Thread.sleep(100);
                    OfficialInitialOutputCheck.onWorker(worker,
                            () -> c.check(action.equals("preview") ? 1 : 0));
                    System.out.println("PASS HDR transaction " + action);
                } finally {
                    c.close();
                    OfficialInitialOutputCheck.onWorker(worker, () -> c.runtime.outputWindow(new Bundle()));
                    if (parent.isValid()) parent.release();
                }
            }
        } finally {
            worker.removeCallbacksAndMessages(null); thread.quitSafely(); thread.join();
        }
    }
}
