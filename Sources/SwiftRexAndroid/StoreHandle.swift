// SPDX-License-Identifier: Apache-2.0

#if os(Android)
    import CSwiftRexAndroid
    import SwiftRex

    /// A store as Kotlin holds it: `org.swiftrex.compose.ViewStore` is made from its ``address``.
    ///
    /// What crosses in either direction is the address of a Swift value, which is what the objects swift-java generates
    /// wrap. Nothing is encoded, and Kotlin reads only the properties it asks for.
    @MainActor
    public final class StoreHandle {
        let observe: (@escaping @MainActor (Int) -> Void) -> UISubscriptionToken
        let dispatch: (Int) -> Void

        /// Follows `store`, whose state is best a projection with only what the screen shows. Equal states in a row
        /// reach Kotlin once.
        public convenience init<Action: Sendable, State: Sendable & Equatable>(_ store: any StoreType<Action, State>) {
            self.init(following: store) { $0 }
        }

        /// Follows a screen that can go away: a pushed one, or a sheet. Once its state is gone Kotlin keeps the last
        /// one, for as long as the screen takes to leave.
        ///
        /// Make it while the screen has a state: a `ViewStore` can't start without one.
        public convenience init<Action: Sendable, State: Sendable & Equatable>(leaving store: any StoreType<Action, State?>) {
            self.init(following: store) { $0 }
        }

        private init<Action: Sendable, State: Sendable, Shown: Sendable & Equatable>(
            following store: any StoreType<Action, State>,
            shown: @escaping @MainActor @Sendable (State) -> Shown?
        ) {
            observe = { onState in
                var last: Shown?
                return store.stateStream.observe { state in
                    guard let state = shown(state), state != last else { return }
                    last = state
                    onState(ownedAddress(of: state))
                }
            }
            dispatch = { action in
                guard let action = UnsafePointer<Action>(bitPattern: action) else { return }
                store.dispatch(action.pointee)
            }
        }

        /// This handle for Kotlin, which owns it from here: closing its `ViewStore` releases the handle.
        public func address() -> Int64 {
            Int64(Int(bitPattern: Unmanaged.passRetained(self).toOpaque()))
        }
    }

    /// A copy of `value` on the heap, for a swift-java object to own: its arena destroys it.
    public func ownedAddress<Value>(of value: Value) -> Int {
        let pointer = UnsafeMutablePointer<Value>.allocate(capacity: 1)
        pointer.initialize(to: value)
        return Int(bitPattern: pointer)
    }

    // MARK: - Kotlin's side

    @MainActor
    private final class Observation {
        let observer: KotlinReference
        var token: UISubscriptionToken?

        init(_ observer: KotlinReference) {
            self.observer = observer
        }
    }

    private func unmanaged<Object: AnyObject>(_: Object.Type, _ address: jlong) -> Unmanaged<Object>? {
        UnsafeRawPointer(bitPattern: Int(address)).map(Unmanaged<Object>.fromOpaque)
    }

    @_cdecl("Java_org_swiftrex_compose_NativeStore_observe")
    public func swiftRexStoreObserve(_ env: UnsafeMutablePointer<JNIEnv?>, _: jclass, _ store: jlong, _ observer: jobject) -> jlong {
        let reference = KotlinReference(env, observer)
        return MainActor.assumeIsolated {
            guard let handle = unmanaged(StoreHandle.self, store)?.takeUnretainedValue() else { return 0 }
            let observation = Observation(reference)
            observation.token = handle.observe { swiftrex_observer_on_state(reference.object, jlong($0)) }
            return jlong(Int(bitPattern: Unmanaged.passRetained(observation).toOpaque()))
        }
    }

    @_cdecl("Java_org_swiftrex_compose_NativeStore_cancel")
    public func swiftRexStoreCancel(_: UnsafeMutablePointer<JNIEnv?>, _: jclass, _ observation: jlong) {
        MainActor.assumeIsolated {
            guard let observation = unmanaged(Observation.self, observation)?.takeRetainedValue() else { return }
            observation.token?.cancel()
        }
    }

    @_cdecl("Java_org_swiftrex_compose_NativeStore_dispatch")
    public func swiftRexStoreDispatch(_: UnsafeMutablePointer<JNIEnv?>, _: jclass, _ store: jlong, _ action: jlong) {
        MainActor.assumeIsolated {
            unmanaged(StoreHandle.self, store)?.takeUnretainedValue().dispatch(Int(action))
        }
    }

    @_cdecl("Java_org_swiftrex_compose_NativeStore_release")
    public func swiftRexStoreRelease(_: UnsafeMutablePointer<JNIEnv?>, _: jclass, _ store: jlong) {
        MainActor.assumeIsolated {
            unmanaged(StoreHandle.self, store)?.release()
        }
    }
#endif
