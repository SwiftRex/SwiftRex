// SPDX-License-Identifier: Apache-2.0

import CoreFP
import DataStructure
import Foundation
import Hourglass
#if os(Android)
    import CSwiftRexAndroid
#endif

/// The sole owner of mutable `State` and the central coordinator of the three-phase dispatch pipeline.
///
/// Create one `Store` per application (the `App` keeps it as a plain `let`) and pass it — or narrowed
/// ``StoreProjection`` values — to your features; SwiftUI views read through a view store made from it.
/// The ``Store`` is `@MainActor`, so all mutations and observer notifications happen on the main thread
/// without any manual actor-hopping. Its state is private: follow it through ``stateStream``.
///
/// ## Dispatch pipeline
///
/// Every dispatched action runs through these steps in `runPhases`:
///
/// ```
/// 1. behavior.handle(action, stateAccess) — all Behaviors; stateAccess = pre-mutation state
/// 2. consequence.mutation.runEndoMut(&state) — zero-copy inout; refcount stays at 1
///    stateStream observers receive the new state (skipped for a provably unchanged action)
/// 3. consequence.produce.run(env) — Reader runs; stateAccess = post-mutation state
/// 4. engine.schedule(component) per component — action-driven effects (produce / Cmd)
/// 5. engine.reconcile(behavior.supervisor(state)) — state-driven channels (Sub); only if state changed
/// ```
///
/// Observers only ever receive fully-committed states. `withAnimation { store.dispatch(...) }` works because
/// the mutation and every observer (down to the view layer, which signals SwiftUI against its own snapshot)
/// run synchronously on `@MainActor` inside the transaction.
///
/// ## Serialized, never-nested processing
///
/// Actions are serialized through a FIFO `queue` guarded by an `isProcessing` flag, so
/// `runPhases` never runs nested. A synchronous ``dispatch(_:source:)`` runs its action — and
/// any actions dispatched synchronously while it runs (for example an observer that
/// re-dispatches) — within the same run loop turn, draining the queue in order. Because the
/// pipeline is never re-entered mid-action, observers always see a fully-committed state.
///
/// Actions produced by effects re-enter through a `Task` hop (see `makeSend`), so they are
/// always processed on a later turn rather than inline — keeping effect work off the run loop
/// turn that drove the original UI dispatch.
///
/// ## Initialisation
///
/// Three convenience initialisers cover common patterns:
///
/// ```swift
/// // Full form: custom Behavior, any Environment
/// let store = Store(
///     initial: AppState.initial,
///     behavior: appBehavior,
///     environment: AppEnvironment.live
/// )
///
/// // Reducer only (Environment == Void, no side effects)
/// let store = Store(
///     initial: CounterState(),
///     reducer: counterReducer
/// )
///
/// // Separate Reducer + Middleware (composed internally)
/// let store = Store(
///     initial: AppState.initial,
///     reducer: appReducer,
///     middleware: appMiddleware,
///     environment: AppEnvironment.live
/// )
/// ```
///
/// ## Effect lifecycle
///
/// Scheduling is delegated to a shared `EffectEngine` — the same engine `TestStore` drives with a
/// controllable clock. It tracks each running `Effect.Component` keyed by ``EffectScheduling/id`` (or
/// a fresh anonymous key for id-less components), honouring `delay`, `coalesce` (debounce/throttle),
/// `exclusive` (replace), the cancel-only sentinel, and the pipeable channel path.
///
/// ``SubscriptionToken`` cancels on release, so the engine's registry behaves like a
/// `Set<AnyCancellable>`: replacing the token under a key cancels the effect it displaced, and
/// deallocating the Store releases the engine — cancelling every in-flight effect — so no explicit
/// `deinit` is needed.
///
/// Dispatching from inside an effect re-enters the pipeline on `@MainActor` via `Task`, and the
/// `isProcessing` guard defers it behind any in-progress action, so reentrancy is always safe —
/// effects never interleave with, or nest inside, an in-progress dispatch.
///
/// ## Android
///
/// Making a store has the UI thread's `Looper` run Swift's main queue, so effects reach the store there as they do
/// on Apple platforms. The library holding the Swift code must be loaded on the UI thread.
///
/// - Note: `@unchecked Sendable` is used because the mutable stored properties (`state`, the
///   `lazy` engine, observers, etc.) are only accessed on `@MainActor`, but Swift cannot statically
///   prove this for a `final class` without `nonisolated(unsafe)` annotations on each property.
@MainActor
public final class Store<Action: Sendable, State: Sendable, Environment: Sendable>: StoreType, @unchecked Sendable {
    // MARK: - State

