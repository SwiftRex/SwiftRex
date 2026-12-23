// SPDX-License-Identifier: Apache-2.0

#if os(Android) && ReactiveConcurrency
    import CSwiftRexAndroid
    import Foundation
    import ReactiveConcurrency

    /// What a Kotlin `Flow` or `suspend` function threw, by its message.
    public struct KotlinError: Error, Sendable, Equatable {
        public let message: String

        public init(message: String) {
            self.message = message
        }
    }

    /// A Kotlin `Flow` (or a `suspend` function, a flow of one value) for the environment's effects:
    /// `org.swiftrex.compose.KotlinSource`, by the handle Kotlin passes.
    ///
    /// Cold, as a flow is: each subscription collects it anew, and cancelling the subscription cancels the coroutine.
    public struct KotlinPublisher<Value: Sendable>: Sendable {
        private let source: KotlinReference

        /// Takes the source over from `KotlinSource.handle()`: use each handle once.
        public init(handle: Int64) {
            source = Unmanaged<KotlinReference>.fromOpaque(UnsafeRawPointer(bitPattern: Int(handle)).unsafelyUnwrapped).takeRetainedValue()
        }

        public var publisher: Publisher<Value, KotlinError> {
            Publisher { [source] continuation async throws(KotlinError) in
                let sink = Unmanaged.passRetained(
                    Sink(
                        value: { address in
                            guard let value = UnsafePointer<Value>(bitPattern: address) else { return }
                            continuation.yield(value.pointee)
                        },
                        finish: { message in
                            guard let message else { return continuation.finish() }
                            continuation.fail(KotlinError(message: message))
                        }
                    )
                )
                let job = swiftrex_source_start(source.object, jlong(Int(bitPattern: sink.toOpaque())))
                await continuation.suspendUntilCancelled()
                if let job { swiftrex_source_cancel(source.object, job) }
            }
        }
    }

    // MARK: - Kotlin's side

    /// Where a running collection sends what it gets. Kotlin holds it, and gives it back in `finish`, which it calls once
    /// for each job however that ends.
    private final class Sink: Sendable {
        let value: @Sendable (Int) -> Void
        let finish: @Sendable (String?) -> Void

        init(value: @escaping @Sendable (Int) -> Void, finish: @escaping @Sendable (String?) -> Void) {
            self.value = value
            self.finish = finish
        }
    }

    @_cdecl("Java_org_swiftrex_compose_NativeSource_retain")
    public func swiftRexSourceRetain(_ env: UnsafeMutablePointer<JNIEnv?>, _: jclass, _ source: jobject) -> jlong {
        jlong(Int(bitPattern: Unmanaged.passRetained(KotlinReference(env, source)).toOpaque()))
    }

    @_cdecl("Java_org_swiftrex_compose_NativeSource_value")
    public func swiftRexSourceValue(_: UnsafeMutablePointer<JNIEnv?>, _: jclass, _ sink: jlong, _ value: jlong) {
        guard let sink = UnsafeRawPointer(bitPattern: Int(sink)) else { return }
        Unmanaged<Sink>.fromOpaque(sink).takeUnretainedValue().value(Int(value))
    }

    @_cdecl("Java_org_swiftrex_compose_NativeSource_finish")
    public func swiftRexSourceFinish(_ env: UnsafeMutablePointer<JNIEnv?>, _: jclass, _ sink: jlong, _ error: jstring?) {
        guard let sink = UnsafeRawPointer(bitPattern: Int(sink)) else { return }
        let message = error.flatMap { swiftrex_copy_string(env, $0) }.map { characters in
            defer { free(characters) }
            return String(cString: characters)
        }
        Unmanaged<Sink>.fromOpaque(sink).takeRetainedValue().finish(message)
    }
#endif
