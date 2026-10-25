package com.example.piliplus.official;

import android.content.ComponentCallbacks2;
import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.os.Handler;
import android.view.PixelCopy;
import android.view.Surface;
import android.view.SurfaceView;
import android.widget.FrameLayout;
import android.widget.ImageView;
import java.util.LinkedHashMap;
import java.util.HashSet;
import java.util.Set;
import java.util.function.BooleanSupplier;
import java.util.function.BiConsumer;

/** UI-only last frames; compressed media, decoders and clocks remain in the player service. */
final class OfficialVideoFrames implements ComponentCallbacks2 {
    static void trace(String message) {
        if (android.util.Log.isLoggable("PiliFrames", android.util.Log.DEBUG))
            android.util.Log.d("PiliFrames", message);
    }
    private final Context context;
    private final Handler ui;
    private final LinkedHashMap<String, Frame> frames = new LinkedHashMap<>(8, .75f, true);
    private static final class Frame {
        final Bitmap bitmap;
        final float[] transform;
        final boolean flipX, flipY;
        Frame(Bitmap bitmap, float[] transform, boolean flipX, boolean flipY) {
            this.bitmap = bitmap;
            this.transform = transform;
            this.flipX = flipX;
            this.flipY = flipY;
        }
    }
    private final Set<Window> windows = new HashSet<>();
    private Runnable cancelCapture;
    private String capturingKey;
    private boolean closed;

    OfficialVideoFrames(Context context, Handler ui) {
        this.context = context;
        this.ui = ui;
        context.registerComponentCallbacks(this);
    }

    final class Window extends FrameLayout {
        final int id;
        String key;
        int captureGeneration;
        final String windowKey;
        final SurfaceView surface;
        private Surface captureSurface;
        private float[] captureTransform;
        private final ImageView still;
        private OfficialHdrFrame hdrStill;
        private float[] layout;
        private Frame shown;
        private boolean pausedFrame;
        private boolean disposed;
        Window(Context context, int id, String key, String windowKey) {
            super(context);
            this.id = id;
            this.key = key;
            this.windowKey = windowKey;
            surface = new SurfaceView(context);
            still = new ImageView(context);
            still.setScaleType(ImageView.ScaleType.FIT_CENTER);
            still.setBackgroundColor(android.graphics.Color.BLACK);
            addView(surface, new LayoutParams(-1, -1));
            addView(still, new LayoutParams(-1, -1));
            reveal();
            windows.add(this);
            trace("window key=" + key + " cached=" + frames.containsKey(key));
            if (key != null) show(frames.get(key));
        }
        void retarget(String key) {
            setCaptureSurface(null, null);
            if (java.util.Objects.equals(this.key, key)) return;
            pausedFrame = false;
            this.key = key;
            // Same-page ownership changes before the replacement's first decoded frame.
        }
        void layout(float[] next) {
            if (disposed || java.util.Arrays.equals(layout, next)) return;
            captureGeneration++;
            layout = next.clone();
            if (shown != null) show(shown);
        }
        private void show(Frame frame) {
            if (disposed || frame == null) return;
            shown = frame;
            Bitmap bitmap = frame.bitmap;
            if (OfficialHdrFrame.isHdr(bitmap)) {
                still.setImageDrawable(null);
                still.setVisibility(GONE);
                if (hdrStill == null) hdrStill = new OfficialHdrFrame(surface, this::showSdr);
                hdrStill.show(bitmap, frame.transform, layout);
                return;
            }
            if (hdrStill != null) hdrStill.clear();
            showSdr(bitmap);
            // SDR pixels already contain the capture-time mirror; apply only the difference.
            still.setScaleX(layout != null && (layout[0] < 0) != frame.flipX ? -1 : 1);
            still.setScaleY(layout != null && (layout[1] < 0) != frame.flipY ? -1 : 1);
        }
        private void showSdr(Bitmap bitmap) {
            if (disposed) return;
            still.setScaleX(1);
            still.setScaleY(1);
            still.setImageBitmap(bitmap);
            still.setVisibility(VISIBLE);
            // Slow returns retain this image until a first frame or explicit lifecycle cleanup.
        }
        void firstFrame(boolean paused) {
            // A rebuilt paused decoder can preview later than the frame the user stopped on.
            pausedFrame = paused && shown != null && shown == frames.get(key);
            if (!pausedFrame) reveal();
        }
        void advance() {
            if (pausedFrame) reveal();
        }
        void reveal() {
            pausedFrame = false;
            shown = null;
            if (hdrStill != null) hdrStill.clear();
            still.setImageDrawable(null);
            still.setVisibility(GONE);
        }
        void dispose() {
            disposed = true;
            setCaptureSurface(null, null);
            reveal();
            if (hdrStill != null) { hdrStill.close(); hdrStill = null; }
            windows.remove(this);
        }
        void setCaptureSurface(Surface next, float[] transform) {
            captureGeneration++;
            if (captureSurface != null) captureSurface.release();
            captureSurface = next;
            captureTransform = transform == null ? null : transform.clone();
        }
    }

