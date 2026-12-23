// SPDX-License-Identifier: Apache-2.0
package org.swiftrex.compose

import androidx.annotation.Keep

// Implemented in Swift, by the SwiftRex.Android product. Swift finds these by name, so none may be renamed.

@Keep
internal fun interface StateObserver {
    @Keep
    fun onState(address: Long)
}

@Keep
internal object NativeStore {
    @JvmStatic external fun observe(store: Long, observer: StateObserver): Long
    @JvmStatic external fun cancel(observation: Long)
    @JvmStatic external fun dispatch(store: Long, action: Long)
    @JvmStatic external fun release(store: Long)
}

@Keep
internal object NativeSource {
    @JvmStatic external fun retain(source: Any): Long
    @JvmStatic external fun value(sink: Long, value: Long)
    @JvmStatic external fun finish(sink: Long, error: String?)
}