    /// The current state. Updated atomically in phase 2 of every dispatch cycle. Private: a store is followed
    /// through ``stateStream``, never read imperatively.
    private var state: State

    // MARK: - Core

    private let behavior: Behavior<Action, State, Environment>
    private let environment: Environment

    // MARK: - Effect scheduling

    /// The scheduling clock, extracted from the (immutable) environment at `init` — `ContinuousClock`
    /// in production, a `TestClock`/`ImmediateClock` injected for deterministic timing.
    private let resolvedClock: AnyClock<Swift.Duration>

    /// The shared scheduling engine — holds the effect registries and honours every component's
    /// ``EffectScheduling`` (debounce/throttle/replace/delay/cancel and the pipeable channel path).
    /// The identical engine backs `TestStore`, driven there by a controllable clock. `lazy` so its
    /// `send` sink can capture the fully-initialised Store; releasing the Store releases the engine,
    /// cancelling every in-flight effect.
    private lazy var engine = EffectEngine<Action>(clock: resolvedClock, send: makeSend())

    /// ``stateStream`` observers. Keys come from ``nextObserverKey`` — a monotonic counter; these keys are
    /// internal and never surfaced, so no `UUID`/RNG is needed (a wrapping `UInt64` cannot realistically collide).
    private var stateObservers: [UInt64: @MainActor (State) -> Void] = [:]
    private var nextObserverKey: UInt64 = 0

    // MARK: - Dispatch serialization

    //
    // `queue` + `isProcessing` serialize the three-phase pipeline so it never runs nested.
    // Both are MainActor-isolated (no lock needed): the only off-actor caller is an effect's
    // `send`, which hops onto the main actor via `Task` before touching either.
    //
    // The rule: a synchronous `dispatch` runs its action — and any further actions dispatched
    // synchronously while it runs (e.g. an observer that re-dispatches) — within the
    // current run loop turn, draining the queue in FIFO order without re-entering `runPhases`.
    // Effect-produced actions arrive through `makeSend`'s `Task` hop, so they are always
    // processed on a later turn.

    /// Actions awaiting processing. Drained in FIFO order by the active `process` loop.
    private var queue: [DispatchedAction<Action>] = []

    /// `true` while the `process` drain loop is running. Guards against re-entrant nesting.
    private var isProcessing = false

    // MARK: - Init

    /// Creates a `Store` with a pre-composed ``Behavior`` and an environment, driving
    /// ``EffectScheduling`` timing with a live `ContinuousClock`.
    ///
    /// Use this when you have already assembled your feature behaviors into a single
    /// `Behavior` using ``Behavior/combine(_:_:)`` or the `Monoid` fold:
    ///
    /// ```swift
    /// let store = Store(
    ///     initial: AppState.initial,
    ///     behavior: appBehavior,
    ///     environment: AppEnvironment.live
    /// )
    /// ```
    ///
    /// To drive scheduling with a `TestClock`/`ImmediateClock` — or to read the clock from the
    /// environment — use ``init(initial:behavior:environment:clock:)``.
    ///
    /// - Parameters:
    ///   - state: The initial state value. The store takes exclusive ownership.
    ///   - behavior: The single ``Behavior`` — its `reduce`/`react`/`supervise` drive every phase.
    ///   - environment: The environment injected into ``Effect`` readers in phase 3.
    public convenience init(
        initial state: State,
        behavior: Behavior<Action, State, Environment>,
        environment: Environment
    ) {
        self.init(
            initial: state,
            behavior: behavior,
            environment: environment,
            clock: { _ in ContinuousClock() }
        )
    }

