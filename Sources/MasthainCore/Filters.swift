// What somebody doesn't want to see.

import Loom

public enum FilterAction: UInt8, Equatable, Hashable, Sendable {
    /// Says that something is there.
    case warn
    case hide
}

/// Posts with some words in them, or of one account.
public struct FilterRule: Equatable, Hashable, Identifiable, Sendable {
    public enum Subject: Equatable, Hashable, Sendable { case words(String), account(String) }
    public let id: Int, subject: Subject, action: FilterAction

    public var title: String { switch subject { case .words(let w): w; case .account(let a): "@\(a)" } }
}

public enum FilterDecision: Equatable, Sendable {
    case show
    /// - Parameter title: Of the rule.
    case warn(title: String)
    case hide
}

public struct StatusFilter: Equatable, Sendable {
    public private(set) var rules: [FilterRule] = []
    public var hidesBoosts = false, hidesReplies = false

    public init() {}

    public mutating func add(_ subject: FilterRule.Subject, _ action: FilterAction) {
        rules.removeAll { $0.subject == subject }
        rules.append(FilterRule(id: (rules.map { $0.id }.max() ?? 0) + 1, subject: subject, action: action))
    }
    public mutating func remove(_ id: Int) { rules.removeAll { $0.id == id } }

    /// Looks at what people see of a post, so neither at its HTML nor at where its links lead.
    public func decide(_ status: MastodonStatus) -> FilterDecision {
        if hidesBoosts && status.rebloggedBy != nil || hidesReplies && status.inReplyToId != nil { return .hide }
        if rules.isEmpty { return .show }
        let text = (status.spoilerText + "\n" + HTMLToRichText.convert(status.contentHTML).string).lowercased()
        var decision = FilterDecision.show
        for rule in rules {
            let isIt = switch rule.subject {
            case .words(let words): containsASCIICaseInsensitive(text.utf8Span.span, words.lowercased().utf8Span.span)
            case .account(let name): status.account.acct == name || status.rebloggedBy?.acct == name
            }
            if !isIt { continue }
            if rule.action == .hide { return .hide }
            if decision == .show { decision = .warn(title: rule.title) }
        }
        return decision
    }
}
