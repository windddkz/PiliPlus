// Observe the existing position query on its caller thread; never query or change the clock here.
static _Thread_local int output_clock_read_active;
static _Thread_local int64_t output_clock_wait_us;
static void begin_output_clock_read(void) {
    output_clock_wait_us = 0;
    output_clock_read_active = 1;
}
static int64_t end_output_clock_read(void) {
    int64_t wait = output_clock_wait_us;
    output_clock_read_active = 0;
    output_clock_wait_us = 0;
    return wait;
}
static void observe_output_clock(void *state, const ClockEstimate *out, int64_t now,
                                 int64_t previous, int64_t anchor, int64_t anchor_time,
                                 int anchored) {
    if (!output_clock_read_active || !FIELD(state, 0x38, unsigned char))
        return;
    int rate = FIELD(state, 8, int);
    if (rate <= 0)
        return;
    __int128 delta = (__int128)now - anchor_time;
    __int128 projected = anchor + (delta > 0 ? delta * rate / 1000000 : 0);
    if (anchored && out->flags[1] && projected >= previous)
        return;
    int64_t timeout = FIELD(state, 0x18, int64_t);
    if (timeout > output_clock_wait_us)
        output_clock_wait_us = timeout;
}
