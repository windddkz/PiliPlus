package com.example.piliplus.official;

import android.annotation.TargetApi;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.ColorSpace;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.hardware.DataSpace;
import android.hardware.HardwareBuffer;
import android.os.Build;
import android.view.SurfaceControl;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import java.util.function.Consumer;

/** Retained HDR pixels use their own PQ layer, like the live HDR output. */
@TargetApi(34)
final class OfficialHdrFrame implements SurfaceHolder.Callback {
    static Bitmap bitmap(int width, int height, boolean hdr) {
        return hdr && Build.VERSION.SDK_INT >= 34
                ? Bitmap.createBitmap(width, height, Bitmap.Config.RGBA_F16, false,
                        ColorSpace.get(ColorSpace.Named.BT2020_PQ))
                : Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
    }

    static boolean isHdr(Bitmap bitmap) {
        return Build.VERSION.SDK_INT >= 34 && bitmap.getConfig() == Bitmap.Config.RGBA_F16
                && ColorSpace.get(ColorSpace.Named.BT2020_PQ).equals(bitmap.getColorSpace());
    }

    private final SurfaceView view;
    private final Consumer<Bitmap> fallback;
    private SurfaceControl layer;
    private Bitmap frame;

    OfficialHdrFrame(SurfaceView view, Consumer<Bitmap> fallback) {
        this.view = view;
        this.fallback = fallback;
        view.getHolder().addCallback(this);
    }

    void show(Bitmap bitmap) {
        frame = bitmap;
        update();
    }

    private void update() {
        if (frame == null || !view.getHolder().getSurface().isValid()
                || view.getWidth() <= 0 || view.getHeight() <= 0) return;
        Bitmap canvasBitmap = null, hardware = null;
        try {
            SurfaceControl parent = view.getSurfaceControl();
            if (parent == null || !parent.isValid()) return;
            float downscale = Math.min(1f, 640f / Math.max(view.getWidth(), view.getHeight()));
            int width = Math.max(1, Math.round(view.getWidth() * downscale));
            int height = Math.max(1, Math.round(view.getHeight() * downscale));
            canvasBitmap = bitmap(width, height, true);
            Canvas canvas = new Canvas(canvasBitmap);
            canvas.drawColor(Color.BLACK);
            float scale = Math.min((float) width / frame.getWidth(), (float) height / frame.getHeight());
            float w = frame.getWidth() * scale, h = frame.getHeight() * scale;
            canvas.drawBitmap(frame, null, new RectF((width - w) / 2, (height - h) / 2,
                    (width + w) / 2, (height + h) / 2), new Paint(Paint.FILTER_BITMAP_FLAG));
            hardware = canvasBitmap.copy(Bitmap.Config.HARDWARE, false);
            if (hardware == null) throw new IllegalStateException("HDR hardware copy unavailable");
            if (layer == null)
                layer = new SurfaceControl.Builder().setName("PiliPlus retained HDR frame").build();
            try (HardwareBuffer buffer = hardware.getHardwareBuffer();
                    SurfaceControl.Transaction transaction = new SurfaceControl.Transaction()) {
                transaction.setBuffer(layer, buffer).setDataSpace(layer, DataSpace.DATASPACE_BT2020_PQ)
                        .reparent(layer, parent).setLayer(layer, 2).setVisibility(layer, true)
                        .setGeometry(layer, new Rect(0, 0, width, height),
                                new Rect(0, 0, view.getWidth(), view.getHeight()), 0).apply();
            }
        } catch (RuntimeException error) {
            Bitmap failed = frame;
            clear();
            OfficialVideoFrames.trace("HDR retained layer unavailable: " + error.getClass().getSimpleName());
            if (failed != null) fallback.accept(failed);
        } finally {
            if (hardware != null) hardware.recycle();
            if (canvasBitmap != null) canvasBitmap.recycle();
        }
    }

    private void releaseLayer() {
        if (layer == null) return;
        try (SurfaceControl.Transaction transaction = new SurfaceControl.Transaction()) {
            transaction.setVisibility(layer, false).reparent(layer, null).apply();
        } finally {
            layer.release();
            layer = null;
        }
    }

    void clear() { frame = null; releaseLayer(); }
    void close() { clear(); view.getHolder().removeCallback(this); }
    @Override public void surfaceCreated(SurfaceHolder holder) { update(); }
    @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) { update(); }
    @Override public void surfaceDestroyed(SurfaceHolder holder) { releaseLayer(); }
}