    /// Creates a `Store` extracting the scheduling clock — and optionally the RNG — from the
    /// environment.
    ///
    /// The concrete clock `C` is inferred at the call site and erased to `AnyClock` at
    /// construction, so `Store` carries no clock generic. Pass a `TestClock`/`ImmediateClock`
    /// for deterministic ``EffectScheduling`` in tests.
    ///
    /// - Parameters:
    ///   - state: The initial state value. The store takes exclusive ownership.
    ///   - behavior: The single ``Behavior`` that handles all dispatched actions.
    ///   - environment: The environment injected into ``Effect`` readers in phase 3.
    ///   - clock: A `Reader<Environment, Clock>` extracting the clock that drives
    ///     ``EffectScheduling`` timing. Must have `Duration == Swift.Duration` (`ContinuousClock`,
    ///     `TestClock`, `ImmediateClock`). Extracted from the environment at construction.
    public init<C: Clock>(
        initial state: State,
        behavior: Behavior<Action, State, Environment>,
        environment: Environment,
        clock: @escaping @Sendable (Environment) -> C
    ) where C: Sendable, C.Duration == Swift.Duration {
        self.state = state
        self.behavior = behavior
        self.environment = environment
        resolvedClock = clock(environment).eraseToAnyClock()
        #if os(Android)
            // Effects come back through the main queue, which nobody drains on Android: the UI thread belongs to
            // its Looper. Without this, their actions never arrive, and nothing says so.
            swiftrex_attach_main_queue_to_looper()
        #endif
        // Activate the state-driven channels implied by the initial state (no dispatch needed). A
        // behavior that never supervises is a true bypass — `reconcileSupervised` is never called.
        if behavior.supervises { reconcileSupervised() }
    }

    /// Reconciles the engine against `behavior.supervisor(state)` — the complete desired channel set
    /// for the current state, with the environment injected. Called at construction and after every
    /// state-changing dispatch, but **only when `behavior.supervises`** — so a non-supervising feature
    /// never reads state here, no matter how many channels other features keep.
    private func reconcileSupervised() {
        guard let supervisor = behavior.supervisor else { return } // nil ⇒ nothing supervises (bypass)
        engine.reconcile(supervisor(state).run(environment).map { $0.reconcileEntry })
    }

    /// Creates a `Store` with a ``Reducer`` only (no side effects, `Environment == Void`).
    ///
    /// Convenient for pure state machines — counters, toggles, forms — that never need to
    /// perform async work:
    ///
    /// ```swift
    /// let store = Store(initial: 0, reducer: counterReducer)
    /// store.dispatch(.increment)
    /// store.dispatch(.increment)
    /// // store.stateStream delivers 2
    /// ```
    ///
    /// - Parameters:
    ///   - state: The initial state value.
    ///   - reducer: The ``Reducer`` applied to every dispatched action.
    public convenience init(
        initial state: State,
        reducer: Reducer<Action, State>
    ) where Environment == Void {
        self.init(initial: state, behavior: reducer.asBehavior(), environment: ())
    }

    /// Creates a `Store` from a ``Behavior`` when the environment is `Void`.
    ///
    /// Saves the `environment: ()` boilerplate for behaviors that need no dependencies:
    ///
    /// ```swift
    /// let store = Store(initial: AppState.initial, behavior: appBehavior)
    /// ```
    ///
    /// - Parameters:
    ///   - state: The initial state value.
    ///   - behavior: The single ``Behavior`` that handles all dispatched actions.
    public convenience init(
        initial state: State,
        behavior: Behavior<Action, State, Environment>
    ) where Environment == Void {
        self.init(initial: state, behavior: behavior, environment: ())
    }

    /// Creates a `Store` by composing a ``Reducer`` and a ``Middleware`` internally.
    ///
    /// Equivalent to calling `Behavior(reducer:middleware:)` then using the primary init.
    /// The reducer handles mutations (phase 2) and the middleware handles effects (phase 3).
    ///
    /// ```swift
    /// let store = Store(
    ///     initial: AppState.initial,
    ///     reducer: appReducer,
    ///     middleware: appMiddleware,
    ///     environment: AppEnvironment.live
    /// )
    /// ```
    ///
    /// - Parameters:
    ///   - state: The initial state value.
    ///   - reducer: The ``Reducer`` applied to every dispatched action.
    ///   - middleware: The ``Middleware`` producing effects in response to actions.
    ///   - environment: The environment injected into ``Effect`` readers in phase 3.
    public convenience init(
        initial state: State,
        reducer: Reducer<Action, State>,
        middleware: Middleware<Action, State, Environment>,
        environment: Environment
    ) {
        self.init(
            initial: state,
            behavior: Behavior(reducer: reducer, middleware: middleware),
            environment: environment
        )
    }

