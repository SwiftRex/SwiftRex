// SPDX-License-Identifier: Apache-2.0
package org.swiftrex.compose

import android.os.Looper
import androidx.annotation.MainThread
import androidx.compose.runtime.Composable
import androidx.compose.runtime.RememberObserver
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import java.lang.ref.Reference

/**
 * A SwiftRex store for Compose: read the state, dispatch actions.
 *
 * [S] and [A] are the objects swift-java generates for the state and the actions. [state] is always the latest one, so a
 * composable reading it redraws on every change; [select] redraws only when the part it reads changes:
 *
 * ```
 * val title by store.select { it.title }
 * PrimaryButton(onClick = { store.dispatch(HomeAction.newModel()) }) { Text(title) }
 * ```
 *
 * Make it with [rememberViewStore], or [close] it: until then it keeps following the store.
 */
@Stable
@MainThread
public class ViewStore<S : Any, A : Any>(private val connection: StoreConnection<S, A>) : AutoCloseable {
    private var current: S? by mutableStateOf(null)
    private var observation: Long = 0

    init {
        observation = NativeStore.observe(connection.store) { address ->
            val state = connection.wrap(address)
            // An action can be dispatched from inside a snapshot, such as a derived state: this change belongs to no one else.
            Snapshot.withMutableSnapshot { current = state }
        }
    }

    /** The latest state. Reading it in a composable redraws that composable on every change. */
    public val state: S
        get() = checkNotNull(current) { "The Swift store gave no state: was its handle already closed?" }

    /** The part of the state [selector] reads, as a Compose state that changes only when that part does (by `equals`). */
    @Composable
    public fun <T> select(selector: (S) -> T): State<T> {
        val latest by rememberUpdatedState(selector)
        return remember(this) { derivedStateOf { latest(state) } }
    }

    /** Sends [action] to the store. Its reducer has run, and [state] is the new one, when this returns. */
    public fun dispatch(action: A) {
        // Swift would end the process, without a word a Kotlin developer could use.
        check(Looper.getMainLooper().isCurrentThread) { "Dispatch from the main thread, not from ${Thread.currentThread().name}." }
        if (observation == 0L) return
        NativeStore.dispatch(connection.store, connection.address(action))
        Reference.reachabilityFence(action) // Swift reads the action behind that address
    }

    override fun close() {
        if (observation == 0L) return
        NativeStore.cancel(observation)
        observation = 0
        NativeStore.release(connection.store)
    }
}

/**
 * How to reach one Swift store.
 *
 * @param store `StoreHandle.address()`, from Swift. The [ViewStore] made with it owns it.
 * @param wrap the generated `wrapMemoryAddressUnsafe` of the state's class.
 * @param address the generated `$memoryAddress` of the action's class.
 */
public class StoreConnection<S : Any, A : Any>(
    internal val store: Long,
    internal val wrap: (Long) -> S,
    internal val address: (A) -> Long,
)

/** A [ViewStore] for as long as this composable is on screen, made again when a [key] changes. */
@Composable
public fun <S : Any, A : Any> rememberViewStore(vararg keys: Any?, connect: () -> StoreConnection<S, A>): ViewStore<S, A> =
    remember(*keys) { RememberedViewStore(ViewStore(connect())) }.store

private class RememberedViewStore<S : Any, A : Any>(val store: ViewStore<S, A>) : RememberObserver {
    override fun onRemembered() = Unit
    override fun onForgotten() = store.close()
    override fun onAbandoned() = store.close()
}
