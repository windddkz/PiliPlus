package com.example.piliplus.official;

import android.content.ComponentCallbacks2;
import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.os.Handler;
import android.view.PixelCopy;
import android.view.SurfaceView;
import android.widget.FrameLayout;
import android.widget.ImageView;
import java.util.LinkedHashMap;
import java.util.HashSet;
import java.util.Set;
import java.util.function.BooleanSupplier;

/** UI-only last frames; compressed media, decoders and clocks remain in the player service. */
final class OfficialVideoFrames implements ComponentCallbacks2 {
    private final Context context;
    private final Handler ui;
    private final LinkedHashMap<String, Bitmap> frames = new LinkedHashMap<>(8, .75f, true);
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
        final String windowKey;
        final SurfaceView surface;
        private final ImageView still;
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
            if (key != null) show(frames.get(key));
        }
        void retarget(String key) {
            if (java.util.Objects.equals(this.key, key)) return;
            this.key = key;
            // Same-page ownership changes before the replacement's first decoded frame.
        }
        private void show(Bitmap bitmap) {
            if (disposed || bitmap == null) return;
            still.setImageBitmap(bitmap);
            still.setVisibility(VISIBLE);
            // Slow returns retain this image until a first frame or explicit lifecycle cleanup.
        }
        void reveal() {
            still.setImageDrawable(null);
            still.setVisibility(GONE);
        }
        void dispose() {
            disposed = true;
            reveal();
            windows.remove(this);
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

    void capture(Window window, String key, BooleanSupplier current, Runnable done) {
        if (closed || window == null || key == null || !key.equals(window.key)
                || window.disposed || cancelCapture != null || !current.getAsBoolean()
                || !window.surface.getHolder().getSurface().isValid()
                || window.getWidth() <= 0 || window.getHeight() <= 0) {
            done.run();
            return;
        }
        float scale = Math.min(1f, 640f / Math.max(window.getWidth(), window.getHeight()));
        Bitmap bitmap = Bitmap.createBitmap(Math.max(1, Math.round(window.getWidth() * scale)),
                Math.max(1, Math.round(window.getHeight() * scale)), Bitmap.Config.ARGB_8888);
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
        ui.postDelayed(finish, 50);
        try {
            PixelCopy.request(window.surface.getHolder().getSurface(), bitmap, result -> {
                if (!finished[0] && !closed && !window.disposed && key.equals(window.key)
                        && current.getAsBoolean()
                        && result == PixelCopy.SUCCESS) {
                    frames.put(key, bitmap);
                    window.show(bitmap);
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
    }

    void release(String key) {
        if (key == null) return;
        if (key.equals(capturingKey) && cancelCapture != null) cancelCapture.run();
        frames.remove(key);
        for (Window window : windows) if (key.equals(window.key)) window.reveal();
        // ImageView display lists may still reference the bitmap; let Android release it safely.
    }

    void releaseAfterHandoff(String key) {
        for (Window window : windows) {
            if (key != null && key.equals(window.key) && !window.disposed) {
                FlutterRootFrameHandoff.afterPendingFrame(window, () -> release(key));
                return;
            }
        }
        release(key);
    }

    private void clear() {
        if (cancelCapture != null) cancelCapture.run();
        frames.clear();
        for (Window window : windows) window.reveal();
    }
    void close() {
        closed = true;
        clear();
        context.unregisterComponentCallbacks(this);
    }
    @Override public void onTrimMemory(int level) {
        if (level >= TRIM_MEMORY_RUNNING_LOW) clear();
    }
    @Override public void onLowMemory() { clear(); }
    @Override public void onConfigurationChanged(Configuration configuration) { clear(); }
}
