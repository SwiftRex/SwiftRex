// SPDX-License-Identifier: Apache-2.0
package org.swiftrex.compose

import androidx.annotation.Keep
import java.lang.ref.Reference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.asFlow
import kotlinx.coroutines.launch

/**
 * Something Swift's effects can subscribe to: a [Flow], or a `suspend` function as a flow of one value.
 *
 * Pass its [handle] to Swift, where `KotlinPublisher(handle:)` makes a `Publisher` of it. Each subscription collects the
 * flow anew in [scope], and cancelling it cancels the coroutine. An exception fails the publisher with its message.
 *
 * @param address the generated `$memoryAddress` of the values' class.
 */
@Keep
public class KotlinSource<T : Any>(
    private val scope: CoroutineScope,
    private val flow: Flow<T>,
    private val address: (T) -> Long,
) {
    public constructor(scope: CoroutineScope, address: (T) -> Long, value: suspend () -> T) : this(scope, value.asFlow(), address)

    /** For one `KotlinPublisher(handle:)`, which takes it over. */
    public fun handle(): Long = NativeSource.retain(this)

    // Called by Swift, by name.

    @Keep
    private fun start(sink: Long): Any {
        var failure: String? = null
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                flow.collect { value ->
                    NativeSource.value(sink, address(value))
                    Reference.reachabilityFence(value) // Swift copies the value behind that address
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                failure = error.message ?: error.toString()
            }
        }
        job.invokeOnCompletion { NativeSource.finish(sink, failure) }
        job.start()
        return job
    }

    @Keep
    private fun cancel(job: Any) = (job as Job).cancel()
}
