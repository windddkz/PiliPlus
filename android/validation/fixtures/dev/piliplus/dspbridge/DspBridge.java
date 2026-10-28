package dev.piliplus.dspbridge;

/** Only used by the isolated Runtime callback checks, never packaged in the app. */
public final class DspBridge {
    public static volatile android.media.MediaCodec videoCodec;
    public static volatile int codecReads;
    public static android.media.MediaCodec getVideoCodec() { codecReads++; return videoCodec; }
    public static void clearVideoCodec() { videoCodec = null; }
    public static android.media.AudioTrack getAudioTrack() { return null; }
    public static volatile long waitUs;
    public static volatile int begins, ends;
    private static final ThreadLocal<Boolean> reading = ThreadLocal.withInitial(() -> false);
    public static void beginOutputClockRead() {
        if (reading.get()) throw new AssertionError("Clock observation was not closed");
        reading.set(true);
        begins++;
    }
    public static long endOutputClockRead() {
        if (!reading.get()) throw new AssertionError("Clock observation was not opened");
        reading.set(false);
        ends++;
        return waitUs;
    }
    public static boolean initialPreviewDeferred;
    public static void deferInitialPreview(boolean value) { initialPreviewDeferred = value; }
    public static String finishGraphAdapter() { return "{\"restored\":true}"; }
}
