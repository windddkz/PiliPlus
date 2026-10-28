package dev.piliplus.dspbridge;

/** Loaded beside the hash-locked original runtime in its dedicated player process. */
public final class DspBridge {
    static {
        System.loadLibrary("piliplus_audio_dsp");
        System.loadLibrary("piliplus_audio_graph");
    }
    public static native String registerDsp();
    public static native void installMediaInspection();
    public static native void installMediaCache(String directory);
    public static native void installFirstSeek();
    public static native void installMediaDash();
    public static native void installMediaSwitch();
    public static native void installMediaAdaptive();
    public static native int chooseStartup(int origin, int low, int high, int[] ids, long[] rates);
    public static native void installNetworkRead(boolean enabled);
    public static native void installTlsCrypto();
    public static native int classifyHdr(long nativeItem);
    public static native void interruptPreload(long nativeItem);
    public static native void startGraphAdapter(boolean loudnessEnabled, double gainDb,
            boolean diagnostics, boolean prefill, boolean videoDiagnostics);
    public static native void deferInitialPreview(boolean defer);
    public static native String getGraphState();
    public static native void beginOutputClockRead();
    public static native long endOutputClockRead();
    public static native Object getAudioTrack();
    public static native Object getVideoCodec();
    public static native void clearVideoCodec();
    public static native String getOutputState();
    public static native int finishVideoTrace(String path);
    public static native String finishGraphAdapter();
    public static native void startDspRoute(int endpoint, int virtualizer, boolean hardwareDolby);
    public static native void updateDspEndpoint(int endpoint);
    public static native String getDspState();
    public static native String finishDspRoute();
}
