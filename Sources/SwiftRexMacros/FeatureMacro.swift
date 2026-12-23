// SPDX-License-Identifier: Apache-2.0

import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// Implements `@Feature(strategy:)` — the feature macro.
///
/// - `MemberAttributeMacro` — adds `@ApplyOptics(recursively: true)` to **every** nested domain-state
///   struct/enum (`State`, `Action`, `ViewAction`, and any other nested type — a `Route`, a sub-state —
///   recursively down its own tree), skipping the non-state members `Environment`/`Content`/`Input` and
///   the `ViewState` view projection. A user attribute (`@ApplyOptics`/`@Lenses`/`@Prisms`/`@NoOptics`) on a
///   nested type wins. State declared in an *extension* of the feature isn't visible to the macro —
///   annotate that extension with `@ApplyOptics(recursively: true)` directly.
/// - `MemberMacro` — synthesises `initialState(with:)` (Void seed) when not written, and generates
///   `view(store:environment:) -> some View` (when a `Content` view exists) handing `Content` a `ViewStore`
///   (made once per view identity and kept by the generated `FeatureRoot` view) over an environment-aware
///   projection, signalling through `strategy:` (default `.automatic`: Observation on iOS 17+, Combine below;
///   nothing is gated).
/// - `ExtensionMacro` — generates the `Feature` conformance (one extension per protocol the compiler asks about: `Feature`, `HasBehavior`, `ViewFactory`) when the type has a view (a `Content`, or a
///   hand-written `view`); a view-less feature is a behavior only and conforms to `HasBehavior`. Nothing is
///   availability-gated: the view store picks Observation or Combine at runtime.
///
/// **Access follows the `enum`'s own modifier** — a `public enum` gets `public` members; a plain `enum`
/// keeps them `internal` — read from the declaration, exactly like `@BoundTo`. `ViewState`/
/// `ViewAction`/`Content` stay whatever the author wrote and are hidden behind `view()`'s opaque return.
public struct FeatureMacro: MemberAttributeMacro, MemberMacro, ExtensionMacro {
    // MARK: - MemberMacro

    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        members(of: node, providingMembersOf: declaration, in: context, generatesView: true)
    }

    /// The generated members; `generatesView` is off where there is no SwiftUI (``ViewlessFeatureMacro``).
    static func members(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        in context: some MacroExpansionContext,
        generatesView: Bool
    ) -> [DeclSyntax] {
        guard declaration.is(EnumDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: node, message: FeatureDiagnostic.mustBeEnum))
            return []
        }

        let access = accessModifier(from: declaration.modifiers)
        var members: [DeclSyntax] = []

        // `initialState(with:)` defaults to `State.init()` for the common Void-seed case. Only
        // synthesise when there is a nested `State`, no custom `Input` seed, and no user override.
        if hasMember(in: declaration, where: isType("State")),
           !hasMember(in: declaration, where: isType("Input")),
           !isWritten("initialState", in: declaration, node: node, context: context, where: isFunction("initialState")) {
            members.append("\(raw: access)static func initialState(with _: Void) -> State { .init() }")
        }

        // The view projection layer is optional. When the author omits `ViewState`/`ViewAction`, we
        // alias them to `State`/`Action` so the view (and `@BoundTo`) see the domain types directly —
        // no distinct view state, no map boilerplate, no projection indirection. Declare a `ViewState`
        // struct only when the UI needs a different shape (e.g. an Int formatted as a String).
        if !isWritten("ViewState", in: declaration, node: node, context: context, where: isType("ViewState")) {
            members.append("\(raw: access)typealias ViewState = State")
        }
        if !isWritten("ViewAction", in: declaration, node: node, context: context, where: isType("ViewAction")) {
            members.append("\(raw: access)typealias ViewAction = Action")
        }
        // `Environment` is optional too: a feature with no dependencies can omit it and gets `Void`.
        if !isWritten("Environment", in: declaration, node: node, context: context, where: isType("Environment")) {
            members.append("\(raw: access)typealias Environment = Void")
        }

        // The erased entry — generated only when the feature has a `Content` view.
        if generatesView, hasMember(in: declaration, where: isType("Content")) {
            members.append(viewMember(access: access, node: node, declaration: declaration))
            members.append(rootMember())
        }

        return members
    }

    /// Builds `view(store:environment:)`: a `FeatureRoot` that keeps the feature's `ViewStore` (made once per view
    /// identity), signalling through `strategy:` (chosen at runtime, so ungated). When a `ViewState` struct /
    /// `ViewAction` enum exists the store is projected through the (env-aware) maps — buffered before the map
    /// when the feature's `State` is `Equatable`, picked by overload resolution in `featureProjection` — and
    /// the view store is made over that projection (an unmapped axis in a mixed feature falls back to
    /// identity); otherwise it is made over the feature's store as-is.
    private static func viewMember(
        access: String,
        node: AttributeSyntax,
        declaration: some DeclGroupSyntax
    ) -> DeclSyntax {
        let strategy = strategyName(node)

        let projectsState = hasNestedStruct("ViewState", in: declaration)
        let projectsAction = hasNestedEnum("ViewAction", in: declaration)
        let source: String
        if projectsState || projectsAction {
            let stateMap = projectsState
                ? "mapState"
                : "Reader<Environment, @MainActor @Sendable (State) -> ViewState> { _ in { $0 } }"
            let actionMap = projectsAction
                ? "mapAction"
                : "Reader<Environment, @Sendable (ViewAction) -> Action> { _ in { $0 } }"
            source = "store.featureProjection(environment: environment, action: \(actionMap), state: \(stateMap))"
        } else {
            source = "store" // no view layer — the feature's store is observed as-is
        }
        // The store parameter is `any StoreType<Action, State>` (an existential — a CONCRETE type),
        // not `some StoreType<…>` (a generic parameter). A generic method returning `some View`
        // cannot bind the `ViewFactory.Body` associated type, so the feature couldn't conform to
        // `Feature`; the existential can. Callers are unaffected — a `Store` boxes into it.
        return """
        @MainActor \(raw: access)static func view(
            store: any StoreType<Action, State>,
            environment: Environment
        ) -> some View {
            FeatureRoot(\(raw: source).viewStore(.\(raw: strategy)))
        }
        """
    }

    /// The view `view(store:environment:)` returns: it keeps the feature's `ViewStore` with `@OwnedStore` (made
    /// once per view identity — the autoclosure runs only the first time) and hands it to `Content`.
    private static func rootMember() -> DeclSyntax {
        """
        @MainActor struct FeatureRoot: View {
            @OwnedStore var viewStore: ViewStore<ViewAction, ViewState>
            init(_ viewStore: @autoclosure @escaping () -> ViewStore<ViewAction, ViewState>) {
                _viewStore = OwnedStore(wrappedValue: viewStore())
            }
            var body: some View { Content(viewStore: viewStore) }
        }
        """
    }

    // MARK: - ExtensionMacro

    /// Generates the protocol conformance. A feature that builds a view — it has a `Content` (the macro
    /// generates `view()`) or a hand-written `view` — conforms to `Feature`; a view-less feature is a
    /// behavior only and conforms to `HasBehavior`. Ungated, like the generated `view()` — the view store
    /// picks Observation or Combine at runtime.
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard declaration.is(EnumDeclSyntax.self) else { return [] }

        // A `Content`, or a hand-written `view`, makes it a full `Feature`; without one it is a behavior only. The
        // same rule everywhere, so a daemon's feature conforms to the same thing on macOS and on Linux.
        let hasView = hasMember(in: declaration, where: isType("Content")) || hasMember(in: declaration, where: isFunction("view"))
        // The role lists `Feature` AND the two protocols it refines. The compiler expands an extension macro
        // only when it asks whether the type conforms to a listed protocol; from another file of the module
        // it asks about `HasBehavior` / `ViewFactory` directly (`Scope.behavior(of:)`, `view(of:…)`), so with
        // `Feature` alone listed the conformance was never seen there (#239). `protocols` holds the listed
        // ones the type doesn't conform to yet, and each gets its own extension: emitting only `: Feature`
        // for a lookup of `HasBehavior` is rejected, and a protocol the user already declared is never
        // in `protocols`, so it is never restated.
        return protocols
            .filter { hasView || $0.trimmedDescription.split(separator: ".").last == "HasBehavior" }
            .map { "extension \(raw: type.trimmedDescription): \(raw: $0.trimmedDescription) {}" as DeclSyntax }
            .compactMap { $0.as(ExtensionDeclSyntax.self) }
    }

    // MARK: - MemberAttributeMacro

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        // `ViewState` is the view projection, not domain state: never optics.
        if let structDecl = member.as(StructDeclSyntax.self), structDecl.name.text == "ViewState" {
            return []
        }

        // Every other nested struct/enum is treated as domain state and gets recursive optics
        // (`@ApplyOptics(recursively: true)` — `@Lenses` for structs, `@Prisms` for enums, all the way
        // down its own nested tree) — not just `State`/`Action`. A nested `Route`, a sub-state struct,
        // an inner enum: all covered from the one `@Feature` annotation. State the user adds in an
        // *extension* of the feature isn't visible here — annotate that extension with
        // `@ApplyOptics(recursively: true)` yourself.
        let name: String
        let attributes: AttributeListSyntax
        if let structDecl = member.as(StructDeclSyntax.self) {
            name = structDecl.name.text
            attributes = structDecl.attributes
        } else if let enumDecl = member.as(EnumDeclSyntax.self) {
            name = enumDecl.name.text
            attributes = enumDecl.attributes
        } else {
            return []
        }

        // Non-state framework members: dependencies, the view, and the seed carry no optics.
        guard !["Environment", "Content", "Input"].contains(name) else { return [] }

        // Respect a user-written optics choice — `@ApplyOptics`/`@Lenses`/`@Prisms` (custom options) or
        // `@NoOptics` (opt this type out).
        let userChoseOptics = ["ApplyOptics", "Lenses", "Prisms", "NoOptics"]
            .contains { hasAttribute($0, on: attributes) }
        return userChoseOptics ? [] : ["@ApplyOptics(recursively: true)"]
    }

    // MARK: - Private

    /// The member-access case name of a labeled argument, e.g. `strategy: .combine` → `"combine"`.
    private static func argumentCase(_ label: String, in node: AttributeSyntax) -> String? {
        guard let args = node.arguments?.as(LabeledExprListSyntax.self) else { return nil }
        for arg in args where arg.label?.text == label {
            return arg.expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
        }
        return nil
    }

    /// The access modifier the members should carry, read from the attached `enum` — `"public "`,
    /// `"package "`, `""` (internal), etc. Matches `@BoundTo`: the declaration's own access
    /// drives the generated members, so there is no `type:` argument.
    private static func accessModifier(from modifiers: DeclModifierListSyntax) -> String {
        modifiers
            .first(where: {
                switch $0.name.tokenKind {
                case .keyword(.public),
                     .keyword(.package),
                     .keyword(.internal),
                     .keyword(.fileprivate),
                     .keyword(.open):
                    true
                default:
                    false
                }
            })
            .map { "\($0.name.text) " } ?? ""
    }

    /// The `strategy:` case name; defaults to `"automatic"`.
    private static func strategyName(_ node: AttributeSyntax) -> String {
        argumentCase("strategy", in: node) ?? "automatic"
    }

    private static func hasAttribute(_ name: String, on attributes: AttributeListSyntax) -> Bool {
        attributes.contains {
            $0.as(AttributeSyntax.self)?
                .attributeName
                .as(IdentifierTypeSyntax.self)?
                .name.text == name
        }
    }

    /// Whether `declaration` has a member that `matches`, under a condition or not. Enough for the view: what is
    /// generated from it exists only where SwiftUI does.
    private static func hasMember(in declaration: some DeclGroupSyntax, where matches: (DeclSyntax) -> Bool) -> Bool {
        presence(in: declaration.memberBlock.members, where: matches) != .never
    }

    /// Whether the author wrote a member that otherwise gets a default. A macro can't tell which branch of an `#if`
    /// is compiled, so a member in only some of them is an error: neither writing the default nor leaving it out is
    /// right on every platform.
    private static func isWritten(
        _ name: String,
        in declaration: some DeclGroupSyntax,
        node: AttributeSyntax,
        context: some MacroExpansionContext,
        where matches: (DeclSyntax) -> Bool
    ) -> Bool {
        let written = presence(in: declaration.memberBlock.members, where: matches)
        if written == .sometimes {
            context.diagnose(Diagnostic(node: node, message: FeatureDiagnostic.onlyInSomeBranches(name)))
        }
        return written != .never
    }

    private enum Presence { case always, sometimes, never }

    /// In which builds `items` have a member that `matches`: an `#if` has it always when all its branches do and one
    /// of them is `#else`.
    private static func presence(in items: MemberBlockItemListSyntax, where matches: (DeclSyntax) -> Bool) -> Presence {
        let each = items.map { item -> Presence in
            guard let condition = item.decl.as(IfConfigDeclSyntax.self) else {
                return matches(item.decl) ? .always : .never
            }
            let branches = condition.clauses.map { clause -> Presence in
                clause.elements?.as(MemberBlockItemListSyntax.self).map { presence(in: $0, where: matches) } ?? .never
            }
            let hasElse = condition.clauses.contains { $0.poundKeyword.tokenKind == .poundElse }
            if branches.allSatisfy({ $0 == .never }) { return .never }
            return hasElse && branches.allSatisfy { $0 == .always } ? .always : .sometimes
        }
        if each.contains(.always) { return .always }
        return each.contains(.sometimes) ? .sometimes : .never
    }

    private static func isType(_ name: String) -> (DeclSyntax) -> Bool {
        { decl in
            decl.as(StructDeclSyntax.self)?.name.text == name
                || decl.as(EnumDeclSyntax.self)?.name.text == name
                || decl.as(ClassDeclSyntax.self)?.name.text == name
                || decl.as(ActorDeclSyntax.self)?.name.text == name
                || decl.as(TypeAliasDeclSyntax.self)?.name.text == name
        }
    }

    private static func isFunction(_ name: String) -> (DeclSyntax) -> Bool {
        { $0.as(FunctionDeclSyntax.self)?.name.text == name }
    }

    private static func hasNestedStruct(_ name: String, in declaration: some DeclGroupSyntax) -> Bool {
        hasMember(in: declaration) { $0.as(StructDeclSyntax.self)?.name.text == name }
    }

    private static func hasNestedEnum(_ name: String, in declaration: some DeclGroupSyntax) -> Bool {
        hasMember(in: declaration) { $0.as(EnumDeclSyntax.self)?.name.text == name }
    }
}
