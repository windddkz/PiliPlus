package com.example.piliplus.official;

import android.app.Service;
import android.content.Intent;
import android.content.Context;
import android.os.*;
import android.view.Surface;

/** Non-exported, bound service; all native calls are serialized off the Binder/UI thread. */
public class OfficialPlaybackService extends Service {
    public static final int COMMAND = 1, EVENT = 2, REPLY = 3, TERMINATE = 4, TERMINATE_IDLE = 5;
    private HandlerThread thread;
    private Handler worker;
    private OfficialRuntime runtime;
    private Messenger client;
    private Surface surface;
    private volatile long session;
    private volatile IBinder owner;
    private final IBinder.DeathRecipient ownerDeath =
            () -> android.os.Process.killProcess(android.os.Process.myPid());

    private final Messenger inbox = new Messenger(new Handler(Looper.getMainLooper(), message -> {
        if (message.what == TERMINATE_IDLE) {
            if (owner == null)
                android.os.Process.killProcess(android.os.Process.myPid());
            return true;
        }
        if (message.what == TERMINATE) {
            if (owner != null && message.replyTo != null
                    && owner.equals(message.replyTo.getBinder()))
                android.os.Process.killProcess(android.os.Process.myPid());
            return true;
        }
        if (message.what != COMMAND || message.replyTo == null)
            return true;
        Bundle data = message.getData();
        if (owner != null && owner.equals(message.replyTo.getBinder())
                && session == data.getLong("session")) {
            String op = data.getString("op", "");
            // Native release can join an IO callback; unblock it before queuing release.
            if (op.equals("close") || op.equals("open") || op.equals("park")
                    || op.equals("releaseMedia"))
                runtime.cancelResourceRefresh();
            if (op.equals("cancelResourceRefresh")) {
                runtime.cancelResourceRefresh();
                Bundle reply = new Bundle();
                reply.putBoolean("ok", true);
                send(REPLY, message.arg1, reply);
                return true;
            }
            if (op.equals("resourceUpdate")) {
                Bundle reply = new Bundle();
                reply.putBoolean("ok", runtime.resourceUpdate(data));
                reply.putString("error", "stale_resource_request");
                send(REPLY, message.arg1, reply);
                return true;
            }
        }
        Message copy = Message.obtain(message);
        worker.post(() -> dispatch(copy));
        return true;
    }));

    @Override
    public void onCreate() {
        super.onCreate();
        thread = new HandlerThread("official-player-control");
        thread.start();
        worker = new Handler(thread.getLooper());
        runtime = new OfficialRuntime(
                runtimeContext(), worker, event -> send(EVENT, 0, event), mediaCacheBudget(), runtimeFilesDir(), preloadCapacity());
    }
    protected java.io.File runtimeFilesDir() { return runtimeContext().getFilesDir(); }
    protected Context runtimeContext() { return getApplicationContext(); }
    protected int preloadCapacity() { return OfficialPlaybackBudget.preloads(0, 3); }
    protected long mediaCacheBudget() { return OfficialMediaCache.TOTAL_BYTES; }
    @Override
    public IBinder onBind(Intent intent) {
        return inbox.getBinder();
    }

