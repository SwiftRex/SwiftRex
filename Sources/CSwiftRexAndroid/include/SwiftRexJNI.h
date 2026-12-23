// SPDX-License-Identifier: Apache-2.0

#ifndef SWIFTREX_JNI_H
#define SWIFTREX_JNI_H

#ifdef __ANDROID__
#include <jni.h>

/// A Kotlin object kept alive for Swift, to be given back with `swiftrex_release`. Any thread may use it.
jobject swiftrex_retain(JNIEnv *env, jobject object);
void swiftrex_release(jobject object);

/// `StateObserver.onState(address)`.
void swiftrex_observer_on_state(jobject observer, jlong state);

/// `KotlinSource.start(sink)`: the job it started, retained.
jobject swiftrex_source_start(jobject source, jlong sink);
/// `KotlinSource.cancel(job)`, and gives the job back.
void swiftrex_source_cancel(jobject source, jobject job);

/// A copy of `string` as UTF-8, to be freed with `free`.
char *swiftrex_copy_string(JNIEnv *env, jstring string);
#endif

#endif
