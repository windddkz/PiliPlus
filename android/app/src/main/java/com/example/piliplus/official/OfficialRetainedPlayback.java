package com.example.piliplus.official;

/** Retention requires a settled pause; resuming requires new audio output from the same track. */
final class OfficialRetainedPlayback {
    private long settledSince = -1, position = -1, head = -1, frames = -1;
    private int session = -1;
    private boolean settled;
    private long resumedAt = -1, resumedFrames = -1;

    boolean observe(long now, long nextPosition, long nextHead, long nextFrames,
            int nextSession, boolean stopped) {
        // A paused seek flushes audio before its first timestamp exists.
        if (!stopped || nextPosition < 0 || nextHead < 0 || nextFrames < -1
                || (nextFrames == -1 && nextHead != 0) || nextSession <= 0) {
            settledSince = -1;
            settled = false;
            return false;
        }
        if (settledSince < 0 || now < settledSince || position != nextPosition
                || head != nextHead || frames != nextFrames || session != nextSession) {
            settledSince = now;
            position = nextPosition;
            head = nextHead;
            frames = nextFrames;
            session = nextSession;
        }
        settled = now - settledSince >= 600;
        return settled;
    }

    long position() { return settled ? position : -1; }

    boolean resume(long nowNanos, int currentSession, long currentFrames, boolean timestampValid) {
        if (!settled || currentSession != session
                || (!timestampValid && frames != -1)
                || (timestampValid && currentFrames < Math.max(0, frames)))
            return false;
        resumedAt = nowNanos;
        resumedFrames = timestampValid ? currentFrames : 0;
        return true;
    }

    boolean outputReady(long nowNanos, int currentSession, long currentFrames,
            long timestampNanos, boolean valid) {
        return resumedAt >= 0 && currentSession == session && valid
                && currentFrames > resumedFrames && timestampNanos > resumedAt
                && timestampNanos <= nowNanos;
    }

    boolean resumeExpired(long nowNanos) {
        return resumedAt >= 0 && nowNanos - resumedAt >= 2_000_000_000L;
    }
}