    private void send(int what, int id, Bundle data) {
        if (client == null)
            return;
        data.putLong("session", session);
        Message m = Message.obtain(null, what, id, 0);
        m.setData(data);
        try {
            client.send(m);
        } catch (RemoteException e) {
            android.os.Process.killProcess(android.os.Process.myPid());
        }
    }
    private void setSurface(Surface next) throws Exception {
        runtime.surface(next);
        if (surface != null)
            surface.release();
        surface = next;
    }
    private void dispatch(Message message) {
        Bundle data = message.getData();
        data.setClassLoader(getClassLoader());
        String op = data.getString("op", "");
        if (android.util.Log.isLoggable("PiliFrames", android.util.Log.DEBUG))
            android.util.Log.d("PiliStartup", "worker_command=" + op
                    + " session=" + data.getLong("session") + " load=" + data.getLong("load"));
        try {
            if (owner == null) {
                if (!op.equals("create") || data.getLong("session") <= 0)
                    throw new IllegalArgumentException("Create first");
                session = data.getLong("session");
                client = message.replyTo;
                owner = client.getBinder();
                owner.linkToDeath(ownerDeath, 0);
            } else if (!owner.equals(message.replyTo.getBinder())
                    || session != data.getLong("session")) {
                throw new SecurityException("Stale session");
            }
            String preloadState = null;
            String cacheTransfer = null;
            String cacheTransferState = null;
            Boolean cacheTransferred = null;
            Boolean preloadAvailable = null;
            Bundle retention = null;
            Long position = null;
            switch (op) {
                case "create":
                    break;
                case "warmUp":
                    runtime.warmUp();
                    break;
                case "preload":
                    preloadState = runtime.preload(data);
                    break;
                case "preloadControl":
                    runtime.enablePreloads(data.getBoolean("enabled"),
                            data.getStringArrayList("candidates"), data.getInt("priorityCount", 6));
                    break;
                case "preloadPlayback":
                    runtime.preloadPlayback(data.getBoolean("allowed"), data.getInt("parallelism", 1));
                    break;
                case "preloadAvailable":
                    preloadAvailable = runtime.preloadAvailable(data);
                    break;
                case "cacheReserve":
                    cacheTransfer = runtime.reserveCacheTransfer(data);
                    break;
                case "cacheExport":
                    cacheTransferState = runtime.exportCacheTransferState(data, data.getString("cacheTransfer"));
                    cacheTransferred = "transferred".equals(cacheTransferState);
                    break;
                case "cacheAccept":
                case "cacheCancel":
                    cacheTransferred = runtime.finishCacheTransfer(
                            data, data.getString("cacheTransfer"), op.equals("cacheAccept"));
                    break;
                case "open":
                    runtime.open(data, data.getBoolean("awaitOutput") ? null : surface);
                    break;
                case "park":
                    boolean parked = runtime.park(data.getLong("load", -1));
                    if (parked && surface != null) {
                        surface.release();
                        surface = null;
                    }
                    retention = runtime.retainedState();
                    retention.putBoolean("accepted", parked);
                    break;
                case "retainedState":
                    retention = runtime.retainedState();
                    break;
                case "restoreRetained":
                    retention = new Bundle();
                    retention.putBoolean("restored", runtime.restoreRetained(
                            data, data.getBoolean("awaitOutput") ? null : surface));
                    break;
                case "surface":
                    runtime.outputWindow(data);
                    setSurface(data.getParcelable("surface"));
                    break;
                case "play":
                    runtime.play(true);
                    break;
                case "position":
                    position = runtime.position(data.getLong("load", -1));
                    break;
                case "pause":
                    runtime.play(false);
                    break;
                case "pauseForCapture": {
                    final long captureSession = session;
                    final int request = message.arg1;
                    runtime.pauseForCapture(data.getLong("load", -1), paused -> {
                        if (session != captureSession || owner == null) return;
                        Bundle reply = new Bundle();
                        reply.putBoolean("ok", paused);
                        if (!paused) reply.putString("error", "capture_pause_unconfirmed");
                        send(REPLY, request, reply);
                    });
                    return;
                }
                case "probeEndpoint":
                    runtime.testEndpoint(data.getInt("endpoint"));
                    break;
                case "mirror":
                    runtime.mirror(data);
                    break;
                case "viewport":
                    runtime.viewport(data);
                    break;
                case "resize":
                    runtime.outputWindow(data);
                    runtime.resize();
                    break;
                case "windowQuality":
                    runtime.windowQuality(data);
                    break;
                case "videoControl":
                    runtime.videoControl(data);
                    break;
                case "seek":
                    runtime.seek(data.getLong("position", -1));
                    break;
                case "screenshot": {
                    final long captureSession = session;
                    final int request = message.arg1;
                    runtime.screenshot(data.getLong("load", -1), path -> {
                        if (session != captureSession || owner == null) {
                            if (path != null)
                                new java.io.File(path).delete();
                            return;
                        }
                        Bundle capture = new Bundle();
                        capture.putBoolean("ok", true);
                        capture.putString("screenshot", path);
                        send(REPLY, request, capture);
                    });
                    return;
                }
                case "speed":
                    runtime.speed(data.getFloat("speed", Float.NaN));
                    break;
                case "volume":
                    runtime.volume(data.getFloat("volume", Float.NaN));
                    break;
                case "resetMedia": {
                    final long resetSession = session;
                    final int request = message.arg1;
                    runtime.resetMedia().whenComplete((ignored, error) -> {
                        if (session != resetSession || owner == null) return;
                        Bundle reply = new Bundle();
                        try {
                            runtime.outputWindow(new Bundle());
                            setSurface(null);
                            reply.putBoolean("ok", error == null);
                        } catch (Exception cleanup) {
                            reply.putBoolean("ok", false);
                        }
                        if (!reply.getBoolean("ok")) reply.putString("error", "player_reset_failed");
                        send(REPLY, request, reply);
                    });
                    return;
                }
                case "releaseMedia":
                case "close":
                    runtime.close();
                    runtime.outputWindow(new Bundle());
                    setSurface(null);
                    break;
                default:
                    throw new IllegalArgumentException("Unknown operation");
            }
            Bundle reply = new Bundle();
            reply.putBoolean("ok", true);
            reply.putInt("pid", android.os.Process.myPid());
            if (op.equals("cacheReserve")) reply.putString("cacheTransfer", cacheTransfer);
            if (cacheTransferState != null) reply.putString("cacheTransferState", cacheTransferState);
            if (cacheTransferred != null) reply.putBoolean("cacheTransferred", cacheTransferred);
            if (preloadAvailable != null) reply.putBoolean("preloadAvailable", preloadAvailable);
            if (retention != null) reply.putBundle("retention", retention);
            if (position != null) reply.putLong("position", position);
            if (preloadState != null)
                reply.putString("preloadState", preloadState);
            if (op.equals("warmUp"))
                reply.putStringArrayList("videoCodecs", runtime.preferredVideoCodecs());
            send(REPLY, message.arg1, reply);
            if (op.equals("close")) {
                owner.unlinkToDeath(ownerDeath, 0);
                owner = null;
                client = null;
                session = 0;
            }
        } catch (Throwable error) {
            Throwable cause = error;
            while (cause instanceof java.lang.reflect.InvocationTargetException
                    && cause.getCause() != null)
                cause = cause.getCause();
            if (com.example.piliplus.BuildConfig.DEBUG) {
                if (cause instanceof LinkageError)
                    android.util.Log.e("PiliPlusOfficial", "Runtime class linkage failed", cause);
                else {
                    android.util.Log.e("PiliPlusOfficial",
                            "Command " + op + " failed: " + cause.getClass().getName());
                    for (StackTraceElement frame : cause.getStackTrace())
                        android.util.Log.e("PiliPlusOfficial", frame.toString());
                }
            }
            Bundle reply = new Bundle();
            reply.putBoolean("ok", false);
            reply.putString("error", runtime.failureCode(op, cause));
            // Reply to the caller directly; a stale caller must not receive another session's events.
            reply.putLong("session", data.getLong("session"));
            Message out = Message.obtain(null, REPLY, message.arg1, 0);
            out.setData(reply);
            try {
                message.replyTo.send(out);
            } catch (RemoteException ignored) {
            }
        } finally {
            message.recycle();
        }
    }
    @Override
    public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        // UI_HIDDEN reports visibility, not memory pressure.
        if (level != TRIM_MEMORY_UI_HIDDEN && level >= TRIM_MEMORY_RUNNING_LOW && worker != null)
            worker.post(() -> {
                try {
                    runtime.trimPreloads();
                } catch (Exception ignored) { /* The existing ownership timeout remains active. */
                }
            });
    }
    @Override
    public boolean onUnbind(Intent intent) {
        // No client remains to own native audio; a stuck release must not outlive its owner.
        android.os.Process.killProcess(android.os.Process.myPid());
        return false;
    }
    @Override
    public void onDestroy() {
        if (worker != null)
            worker.post(() -> {
                try {
                    runtime.release();
                } catch (Exception ignored) {
                }
                try {
                    runtime.outputWindow(new Bundle());
                } catch (Exception ignored) {
                }
                if (surface != null)
                    surface.release();
                thread.quitSafely();
            });
        super.onDestroy();
    }
}
