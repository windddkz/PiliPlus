/* The holder lock owns the codec wrapper; a separate epoch fences cancelled observations. */
static pthread_mutex_t video_output_lock = PTHREAD_MUTEX_INITIALIZER;
static jobject video_output_codec;
static uint64_t video_output_epoch;
static int video_output_requested;

static void clear_video_codec(JNIEnv *env) {
    pthread_mutex_lock(&video_output_lock);
    ++video_output_epoch;
    __atomic_store_n(&video_output_requested, 0, __ATOMIC_RELEASE);
    jobject previous = video_output_codec;
    video_output_codec = NULL;
    pthread_mutex_unlock(&video_output_lock);
    if (previous) (*env)->DeleteGlobalRef(env, previous);
}
static void publish_video_codec(JNIEnv *env, jobject codec, uint64_t epoch) {
    pthread_mutex_lock(&video_output_lock);
    if (epoch == video_output_epoch) {
        jobject previous = video_output_codec;
        video_output_codec = codec;
        codec = previous;
    }
    pthread_mutex_unlock(&video_output_lock);
    if (codec) (*env)->DeleteGlobalRef(env, codec);
}
static int begin_video_codec_read(uint64_t *epoch) {
    if (!__atomic_load_n(&video_output_requested, __ATOMIC_ACQUIRE)) return 0;
    pthread_mutex_lock(&video_output_lock);
    int requested = __atomic_exchange_n(&video_output_requested, 0, __ATOMIC_ACQ_REL);
    *epoch = video_output_epoch;
    pthread_mutex_unlock(&video_output_lock);
    return requested;
}
static void observe_video_codec(void *frame, uint64_t epoch) {
    JNIEnv *env = output_env();
    if (!env || (*env)->ExceptionCheck(env)) return;
    jobject codec = NULL;
    void *holder = frame ? FIELD(frame, 0x80, void *) : NULL;
    if (holder) {
        ((void (*)(void *))(base + 0x26ac9c))((char *)holder + 0x40);
        void *callback = FIELD(holder, 0x30, void *);
        if (callback && FIELD(callback, 0x18, void *)
                && FIELD(FIELD(callback, 0, void *), 0x30, uintptr_t) == base + 0x1c60dc) {
            intptr_t adjustment = FIELD(callback, 0x10, intptr_t);
            void *object = (char *)FIELD(callback, 0x18, void *) + (adjustment >> 1);
            uintptr_t method = FIELD(callback, 8, uintptr_t);
            if (adjustment & 1) method = FIELD(FIELD(object, 0, void *), method, uintptr_t);
            if (method == base + 0x1c345c) {
                void *wrapper = FIELD(object, 0x38, void *);
                jobject borrowed = wrapper ? FIELD(wrapper, 0x10, jobject) : NULL;
                if (borrowed) codec = (*env)->NewGlobalRef(env, borrowed);
            }
        }
        ((void (*)(void *))(base + 0x26ad34))((char *)holder + 0x40);
    }
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    publish_video_codec(env, codec, epoch);
}
JNIEXPORT jobject JNICALL Java_dev_piliplus_dspbridge_DspBridge_getVideoCodec(JNIEnv *env,
                                                                            jclass cls) {
    (void)cls;
    if (!active) {
        fail(env, "Video observation requires active adapter");
        return NULL;
    }
    pthread_mutex_lock(&video_output_lock);
    __atomic_store_n(&video_output_requested, 1, __ATOMIC_RELEASE);
    jobject codec = video_output_codec ? (*env)->NewLocalRef(env, video_output_codec) : NULL;
    pthread_mutex_unlock(&video_output_lock);
    return codec;
}
JNIEXPORT void JNICALL Java_dev_piliplus_dspbridge_DspBridge_clearVideoCodec(JNIEnv *env,
                                                                          jclass cls) {
    (void)cls;
    clear_video_codec(env);
}
