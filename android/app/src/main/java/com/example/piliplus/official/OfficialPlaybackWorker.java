package com.example.piliplus.official;

import android.app.Application;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.SharedPreferences;
import java.io.File;
import java.io.IOException;

/** Each native process owns its playback state, preferences and cache leases. */
public abstract class OfficialPlaybackWorker extends OfficialPlaybackService {
    private final int slot;
    protected OfficialPlaybackWorker(int slot) { this.slot = slot; }
    public static final class First extends OfficialPlaybackWorker {
        public First() { super(0); }
    }
    public static final class Second extends OfficialPlaybackWorker {
        public Second() { super(1); }
    }
    public static final class Third extends OfficialPlaybackWorker {
        public Third() { super(2); }
    }
    public static final class Fourth extends OfficialPlaybackWorker {
        public Fourth() { super(3); }
    }
    private static final class ScopedApplication extends Application {
        ScopedApplication(Context context) { attachBaseContext(context); }
        @Override public Context getApplicationContext() { return this; }
    }
    @Override protected long mediaCacheBudget() {
        return OfficialPlaybackBudget.diskBytes(slot, OfficialPlaybackBudget.slots(this));
    }
    @Override protected int preloadCapacity() {
        return OfficialPlaybackBudget.preloads(slot, OfficialPlaybackBudget.slots(this));
    }
    @Override protected File runtimeFilesDir() {
        try {
            // Preserve the canonical loader paths used by isolated workers.
            return getApplicationContext().getFilesDir().getCanonicalFile();
        } catch (IOException error) { throw new IllegalStateException("Invalid shared runtime directory", error); }
    }
    @Override protected Context runtimeContext() {
        Context base = getApplicationContext();
        return new ScopedApplication(new ContextWrapper(base) {
            private File directory(File root, String kind) {
                try {
                    File path = new File(root.getCanonicalFile(), "official-slots/" + slot + "/" + kind);
                    if (!path.getCanonicalFile().equals(path)
                            || (!path.isDirectory() && !path.mkdirs()))
                        throw new IOException("Invalid worker directory");
                    return path;
                } catch (IOException error) { throw new IllegalStateException(error); }
            }
            @Override public File getFilesDir() { return directory(base.getFilesDir(), "files"); }
            @Override public File getCacheDir() {
                // Slot zero adopts the existing cache; other workers own isolated directories.
                return slot == 0 ? base.getCacheDir() : directory(base.getCacheDir(), "cache");
            }
            @Override public File getCodeCacheDir() { return directory(base.getCodeCacheDir(), "code"); }
            @Override public SharedPreferences getSharedPreferences(String name, int mode) {
                return base.getSharedPreferences("official_slot_" + slot + "_" + name, mode);
            }
        });
    }
}
