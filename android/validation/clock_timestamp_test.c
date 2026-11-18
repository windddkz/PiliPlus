#include <assert.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>
#include <sys/mman.h>
#include <stdarg.h>
#define ANDROID_LOG_INFO 4
#define ANDROID_LOG_WARN 5
static uintptr_t base;
static uint32_t drift_instruction = 0xd503201f;
static void *field_address(void *p, size_t offset) {
    uintptr_t address = (uintptr_t)p + offset;
    return address == base + 0x18b488 ? (void *)&drift_instruction : (void *)address;
}
#define FIELD(p, o, T) (*(T *)field_address((void *)(p), (o)))
static int log_count, trace_level, reject, native_valid;
static char trace_text[1024];
static uint64_t monotonic_ns(void) { return 2000000000; }
static int __android_log_print(int level, const char *tag, const char *format, ...) {
    ++log_count;
    if (!strcmp(tag, "PiliClockTrace")) {
        trace_level = level;
        va_list args;
        va_start(args, format);
        int length = vsnprintf(trace_text, sizeof trace_text, format, args);
        va_end(args);
        assert(length > 0 && (size_t)length < sizeof trace_text);
    }
    return 0;
}
static int patch_pair(uintptr_t *a, uintptr_t *b, const uintptr_t old[2], const uintptr_t next[2],
                      int (*protect)(void *, size_t, int)) {
    (void)a; (void)b; (void)old; (void)next; (void)protect;
    return 0;
}
#include "../official_audio/clock_adapter.h"
static _Alignas(16) unsigned char state[0x80];
static void timestamp(void *clock, int valid, int64_t frames, int64_t stamp, int64_t now) {
    assert(clock == state && stamp == 2000000 && now == 2000000);
    native_valid = valid;
    if (!valid || reject)
        ++FIELD(clock, 0x70, int64_t);
    else
        FIELD(clock, 0x60, int64_t) = frames;
}
static void setup(int diagnostics, int rejected) {
    memset(state, 0, sizeof state);
    clear_clock_resume();
    clock_diagnostics = diagnostics;
    reject = rejected;
    log_count = trace_level = native_valid = 0;
    trace_text[0] = 0;
}
int main(void) {
    (void)replace_clock_resume;
    (void)replace_clock_timestamp;
    (void)player_instructions_ready;
    (void)begin_output_clock_read;
    (void)end_output_clock_read;
    base = (uintptr_t)timestamp - 0x18b394;
    setup(0, 1);
    corrected_timestamp(state, 1, 528, 2000000, 2000000);
    assert(log_count == 0 && native_valid == 1 && FIELD(state, 0x70, int64_t) == 1);
    setup(1, 1);
    corrected_timestamp(state, 1, 528, 2000000, 2000000);
    assert(log_count == 1 && trace_level == ANDROID_LOG_WARN);
    assert(strstr(trace_text, "frames=528") && strstr(trace_text, "rebase=0"));
    setup(1, 0);
    FIELD(state, 0x70, int64_t) = 100;
    corrected_timestamp(state, 1, 528, 2000000, 2000000);
    assert(trace_level == ANDROID_LOG_INFO && FIELD(state, 0x60, int64_t) == 528);
    assert(FIELD(state, 0x70, int64_t) == 100);
    setup(1, 0);
    corrected_timestamp(state, 0, 528, 2000000, 2000000);
    assert(trace_level == ANDROID_LOG_INFO && native_valid == 0);
    setup(1, 0);
    corrected_timestamp(state, 1, 0, 2000000, 2000000);
    assert(trace_level == ANDROID_LOG_INFO && native_valid == 0);
    puts("PASS: rejected valid timestamps warn; accepted/invalid/zero timestamps stay verbose; diagnostics off emits nothing");
}
