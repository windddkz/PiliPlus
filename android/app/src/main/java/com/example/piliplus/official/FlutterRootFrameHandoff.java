package com.example.piliplus.official;

import android.graphics.SurfaceTexture;
import android.view.TextureView;
import android.view.View;
import io.flutter.embedding.android.FlutterTextureView;
import io.flutter.embedding.android.FlutterView;
import io.flutter.embedding.engine.renderer.FlutterRenderer;
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener;

/** Keeps the hybrid frame visible until the resumed root texture has new pixels. */
public final class FlutterRootFrameHandoff {
    private FlutterRootFrameHandoff() {}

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

        void cancel() {
            callback = null;
            root.removeCallbacks(this);
            root.removeCallbacks(checkFrame);
            root.removeOnAttachStateChangeListener(this);
            if (texture.getSurfaceTextureListener() == this) {
                texture.setSurfaceTextureListener(delegate);
            }
        }

        @Override public void run() {
            FlutterUiDisplayListener ready = callback;
            cancel();
            if (ready != null && root.isAttachedToWindow()) ready.onFlutterUiDisplayed();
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
