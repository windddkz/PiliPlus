package com.example.piliplus.official;

import android.graphics.SurfaceTexture;
import android.view.TextureView;
import android.view.View;
import io.flutter.embedding.android.FlutterTextureView;
import io.flutter.embedding.android.FlutterView;
import io.flutter.embedding.engine.renderer.FlutterRenderer;
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener;
import java.util.ArrayList;

/** Keeps the hybrid frame visible until the resumed root texture has new pixels. */
public final class FlutterRootFrameHandoff {
    private FlutterRootFrameHandoff() {}

    static void afterPendingFrame(View view, Runnable done) {
        Pending pending = pendingFrame(view);
        if (pending != null) pending.waiters.add(done);
        else if (view.isAttachedToWindow() && view.isShown()) new Removal(view, done).start();
        else done.run();
    }

    // The disposal channel can arrive before onEndFrame starts the root handoff.
    private static final class Removal implements Runnable {
        final View view;
        final Runnable check = this::check;
        Runnable done;

        Removal(View view, Runnable done) { this.view = view; this.done = done; }

        void start() {
            view.postDelayed(this, 250);
            check();
        }

        void check() {
            if (done == null) return;
            Pending pending = pendingFrame(view);
            if (pending != null) pending.waiters.add(this);
            else if (!view.isAttachedToWindow() || !view.isShown()) run();
            else view.postOnAnimation(check);
        }

        @Override public void run() {
            Runnable ready = done;
            done = null;
            view.removeCallbacks(this);
            view.removeCallbacks(check);
            if (ready != null) ready.run();
        }
    }

    public static boolean isPending(FlutterView root) {
        return pendingFrame(root) != null;
    }

    private static Pending pendingFrame(View view) {
        if (view == null) return null;
        while (!(view instanceof FlutterView) && view.getParent() instanceof View) {
            view = (View) view.getParent();
        }
        if (view instanceof FlutterView) {
            FlutterView root = (FlutterView) view;
            for (int i = 0; i < root.getChildCount(); i++) {
                View child = root.getChildAt(i);
                if (child instanceof FlutterTextureView) {
                    TextureView.SurfaceTextureListener listener =
                            ((TextureView) child).getSurfaceTextureListener();
                    if (listener instanceof Pending && ((Pending) listener).callback != null) {
                        return (Pending) listener;
                    }
                }
            }
        }
        return null;
    }

    public static void awaitFrame(FlutterRenderer renderer, FlutterUiDisplayListener callback,
                                 FlutterView root) {
        for (int i = 0; i < root.getChildCount(); i++) {
            View child = root.getChildAt(i);
            if (child instanceof FlutterTextureView && ((TextureView) child).isAvailable()) {
                TextureView texture = (TextureView) child;
                TextureView.SurfaceTextureListener delegate = texture.getSurfaceTextureListener();
                if (delegate instanceof Pending) {
                    ((Pending) delegate).cancel();
                    delegate = texture.getSurfaceTextureListener();
                }
                new Pending(root, texture, delegate, callback).start();
                return;
            }
        }
        renderer.addIsDisplayingFlutterUiListener(callback);
    }

    private static final class Pending implements TextureView.SurfaceTextureListener,
            View.OnAttachStateChangeListener, Runnable {
        final FlutterView root;
        final TextureView texture;
        final TextureView.SurfaceTextureListener delegate;
        final SurfaceTexture surface;
        final long timestamp;
        final Runnable checkFrame = this::checkFrame;
        final ArrayList<Runnable> waiters = new ArrayList<>();
        FlutterUiDisplayListener callback;

        Pending(FlutterView root, TextureView texture, TextureView.SurfaceTextureListener delegate,
                FlutterUiDisplayListener callback) {
            this.root = root;
            this.texture = texture;
            this.delegate = delegate;
            this.callback = callback;
            surface = texture.getSurfaceTexture();
            timestamp = surface.getTimestamp();
        }

        void start() {
            texture.setSurfaceTextureListener(this);
            root.addOnAttachStateChangeListener(this);
            root.postDelayed(this, 250);
        }

        void stopWaiting() {
            callback = null;
            root.removeCallbacks(this);
            root.removeCallbacks(checkFrame);
            root.removeOnAttachStateChangeListener(this);
            if (texture.getSurfaceTextureListener() == this) {
                texture.setSurfaceTextureListener(delegate);
            }
        }

        void completeWaiters() {
            for (Runnable done : waiters) done.run();
            waiters.clear();
        }

        void cancel() {
            stopWaiting();
            completeWaiters();
        }

        @Override public void run() {
            FlutterUiDisplayListener ready = callback;
            stopWaiting();
            try {
                if (ready != null && root.isAttachedToWindow()) ready.onFlutterUiDisplayed();
            } finally {
                completeWaiters();
            }
        }

        @Override public void onSurfaceTextureUpdated(SurfaceTexture value) {
            if (delegate != null) delegate.onSurfaceTextureUpdated(value);
            if (callback != null && value == surface) {
                // RenderThread may latch the new timestamp after this drawing callback.
                root.removeCallbacks(checkFrame);
                root.postOnAnimation(checkFrame);
            }
        }

        private void checkFrame() {
            if (callback == null) return;
            if (surface.getTimestamp() != timestamp) run();
            else root.postOnAnimation(checkFrame);
        }

        @Override public void onSurfaceTextureAvailable(SurfaceTexture value, int width, int height) {
            if (delegate != null) delegate.onSurfaceTextureAvailable(value, width, height);
        }

        @Override public void onSurfaceTextureSizeChanged(SurfaceTexture value, int width, int height) {
            if (delegate != null) delegate.onSurfaceTextureSizeChanged(value, width, height);
        }

        @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture value) {
            cancel();
            return delegate == null || delegate.onSurfaceTextureDestroyed(value);
        }

        @Override public void onViewAttachedToWindow(View view) {}
        @Override public void onViewDetachedFromWindow(View view) { cancel(); }
    }
}
