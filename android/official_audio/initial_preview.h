// One owned player is active; release joins its native callbacks before another item is selected.
static int initial_preview_deferred;
static void (*preview_duration)(int64_t *, int64_t, int);
static void (*preview_message)(void *, int, int64_t);
static void request_preview(void *owner, uintptr_t caller) {
    if (caller == base + 0x11c76c &&
        __atomic_load_n(&initial_preview_deferred, __ATOMIC_ACQUIRE))
        return;
    void *looper = FIELD(owner, 0x10, void *);
    if (!looper)
        return;
    ptrdiff_t offset = FIELD(FIELD(looper, 0, void *), -0x18, ptrdiff_t);
    int64_t delay;
    preview_duration(&delay, 0, 2);
    preview_message((char *)looper + offset, 4, delay);
}
static void initial_preview(void *owner) {
    request_preview(owner, (uintptr_t)__builtin_return_address(0));
}
static int replace_initial_preview(int install) {
    uintptr_t *slot = (uintptr_t *)(base + 0x2d8ac8);
    uintptr_t expected = install ? 0 : (uintptr_t)initial_preview;
    uintptr_t next = install ? (uintptr_t)initial_preview : 0;
    if (!__atomic_compare_exchange_n(slot, &expected, next, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE))
        return -1;
    preview_duration = (void (*)(int64_t *, int64_t, int))(base + 0x1f5af4);
    preview_message = (void (*)(void *, int, int64_t))(base + 0x1f1904);
    __atomic_store_n(&initial_preview_deferred, 0, __ATOMIC_RELEASE);
    return 0;
}
