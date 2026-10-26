package com.example.piliplus.official;

import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import com.example.piliplus.BuildConfig;
import io.flutter.plugin.common.MethodChannel;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import java.util.zip.*;

/** Private, bounded diagnostics; never serializes source bundles, headers or native memory. */
final class OfficialCrashReports {
    private static final int MAX_REPORTS = 10, MAX_BYTES = 256 * 1024;
    private static final ThreadPoolExecutor IO = new ThreadPoolExecutor(1, 1, 30,
            TimeUnit.SECONDS, new ArrayBlockingQueue<>(16));
    private final Context context;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ArrayDeque<String> timeline = new ArrayDeque<>();

    OfficialCrashReports(Context context) { this.context = context.getApplicationContext(); }

    void event(String kind, Map<String, Object> values) {
        StringBuilder line = new StringBuilder().append(SystemClock.elapsedRealtime())
                .append(' ').append(kind);
        for (String key : new String[]{"session", "load", "position", "duration", "playing",
                "buffering", "rate", "speed", "speedVerified", "speedPending", "speedError",
                "volume", "width", "height", "sampleRate", "channels", "outputSampleRate",
                "outputChannels", "outputEncoding", "actualRouteVerified", "actualRouteType",
                "route", "surfaceGeneration", "videoQuality"}) {
            Object value = values.get(key);
            if (value instanceof Number || value instanceof Boolean)
                line.append(' ').append(key).append('=').append(value);
        }
        for (String key : new String[]{"event", "stage", "error", "videoCodec", "audioCodec",
                "channelLayout", "loudnessMode", "loudnessState"}) {
            Object value = values.get(key);
            if (value instanceof String && ((String) value).matches("[a-zA-Z0-9_/-]{1,80}"))
                line.append(' ').append(key).append('=').append(value);
        }
        if (timeline.size() == 80) timeline.removeFirst();
        timeline.addLast(line.toString());
    }

    void record(int pid, long started, long session, long load, String reason) {
        final String history = String.join("\n", timeline);
        final long time = System.currentTimeMillis();
        try {
            IO.execute(() -> {
                StringBuilder report = new StringBuilder("Official player exit\n")
                        .append("timestamp_ms: ").append(time).append("\nsession: ").append(session)
                        .append("\nload: ").append(load).append("\npid: ").append(pid)
                        .append("\nversion: ").append(BuildConfig.VERSION_NAME).append('+').append(BuildConfig.VERSION_CODE)
                        .append("\ndevice: ").append(Build.MANUFACTURER).append(' ').append(Build.MODEL)
                        .append("\nandroid: ").append(Build.VERSION.RELEASE).append(" api=").append(Build.VERSION.SDK_INT)
                        .append("\nexit: ").append(reason).append("\n\nRecent controls/events\n").append(history);
                try {
                    ApplicationExitInfo exit = null;
                    // Binder death can arrive before ActivityManager publishes its exit record.
                    for (int attempt = 0; attempt < 4 && exit == null; attempt++) {
                        if (attempt > 0) Thread.sleep(500);
                        exit = findExit(pid, started);
                    }
                    if (exit == null) report.append("\nexit_record_unavailable\n");
                    else {
                        report.append("\nreason: ").append(exit.getReason()).append(" status: ").append(exit.getStatus())
                                .append("\nexit_timestamp_ms: ").append(exit.getTimestamp());
                        if (Build.VERSION.SDK_INT >= 31 && exit.getReason() == ApplicationExitInfo.REASON_CRASH_NATIVE) {
                            try (InputStream trace = exit.getTraceInputStream()) {
                                report.append('\n').append(trace == null ? "trace_unavailable" : OfficialCrashTrace.read(trace));
                            }
                        } else report.append("\nnative_trace_unavailable\n");
                    }
                } catch (Exception error) {
                    report.append("\ntrace_unavailable: ").append(error.getClass().getSimpleName());
                }
                try {
                    File directory = directory();
                    trim(MAX_REPORTS - 1);
                    byte[] bytes = OfficialCrashTrace.redact(report.toString()).getBytes(StandardCharsets.UTF_8);
                    try (OutputStream out = new FileOutputStream(new File(directory, time + "-" + session + ".txt"))) {
                        out.write(bytes, 0, Math.min(bytes.length, MAX_BYTES));
                    }
                } catch (IOException ignored) {
                    // Diagnostics must never block process recovery when storage is unavailable.
                }
            });
        } catch (RejectedExecutionException ignored) { }
    }

