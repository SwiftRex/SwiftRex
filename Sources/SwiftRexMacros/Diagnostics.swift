// SPDX-License-Identifier: Apache-2.0

import SwiftDiagnostics

enum FeatureDiagnostic: DiagnosticMessage {
    case mustBeEnum
    case onlyInSomeBranches(String)

    var message: String {
        switch self {
        case .mustBeEnum:
            "@Feature can only be applied to an enum"
        case let .onlyInSomeBranches(name):
            "@Feature can't tell which #if branch is compiled: declare '\(name)' outside #if, or in every branch, #else included"
        }
    }

    var diagnosticID: MessageID { MessageID(domain: "SwiftRexMacros", id: "\(self)") }
    var severity: DiagnosticSeverity { .error }
}

enum BoundToDiagnostic: DiagnosticMessage {
    case mustBeStruct
    case missingFeatureType

    var message: String {
        switch self {
        case .mustBeStruct:
            "@BoundTo can only be applied to a struct"
        case .missingFeatureType:
            "@BoundTo requires a Feature type argument — e.g. @BoundTo(MoviesFeature.self)"
        }
    }

    var diagnosticID: MessageID { MessageID(domain: "SwiftRexMacros", id: "\(self)") }
    var severity: DiagnosticSeverity { .error }
}
