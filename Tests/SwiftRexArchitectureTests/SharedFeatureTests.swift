// SPDX-License-Identifier: Apache-2.0

import CoreFP
@testable import SwiftRex
import SwiftRexArchitecture
#if canImport(SwiftUI)
    import SwiftUI
#endif
import Testing

// One `@Feature`, as an app shared with Android writes it: a view where SwiftUI is, none elsewhere. This file has no
// guard of its own, so it runs on every platform.

@Feature
enum SharedCounter {
    struct State: Sendable, Equatable { var count = 0 }
    enum Action: Sendable, Equatable { case inc }
    struct Environment: Sendable { var step: Int }
    struct ViewState: Sendable, Equatable { var text: String }

    static let mapState = Reader<Environment, @MainActor @Sendable (State) -> ViewState> { env in { ViewState(text: "\($0.count) by \(env.step)") } }

    static func behavior() -> Behavior<Action, State, Environment> {
        .handle { action, _ in
            switch action {
            case .inc: .reduce { $0.count += 1 }
            }
        }
    }

    #if canImport(SwiftUI)
        typealias Content = SharedCounterView
    #endif
}

#if canImport(SwiftUI)
    @BoundTo(SharedCounter.self)
    struct SharedCounterView: View { var body: some View { Text(viewStore.state.text) } }
#endif

// A feature with no view anywhere (a daemon's), whose environment differs per platform: every branch has one.
@Feature
enum Daemon {
    struct State: Sendable, Equatable { var beats = 0 }
    enum Action: Sendable, Equatable { case beat }
    #if canImport(SwiftUI)
        struct Environment: Sendable { var step: Int }
    #else
        struct Environment: Sendable { var step: Int }
    #endif

    static func behavior() -> Behavior<Action, State, Environment> {
        .handle { action, _ in
            switch action {
            case .beat: .reduce { $0.beats += 1 }
            }
        }
    }
}

// @Prisms/@Lenses require >= fileprivate.
// swiftlint:disable private_over_fileprivate
@Prisms
fileprivate enum SharedAction: Sendable, Equatable { case counter(SharedCounter.Action), daemon(Daemon.Action) }

@Lenses
fileprivate struct SharedState: Sendable, Equatable { var counter = SharedCounter.State(); var daemon = Daemon.State() }
// swiftlint:enable private_over_fileprivate

private enum SharedApp: FeatureDomain {
    typealias Action = SharedAction
    typealias State = SharedState
    typealias Environment = SharedCounter.Environment
}

@Suite("A @Feature shared with a platform without SwiftUI")
@MainActor
struct SharedFeatureTests {
    private let scope = ScopeOf<SharedApp>.action(\.counter).state(\.counter).environment { $0 }

    private func behavior<F: Feature>(of _: F.Type) -> Behavior<F.Action, F.State, F.Environment> { F.behavior() }

    @Test func aScopeLiftsItsBehavior() {
        let store = Store(initial: SharedState(), behavior: scope.behavior(of: SharedCounter.self), environment: .init(step: 1))
        store.dispatch(.counter(.inc))
        #expect(store.currentState.counter.count == 1)
    }

    @Test func aFeatureWithNoViewAnywhereIsLiftedToo() {
        let daemon = ScopeOf<SharedApp>.action(\.daemon).state(\.daemon).environment { Daemon.Environment(step: $0.step) }
        let store = Store(initial: SharedState(), behavior: daemon.behavior(of: Daemon.self), environment: .init(step: 1))
        store.dispatch(.daemon(.beat))
        #expect(store.currentState.daemon.beats == 1)
    }

    @Test func itIsAFeature() {
        let store = Store(initial: SharedCounter.initialState(with: ()), behavior: behavior(of: SharedCounter.self), environment: .init(step: 1))
        store.dispatch(.inc)
        #expect(store.currentState.count == 1)
    }

    @Test func itsStateIsProjectedForAnyView() {
        #expect(SharedCounter.mapState(.init(step: 2))(.init(count: 3)) == .init(text: "3 by 2"))
    }

    #if canImport(SwiftUI)
        @Test func aContentInsideAConditionBuildsTheView() {
            let store = Store(initial: SharedState(), behavior: scope.behavior(of: SharedCounter.self), environment: .init(step: 1))
            _ = scope.view(of: SharedCounter.self, from: store, world: .init(step: 1))
        }
    #endif
}
