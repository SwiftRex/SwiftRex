// SPDX-License-Identifier: Apache-2.0

#ifndef CSWIFTREX_ANDROID_H
#define CSWIFTREX_ANDROID_H

#include "SwiftRexJNI.h"

#ifdef __ANDROID__
/// Has Android's UI loop run Swift's main queue. Call it on the UI thread; calling it again does nothing.
///
/// A thread with no `Looper` (a command-line executable, a test runner) is left alone: whoever owns that thread
/// drains the main queue. Any other failure is written to the Android log.
void swiftrex_attach_main_queue_to_looper(void);
#endif

#endif
