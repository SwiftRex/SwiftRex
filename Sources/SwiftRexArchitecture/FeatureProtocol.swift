// SPDX-License-Identifier: Apache-2.0

import SwiftRex
#if canImport(SwiftUI)
    import SwiftUI
#endif

/// The domain triad every feature shares — its `Action`, `State`, and `Environment`. It is the
/// `SwiftRex.Architecture` spelling of the core ``SwiftRex/Rig`` (a ``SwiftRex/Transceiver`` that also
/// reaches the world): both ``HasBehavior`` and ``ViewFactory`` refine it, so the liftable wiring (a
/// ``Relay/Scope``) can be expressed over the triad alone — one scope lifts whatever the child
/// provides via `.behavior(of:)` and/or `.view(of:from:world:)`, a behavior, a view, or both.
public typealias FeatureDomain = Rig

/// A feature that produces a ``Behavior`` — the composable, liftable behavior capability. A
/// logic-only feature (no view) can conform to just this.
public protocol HasBehavior: FeatureDomain {
    /// The feature's behavior — its reducer/effects/supervisor, composed once.
    static func behavior() -> Behavior<Action, State, Environment>
}

#if canImport(SwiftUI)
    /// A feature that builds its SwiftUI view — the view capability.
    ///
    /// `view` takes `any StoreType<Action, State>` (a concrete existential), **not** a generic
    /// `some StoreType`: a generic method returning `some View` cannot bind the ``Body`` associated
    /// type; the existential can. A `Store` or `StoreProjection` boxes into it, so callers are unaffected.
    public protocol ViewFactory: FeatureDomain {
        /// The concrete view type produced — inferred from `view`'s `some View` result.
        associatedtype Body: View

        /// Builds the feature's view from the (already scoped) store and environment — the caller
        /// supplies both, resolving the navigation crux (an environment-free view body never builds this).
        @MainActor static func view(store: any StoreType<Action, State>, environment: Environment) -> Body
    }

    /// A full feature: it both produces a ``Behavior`` and builds a view — what a ``Relay/Scope`` needs to
    /// drive **both** behavior composition and navigation from one declaration.
    ///
    /// It **re-declares** both requirements (rather than only inheriting them). That is what lets a
    /// conformer's associated types infer through the combined protocol — inheriting alone does not.
    /// It exposes only the liftable/viewable surface, never `ViewState`/`ViewAction`.
    public protocol Feature: HasBehavior, ViewFactory {
        static func behavior() -> Behavior<Action, State, Environment>
        @MainActor static func view(store: any StoreType<Action, State>, environment: Environment) -> Body
    }
#else
    /// A full feature where there is no SwiftUI: its ``Behavior`` and its view projection. The screens belong to the
    /// platform's own UI, which follows the store.
    public protocol Feature: HasBehavior {}
#endif
