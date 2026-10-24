package com.example.piliplus.official;

public final class OfficialRetainedPlaybackCheck {
    public static void main(String[] args) {
        boolean assertions = false;
        assert assertions = true;
        if (!assertions) throw new IllegalStateException("Run with assertions enabled");
        var state = new OfficialRetainedPlayback();
        assert !state.observe(0, 1000, 10, 10, 1, true);
        assert !state.observe(599, 1000, 10, 10, 1, true);
        assert state.observe(600, 1000, 10, 10, 1, true);
        assert state.position() == 1000;
        assert !state.resume(100, 2, 10, true);
        assert !state.resume(100, 1, 9, true);
        assert !state.resume(100, 1, 10, false);
        assert state.resume(100, 1, 10, true);
        assert !state.outputReady(200, 1, 10, 150, true);
        assert !state.outputReady(200, 1, 11, 100, true);
        assert !state.outputReady(200, 1, 11, 201, true);
        assert !state.outputReady(200, 2, 11, 150, true);
        assert !state.outputReady(200, 1, 11, 150, false);
        assert state.outputReady(200, 1, 11, 150, true);
        assert !state.resumeExpired(2_000_000_099L);
        assert state.resumeExpired(2_000_000_100L);
        assert !state.observe(700, 1100, 11, 11, 1, true);
        assert !state.observe(1300, 1100, 11, 11, 1, false);
        assert state.position() == -1;
        assert !state.observe(1400, 1100, 11, 11, 1, true);
        assert !state.observe(1500, 1100, 11, 11, 2, true);
        assert !state.observe(1000, 1100, 11, 11, 2, true);
        assert state.observe(1600, 1100, 11, 11, 2, true);
        assert !state.observe(1700, 1100, 11, -1, 2, true);
        assert !state.resume(2000, 2, 11, true);
        System.out.println("PASS settled pause, timestamp advancement, stale/future clocks, route change and fallback deadline");
    }
}
