// SPDX-License-Identifier: Apache-2.0

#ifdef __ANDROID__
#include "CSwiftRexAndroid.h"

#include <android/log.h>
#include <android/looper.h>
#include <stdbool.h>
#include <stdint.h>
#include <unistd.h>

// libdispatch's hooks for a run loop that isn't its own: what CoreFoundation uses to drain the main queue. They are
// exported but not public API, so a toolchain could drop them; the Android CI job links them to notice.
extern int _dispatch_get_main_queue_handle_4CF(void);
extern void _dispatch_main_queue_callback_4CF(void *message);

static int drain_main_queue(int fd, int events, void *data) {
    (void)events;
    (void)data;
    uint64_t wakeups;
    (void)read(fd, &wakeups, sizeof wakeups); // an eventfd: reading it resets the signal
    _dispatch_main_queue_callback_4CF(NULL);
    return 1; // keep listening
}

static void report(const char *message) {
    __android_log_write(ANDROID_LOG_ERROR, "SwiftRex", message);
}

void swiftrex_attach_main_queue_to_looper(void) {
    static bool attached = false; // only ever touched on the UI thread
    ALooper *looper = ALooper_forThread();
    if (looper == NULL) return;
    if (gettid() != getpid()) {
        report("The store was made outside the UI thread. Results of effects will not reach it.");
        return;
    }
    if (attached) return;
    attached = ALooper_addFd(looper, _dispatch_get_main_queue_handle_4CF(), ALOOPER_POLL_CALLBACK,
                             ALOOPER_EVENT_INPUT, drain_main_queue, NULL) == 1;
    if (!attached) report("The UI thread's Looper refused Swift's main queue. Results of effects will not reach the store.");
}
#endif
