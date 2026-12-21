// SPDX-License-Identifier: Apache-2.0

#if canImport(Observation) && canImport(SwiftUI)
    import CoreFP
    @testable import SwiftRex
    @testable import SwiftRexArchitecture
    import SwiftUI
    import Testing

    // `XFCounter` is declared in `CrossFileFeature.swift`. Lifting it here needs its `HasBehavior` and
    // `ViewFactory` conformances from another file of the same module (#239).

    // @Prisms/@Lenses require >= fileprivate.
    // swiftlint:disable private_over_fileprivate
    @Prisms
    fileprivate enum XFAction: Sendable, Equatable { case counter(XFCounter.Action) }

    @Lenses
    fileprivate struct XFState: Sendable, Equatable { var counter: XFCounter.State = .init() }
    // swiftlint:enable private_over_fileprivate

    private enum XFApp: FeatureDomain {
        typealias Action = XFAction
        typealias State = XFState
        typealias Environment = Void
    }

    @Suite("@Feature lifted from another file")
    @MainActor
    struct CrossFileFeatureTests {
        @available(iOS 17, macOS 14, tvOS 17, watchOS 10, *)
        @Test func behaviorAndViewLiftAcrossFiles() {
            let scope = ScopeOf<XFApp>.action(\.counter).state(\.counter).environment(ignore)
            let store = Store(initial: XFState(), behavior: scope.behavior(of: XFCounter.self), environment: ())
            store.dispatch(.counter(.inc))
            #expect(store.currentState.counter.count == 1)
            _ = scope.view(of: XFCounter.self, from: store, world: ())
        }
    }
#endif
