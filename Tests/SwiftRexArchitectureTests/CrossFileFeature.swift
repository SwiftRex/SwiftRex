// SPDX-License-Identifier: Apache-2.0

#if canImport(Observation) && canImport(SwiftUI)
    import SwiftRex
    import SwiftRexArchitecture
    import SwiftUI

    // A `@Feature` alone in its file. `CrossFileFeatureTests.swift` lifts it through a scope from another file
    // of the same module, which only compiles when the macro's conformances are visible across files (#239).
    // Keep anything that lifts or builds `XFCounter` out of this file, or the test stops proving that.
    @Feature
    enum XFCounter {
        struct State: Sendable, Equatable { var count = 0 }
        enum Action: Sendable, Equatable { case inc }
        static func behavior() -> Behavior<Action, State, Environment> {
            .reduce { action, state in
                switch action {
                case .inc: state.count += 1
                }
            }
        }

        typealias Content = XFCounterView
    }

    @BoundTo(XFCounter.self)
    struct XFCounterView: View { var body: some View { Text(verbatim: "\(viewStore.state.count)") } }
#endif