    // MARK: - StoreType

    /// Dispatches an action, running it through the three-phase pipeline on `@MainActor`.
    ///
    /// The action is wrapped in a ``DispatchedAction`` carrying the explicit `source` provenance
    /// before entering the pipeline. Use the convenience overload ``dispatch(_:file:function:line:)``
    /// to capture the call site automatically.
    ///
    /// - Parameters:
    ///   - action: The action to dispatch.
    ///   - source: The call-site origin for logging and tracing.
    public func dispatch(_ action: Action, source: ActionSource) {
        process(DispatchedAction(action, dispatcher: source))
    }

    /// The state over time: an observer receives the current state immediately, then the new state after
    /// every mutation (a provably unchanged action notifies no one). Releasing the token removes the observer
    /// synchronously on the main actor.
    public var stateStream: StateStream<State> {
        StateStream { [self] onChange in
            let id = nextObserverKey
            nextObserverKey &+= 1
            stateObservers[id] = onChange
            return (state, UISubscriptionToken { [weak self] in self?.stateObservers[id] = nil })
        }
    }

    // MARK: - Dispatch loop

    /// Enqueues `dispatched` and drains the queue in FIFO order, unless a drain is already
    /// running — in which case the active loop will pick it up after the current action.
    ///
    /// This is the single entry point for every action, whether it comes from a synchronous
    /// `dispatch` call or (via `makeSend`'s `Task` hop) from an effect. The `isProcessing`
    /// guard guarantees the three-phase pipeline in `runPhases` never runs nested.
    private func process(_ dispatched: DispatchedAction<Action>) {
        queue.append(dispatched)
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }
        var drained = 0
        while !queue.isEmpty {
            drained += 1
            if drained > StoreHooks.reentranceThreshold {
                let next = queue.first
                StoreHooks.onReentranceDetected(StoreReentranceInfo(
                    drainedCount: drained,
                    threshold: StoreHooks.reentranceThreshold,
                    source: next?.dispatcher,
                    actionDescription: next.map { String(describing: $0.action) }
                ))
                queue.removeAll() // drop the runaway so the app can't hang
                break
            }
            runPhases(queue.removeFirst())
        }
    }

    private func runPhases(_ dispatched: DispatchedAction<Action>) {
        let preCtx = PreReducerContext<State>(
            source: dispatched.dispatcher,
            getter: { [weak self] in self?.state }
        )

        // Phase 1 — pre-mutation: collect ReducerOutcome + Reader from the behavior
        let consequence = behavior.handle(dispatched.action, preCtx)

        // Phase 2 — zero-copy mutation, then the new state goes to every observer. A provably no-op
        // action (`.unchanged` — pure routing, effect-only, `.doNothing`) notifies no one, so views never
        // re-render on actions that can't change state. There is no "about to change" moment here: the
        // view layer keeps its own snapshot and signals SwiftUI before replacing it.
        let didMutate: Bool
        switch consequence.mutation {
        case .unchanged:
            didMutate = false
        case let .mutation(mutation):
            mutation.runEndoMut(&state)
            let current = state
            stateObservers.values.forEach { $0(current) }
            didMutate = true
        }

        // Phase 4 — schedule action-driven effects (postCtx.stateGetter now reflects post-mutation state)
        let postCtx = PostReducerContext<State, Environment>(
            environment: environment,
            getter: { [weak self] in self?.state }
        )
        let effect = consequence.produce(postCtx)
        effect.components.forEach { engine.schedule($0) }

        // Phase 5 — reconcile state-driven effects. Only when state actually changed: an `.unchanged`
        // action cannot alter the desired set, so the reconcile would be a guaranteed no-op.
        if didMutate, behavior.supervises { reconcileSupervised() }
    }

    // MARK: - Effect scheduling

    private func makeSend() -> @Sendable (DispatchedAction<Action>) -> Void {
        { [weak self] dispatched in
            Task { @MainActor [weak self] in self?.process(dispatched) }
        }
    }
}
