// SPDX-License-Identifier: Apache-2.0

#ifdef __ANDROID__
#include "SwiftRexJNI.h"

#include <stdbool.h>
#include <string.h>

static JavaVM *vm;

// This thread's JNI environment. A Swift thread is attached for the length of one call: staying attached would keep the
// virtual machine from ever letting go of it.
static JNIEnv *enter(bool *attached) {
    JNIEnv *env = NULL;
    *attached = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_EDETACHED;
    if (*attached) (*vm)->AttachCurrentThread(vm, &env, NULL);
    return env;
}

static void leave(bool attached) {
    if (attached) (*vm)->DetachCurrentThread(vm);
}

static jmethodID method(JNIEnv *env, jobject object, const char *name, const char *signature) {
    jclass type = (*env)->GetObjectClass(env, object);
    jmethodID id = (*env)->GetMethodID(env, type, name, signature);
    (*env)->DeleteLocalRef(env, type);
    return id;
}

jobject swiftrex_retain(JNIEnv *env, jobject object) {
    (*env)->GetJavaVM(env, &vm);
    return (*env)->NewGlobalRef(env, object);
}

void swiftrex_release(jobject object) {
    bool attached;
    JNIEnv *env = enter(&attached);
    (*env)->DeleteGlobalRef(env, object);
    leave(attached);
}

void swiftrex_observer_on_state(jobject observer, jlong state) {
    bool attached;
    JNIEnv *env = enter(&attached);
    // Dispatched from Kotlin, this runs inside a call that began there: an exception thrown here surfaces there.
    if (!(*env)->ExceptionCheck(env)) {
        (*env)->CallVoidMethod(env, observer, method(env, observer, "onState", "(J)V"), state);
    }
    leave(attached);
}

jobject swiftrex_source_start(jobject source, jlong sink) {
    bool attached;
    JNIEnv *env = enter(&attached);
    jobject local = (*env)->CallObjectMethod(env, source, method(env, source, "start", "(J)Ljava/lang/Object;"), sink);
    jobject job = (*env)->NewGlobalRef(env, local);
    (*env)->DeleteLocalRef(env, local);
    leave(attached);
    return job;
}

void swiftrex_source_cancel(jobject source, jobject job) {
    bool attached;
    JNIEnv *env = enter(&attached);
    (*env)->CallVoidMethod(env, source, method(env, source, "cancel", "(Ljava/lang/Object;)V"), job);
    (*env)->DeleteGlobalRef(env, job);
    leave(attached);
}

char *swiftrex_copy_string(JNIEnv *env, jstring string) {
    const char *characters = (*env)->GetStringUTFChars(env, string, NULL);
    char *copy = strdup(characters == NULL ? "" : characters);
    if (characters != NULL) (*env)->ReleaseStringUTFChars(env, string, characters);
    return copy;
}
#endif