    void layout(String windowKey, String key, float[] layout) {
        for (Window window : windows) {
            if (java.util.Objects.equals(windowKey, window.windowKey)
                    && key != null && key.equals(window.key)) window.layout(layout);
        }
    }

    void awaitRemoval(int id, Runnable done) {
        for (Window window : windows) {
            if (window.id == id && !window.disposed) {
                FlutterRootFrameHandoff.afterPendingFrame(window, done);
                return;
            }
        }
        done.run();
    }

    void capture(Window window, String key, BooleanSupplier ready, Runnable done) {
        capture(window, key, ready, null, done);
    }

    void capture(Window window, String key, BooleanSupplier ready,
            BiConsumer<Runnable, Runnable> prepare, Runnable done) {
        trace("capture key=" + key + " busy=" + (cancelCapture != null));
        if (!closed && window != null && !window.disposed && key != null
                && key.equals(window.key) && window.pausedFrame && window.shown != null
                && frames.get(key) == window.shown && ready.getAsBoolean()) {
            done.run();
            return;
        }
        Surface source = window == null ? null : window.captureSurface != null
                ? window.captureSurface : window.surface.getHolder().getSurface();
        if (closed || window == null || key == null || !key.equals(window.key)
                || window.disposed || cancelCapture != null || !ready.getAsBoolean()
                || source == null || !source.isValid()
                || (window.captureSurface != null && window.captureTransform == null)
                || window.getWidth() <= 0 || window.getHeight() <= 0) {
            trace("capture rejected key=" + key);
            done.run();
            return;
        }
        float width = window.getWidth(), height = window.getHeight();
        if (android.os.Build.VERSION.SDK_INT >= 34
                && window.captureTransform != null && window.captureTransform.length >= 5) {
            width = window.captureTransform[4];
            height = 1;
            float size = 640f / Math.max(width, height);
            width *= size;
            height *= size;
        }
        float scale = Math.min(1f, 640f / Math.max(width, height));
        int bitmapWidth = Math.max(1, Math.round(width * scale));
        int bitmapHeight = Math.max(1, Math.round(height * scale));
        boolean hdr = window.captureSurface != null;
        // A new foreground window may appear while this outgoing window is still valid.
        int generation = window.captureGeneration;
        float[] transform = window.captureTransform;
        float[] direction = transform != null ? transform : window.layout;
        boolean flipX = direction != null && direction[0] < 0;
        boolean flipY = direction != null && direction[1] < 0;
        boolean[] finished = {false};
        Runnable finish = () -> {
            if (finished[0]) return;
            finished[0] = true;
            ui.removeCallbacks(cancelCapture);
            cancelCapture = null;
            capturingKey = null;
            done.run();
        };
        capturingKey = key;
        cancelCapture = finish;
        boolean[] copying = {false};
        Runnable copy = () -> {
            if (finished[0] || copying[0]) return;
            if (closed || window.disposed || !key.equals(window.key)
                    || generation != window.captureGeneration || !ready.getAsBoolean()
                    || !source.isValid()) {
                trace("capture invalidated key=" + key);
                finish.run();
                return;
            }
            copying[0] = true;
            trace("copy key=" + key + " prepared=" + (prepare != null)
                    + " generation=" + generation);
            ui.removeCallbacks(finish);
            ui.postDelayed(finish, 50);
            Bitmap bitmap = OfficialHdrFrame.bitmap(bitmapWidth, bitmapHeight, hdr);
            try {
                PixelCopy.request(source, bitmap, result -> {
                    trace("pixel key=" + key + " result=" + result + " finished=" + finished[0] + " generation=" + generation + "/" + window.captureGeneration);
                    if (!finished[0] && !closed && !window.disposed && key.equals(window.key)
                            && generation == window.captureGeneration
                            && result == PixelCopy.SUCCESS) {
                        trace("captured key=" + key);
                        Bitmap retained = bitmap;
                        if (transform != null && !OfficialHdrFrame.isHdr(bitmap)) {
                            retained = OfficialHdrFrame.bitmap(bitmap.getWidth(), bitmap.getHeight(),
                                    OfficialHdrFrame.isHdr(bitmap));
                            Canvas canvas = new Canvas(retained);
                            canvas.drawColor(android.graphics.Color.BLACK);
                            Matrix matrix = new Matrix();
                            matrix.setScale(transform[0], transform[1]);
                            matrix.postTranslate(transform[2] * bitmap.getWidth(),
                                    transform[3] * bitmap.getHeight());
                            canvas.drawBitmap(bitmap, matrix, new Paint(Paint.FILTER_BITMAP_FLAG));
                            bitmap.recycle();
                        }
                        Frame frame = new Frame(retained, transform, flipX, flipY);
                        frames.put(key, frame);
                        window.show(frame);
                        while (frames.size() > 5) release(frames.keySet().iterator().next());
                    } else {
                        bitmap.recycle();
                    }
                    finish.run();
                }, ui);
            } catch (RuntimeException error) {
                bitmap.recycle();
                finish.run();
            }
        };
        if (prepare == null) {
            copy.run();
        } else {
            ui.postDelayed(finish, 250);
            try {
                prepare.accept(copy, finish);
            } catch (RuntimeException error) {
                finish.run();
            }
        }
    }