    private ApplicationExitInfo findExit(int pid, long started) {
        if (Build.VERSION.SDK_INT < 30 || pid <= 0) return null;
        ActivityManager manager = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
        String name = context.getPackageName() + ":official_player";
        for (ApplicationExitInfo exit : manager.getHistoricalProcessExitReasons(context.getPackageName(), pid, 4)) {
            String process = exit.getProcessName();
            if (exit.getPid() == pid && exit.getTimestamp() >= started
                    && (name.equals(process) || (name + "0").equals(process)
                            || (name + "1").equals(process) || (name + "2").equals(process))) return exit;
        }
        return null;
    }

    private File directory() throws IOException {
        File directory = new File(context.getFilesDir(), "official_crashes");
        if (!directory.isDirectory() && !directory.mkdirs()) throw new IOException("Cannot create report directory");
        return directory;
    }
    private File[] reports() throws IOException {
        File[] files = directory().listFiles((dir, name) -> name.matches("[0-9]+-[0-9]+\\.txt"));
        if (files == null) throw new IOException("Cannot list reports");
        Arrays.sort(files, Comparator.comparing(File::getName));
        return files;
    }
    private void trim(int keep) throws IOException {
        File[] files = reports();
        for (int i = 0; i < files.length - keep; i++)
            if (!files[i].delete()) throw new IOException("Cannot remove old report");
    }

    void exportOrClear(boolean clear, MethodChannel.Result result) {
        try {
            IO.execute(() -> {
                File archive = new File(context.getCacheDir(), "official-player-diagnostics.zip");
                try {
                    if (clear) {
                        trim(0);
                        File shared = new File(context.getCacheDir(), "share_plus/official-player-diagnostics.zip");
                        if (shared.exists() && !shared.delete()) throw new IOException("Cannot remove shared archive");
                        if (archive.exists() && !archive.delete()) throw new IOException("Cannot remove archive");
                        ui.post(() -> result.success(null));
                        return;
                    }
                    trim(MAX_REPORTS);
                    File[] files = reports();
                    if (files.length == 0) {
                        ui.post(() -> result.success(null));
                        return;
                    }
                    try (ZipOutputStream zip = new ZipOutputStream(new FileOutputStream(archive))) {
                        byte[] buffer = new byte[8192];
                        for (File file : files) {
                            zip.putNextEntry(new ZipEntry(file.getName()));
                            try (InputStream input = new FileInputStream(file)) {
                                int remaining = MAX_BYTES;
                                for (int n; remaining > 0 && (n = input.read(buffer, 0, Math.min(buffer.length, remaining))) != -1;) {
                                    zip.write(buffer, 0, n);
                                    remaining -= n;
                                }
                            }
                            zip.closeEntry();
                        }
                        zip.putNextEntry(new ZipEntry("runtime-manifest.json"));
                        try (InputStream input = context.getAssets().open("official_runtime/runtime-manifest.json")) {
                            int remaining = MAX_BYTES;
                            for (int n; remaining > 0 && (n = input.read(buffer, 0, Math.min(buffer.length, remaining))) != -1;) {
                                zip.write(buffer, 0, n);
                                remaining -= n;
                            }
                        }
                        zip.closeEntry();
                    }
                    ui.post(() -> result.success(archive.getAbsolutePath()));
                } catch (IOException error) {
                    archive.delete();
                    ui.post(() -> result.error("diagnostics_io", "Cannot access diagnostic files", null));
                }
            });
        } catch (RejectedExecutionException error) {
            result.error("diagnostics_busy", "Diagnostics busy; try again", null);
        }
    }
}
