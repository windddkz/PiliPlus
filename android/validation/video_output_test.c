#include <assert.h>
#include <jni.h>
#include <stdint.h>
#include <pthread.h>
#include <stdio.h>
#define FIELD(p, o, T) (*(T *)((char *)(p) + (o)))
static uintptr_t base;
static int active = 1, errors, refs[4], locals;
static void fail(JNIEnv *env, const char *text) { (void)env; (void)text; ++errors; }
static jobject global(JNIEnv *env, jobject value) {
    (void)env; assert((uintptr_t)value < 4); __atomic_add_fetch(&refs[(uintptr_t)value],1,__ATOMIC_SEQ_CST); return value;
}
static void drop(JNIEnv *env, jobject value) {
    (void)env; assert(value && __atomic_fetch_sub(&refs[(uintptr_t)value],1,__ATOMIC_SEQ_CST)>0);
}
static jobject local(JNIEnv *env, jobject value) { (void)env; assert(__atomic_load_n(&refs[(uintptr_t)value],__ATOMIC_SEQ_CST)>0); ++locals; return value; }
static jboolean exception(JNIEnv *env) { (void)env; return JNI_FALSE; }
static void clear_exception(JNIEnv *env) { (void)env; assert(0); }
static const struct JNINativeInterface_ functions = {
    .NewGlobalRef=global,.DeleteGlobalRef=drop,.NewLocalRef=local,
    .ExceptionCheck=exception,.ExceptionClear=clear_exception
};
static JNIEnv env_value = &functions;
static JNIEnv *output_env(void) { return &env_value; }
#include "../official_audio/video_output.h"
#define GET() Java_dev_piliplus_dspbridge_DspBridge_getVideoCodec(&env_value,NULL)
#define CLEAR() Java_dev_piliplus_dspbridge_DspBridge_clearVideoCodec(&env_value,NULL)
static void *producer(void *unused) {
    (void)unused;
    for(int i=0;i<5000;i++) {
        pthread_mutex_lock(&video_output_lock);
        uint64_t epoch=video_output_epoch;
        pthread_mutex_unlock(&video_output_lock);
        publish_video_codec(&env_value,global(&env_value,(jobject)(uintptr_t)(1+i%2)),epoch);
    }
    return NULL;
}
int main(void) {
    jobject a=(jobject)(uintptr_t)1,b=(jobject)(uintptr_t)2;
    assert(!GET());assert(video_output_requested==1);
    uint64_t cancelled=video_output_epoch;
    jobject late=global(&env_value,a);
    CLEAR();assert(!video_output_requested);
    publish_video_codec(&env_value,late,cancelled);
    assert(!video_output_codec && !refs[1]);
    publish_video_codec(&env_value,global(&env_value,a),video_output_epoch);
    assert(GET()==a && locals==1 && refs[1]==1);
    publish_video_codec(&env_value,global(&env_value,b),video_output_epoch);
    assert(!refs[1] && refs[2]==1 && GET()==b);
    uint64_t requested_epoch;
    assert(begin_video_codec_read(&requested_epoch));
    observe_video_codec(NULL, requested_epoch);
    assert(!video_output_codec && !refs[2] && !video_output_requested);
    for(int i=0;i<1000;i++) {
        publish_video_codec(&env_value,global(&env_value,a),video_output_epoch);
        uint64_t old=video_output_epoch;CLEAR();
        publish_video_codec(&env_value,global(&env_value,b),old);
        assert(!video_output_codec && !refs[1] && !refs[2]);
    }
    assert(!begin_video_codec_read(&requested_epoch));
    assert(!GET());assert(begin_video_codec_read(&requested_epoch));
    CLEAR();assert(!GET()); // A new request may arrive while the previous submit is still running.
    publish_video_codec(&env_value,global(&env_value,a),requested_epoch);
    assert(!video_output_codec && !refs[1]);
    assert(begin_video_codec_read(&requested_epoch));
    publish_video_codec(&env_value,global(&env_value,b),requested_epoch);
    assert(video_output_codec==b);CLEAR();
    pthread_t thread;
    assert(pthread_create(&thread,NULL,producer,NULL)==0);
    for(int i=0;i<5000;i++) { (void)GET();CLEAR(); }
    assert(pthread_join(thread,NULL)==0);CLEAR();
    assert(!refs[1] && !refs[2]);
    active=0;assert(!GET() && errors==1 && !video_output_requested);
    CLEAR();CLEAR();assert(!refs[1] && !refs[2]);
    puts("video output: cancellation, late results, replacement, empty frame, bounded refs, concurrent clear/read and inactive guard passed");
}