    void release(String key) {
        trace("release key=" + key);
        if (key == null) return;
        if (key.equals(capturingKey) && cancelCapture != null) cancelCapture.run();
        frames.remove(key);
        for (Window window : windows) if (key.equals(window.key)) window.reveal();
        // ImageView display lists may still reference the bitmap; let Android release it safely.
    }

    void releaseAfterHandoff(String key) {
        trace("release-pending key=" + key + " capturing=" + capturingKey + " cached=" + frames.containsKey(key));
        for (Window window : windows) {
            if (key != null && key.equals(window.key) && !window.disposed) {
                if (key.equals(capturingKey) && cancelCapture != null) cancelCapture.run();
                Frame frame = frames.get(key);
                FlutterRootFrameHandoff.afterPendingFrame(window, () -> {
                    // A retry may have captured a newer frame while the root handoff was pending.
                    if (frames.get(key) == frame && !key.equals(capturingKey)) release(key);
                });
                return;
            }
        }
        release(key);
    }

    private void clear() {
        trace("clear size=" + frames.size());
        if (cancelCapture != null) cancelCapture.run();
        frames.clear();
        for (Window window : windows) window.reveal();
    }
    void close() {
        closed = true;
        clear();
        for (Window window : windows) window.setCaptureSurface(null, null);
        context.unregisterComponentCallbacks(this);
    }
    @Override public void onTrimMemory(int level) {
        trace("trim level=" + level);
        if (level >= TRIM_MEMORY_RUNNING_LOW) clear();
    }
    @Override public void onLowMemory() { clear(); }
    @Override public void onConfigurationChanged(Configuration configuration) {
        // Cached media pixels remain useful after rotation; only in-flight window copies expire.
        if (cancelCapture != null) cancelCapture.run();
        for (Window window : windows) window.captureGeneration++;
    }
}
