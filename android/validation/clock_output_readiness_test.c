#include <assert.h>
#include <stdint.h>
#include <pthread.h>
#include <string.h>
#define FIELD(p, o, T) (*(T *)((char *)(p) + (o)))
typedef struct { int64_t frames, now, drift; unsigned char flags[8]; } ClockEstimate;
#include "../official_audio/clock_output_readiness.h"
static uint64_t state[17];
static ClockEstimate sample;
static void observe(int anchored, int moving, int64_t now, int64_t previous) {
    sample.flags[1] = moving;
    observe_output_clock(state, &sample, now, previous, 1004, 1000000, anchored);
}
static void *other_thread(void *unused) {
    (void)unused;
    assert(end_output_clock_read() == 0);
    begin_output_clock_read();
    observe(1, 1, 1100000, 2857);
    assert(end_output_clock_read() == 0);
    return NULL;
}
int main(void) {
    FIELD(state, 8, int) = 44100;
    FIELD(state, 0x18, int64_t) = 500000;
    FIELD(state, 0x38, unsigned char) = 1;
    observe(0, 0, 1000000, 2857);
    assert(end_output_clock_read() == 0);
    begin_output_clock_read();
    observe(0, 0, 1000000, 2857);
    assert(end_output_clock_read() == 500000);
    assert(end_output_clock_read() == 0);
    begin_output_clock_read();
    observe(1, 0, 1100000, 2857);
    assert(end_output_clock_read() == 500000);
    begin_output_clock_read();
    observe(1, 1, 1004517, 2857); // Recorded lower anchor still trails the previous estimate.
    assert(end_output_clock_read() == 500000);
    begin_output_clock_read();
    observe(1, 1, 1100000, 2857);
    assert(end_output_clock_read() == 0);
    begin_output_clock_read();
    observe(1, 1, INT64_MAX, 2857);
    assert(end_output_clock_read() == 0);
    begin_output_clock_read();
    observe(1, 1, 999999, 2857);
    assert(end_output_clock_read() == 500000);
    FIELD(state, 0x38, unsigned char) = 0;
    begin_output_clock_read();
    observe(0, 0, 1000000, 2857);
    assert(end_output_clock_read() == 0);
    FIELD(state, 0x38, unsigned char) = 1;
    begin_output_clock_read();
    observe(1, 0, 1000000, 2857);
    pthread_t thread;
    assert(pthread_create(&thread, NULL, other_thread, NULL) == 0);
    assert(pthread_join(thread, NULL) == 0);
    assert(end_output_clock_read() == 500000);
    begin_output_clock_read();
    observe(1, 0, 1000000, 2857);
    observe(1, 1, 1100000, 2857);
    assert(end_output_clock_read() == 500000);
    begin_output_clock_read();
    assert(end_output_clock_read() == 0); // A query without an audio estimate keeps the existing path.
}
