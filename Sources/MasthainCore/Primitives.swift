// Primitives.swift — Typed throws, noncopyable generics, RAII POSIX sockets,
// monomorphized ~Copyable pipelines, and variadic parameter pack helpers.

public import TLS13

// MARK: - MasthainError

/// Typed error domain used across ``MasthainCore`` to avoid existential `any Error` allocations.
public enum MasthainError: Error, Equatable, Hashable, Sendable {
    /// Hostname was empty or invalid.
    case invalidHost
    /// TCP connection failed with the given POSIX error code.
    case connectFailed(code: Int32)
    /// Socket read or write failed with the given POSIX error code.
    case ioFailed(code: Int32)
    /// Remote server returned an empty or unreachable response.
    case emptyPayload
    /// Action requires a signed-in Mastodon access token.
    case authenticationRequired
    /// BlurHash digest failed validation.
    case invalidBlurHash
    /// OAuth 2.0 app registration (`/api/v1/apps`) failed on the target server.
    case oauthRegistrationFailed
    /// Could not open the local loopback listener or system browser for OAuth 2.0 sign-in.
    case oauthBrowserLaunchFailed
    /// OAuth 2.0 browser authorization was cancelled or timed out.
    case oauthCancelledOrTimedOut
    /// OAuth 2.0 authorization code exchange (`/api/v1/oauth/token`) failed.
    case oauthTokenExchangeFailed
}

/// Cold-path error helper kept out of hot instruction caches via `@inline(never)`.
@inline(never)
public func failConnect(_ code: Int32) throws(MasthainError) -> Never {
    throw .connectFailed(code: code)
}

/// Cold-path error helper kept out of hot instruction caches via `@inline(never)`.
@inline(never)
public func failIO(_ code: Int32) throws(MasthainError) -> Never {
    throw .ioFailed(code: code)
}

// MARK: - OwnedSlot & FetchOutcome (Noncopyable Generics)

/// A generic single-owner container supporting both copyable and noncopyable (`~Copyable`) values.
///
/// Conforms conditionally to `Copyable` whenever `Value: Copyable`.
public struct OwnedSlot<Value: ~Copyable>: ~Copyable {
    @usableFromInline var storage: Value

    /// Creates an owned slot consuming `value`.
    @inline(always)
    public init(_ value: consuming Value) {
        self.storage = value
    }

    /// Borrows the stored value without copying or moving ownership.
    @inline(always)
    public borrowing func borrow<R>(_ body: (borrowing Value) -> R) -> R {
        body(storage)
    }

    /// Mutates the stored value in place.
    @inline(always)
    public mutating func modify<R>(_ body: (inout Value) -> R) -> R {
        body(&storage)
    }

    /// Consumes the slot and returns its stored value.
    @inline(always)
    public consuming func take() -> Value {
        storage
    }
}

extension OwnedSlot: Copyable where Value: Copyable {}
extension OwnedSlot: Sendable where Value: Sendable & ~Copyable {}

/// A noncopyable generic result enum pairing typed ``MasthainError`` failures with noncopyable payloads.
public enum FetchOutcome<Payload: ~Copyable>: ~Copyable {
    /// Successful payload transfer.
    case ok(Payload)
    /// Typed failure without existential boxing.
    case failed(MasthainError)

    /// Consumes the outcome and either returns the payload or throws a typed ``MasthainError``.
    @inline(always)
    public consuming func unwrap() throws(MasthainError) -> Payload {
        switch consume self {
        case .ok(let payload): return payload
        case .failed(let error): throw error
        }
    }
}

// MARK: - ScopedSocket (RAII Noncopyable POSIX Socket backed by TLS13.TCPConnection)

/// A single-owner POSIX TCP socket backed by ``TLS13/TCPConnection``.
///
/// Calling ``close()`` closes the descriptor and suppresses `deinit` via `discard self`;
/// dropping the socket without calling ``close()`` closes it automatically in `deinit`.
public struct ScopedSocket: ~Copyable {
    private var connection: TCPConnection?

    /// Underlying POSIX file descriptor (or `-1` if sentinel).
    public var fd: Int32 {
        switch connection {
        case .some(let conn): conn.fd
        case .none: -1
        }
    }

    /// Connects a POSIX TCP socket to `host:port`.
    ///
    /// - Parameters:
    ///   - host: Remote hostname or IP address.
    ///   - port: Remote TCP port.
    /// - Throws: ``MasthainError/invalidHost`` or ``MasthainError/connectFailed(code:)``.
    public init(host: String, port: UInt16) throws(MasthainError) {
        guard !host.isEmpty else { throw .invalidHost }
        do {
            self.connection = try TCPConnection(host: host, port: port)
        } catch {
            try failConnect(-1)
        }
    }

    /// Creates an inactive sentinel socket handle (for deterministic lifecycle tests).
    public init(rawDescriptor fd: Int32) {
        _ = fd
        self.connection = nil
    }

    /// Writes borrowed bytes from `data` to the socket.
    public borrowing func write(_ data: borrowing Span<UInt8>) throws(MasthainError) -> Int {
        switch connection {
        case .some(let conn):
            do {
                try conn.writeAll(data)
                return data.count
            } catch {
                try failIO(-1)
            }
        case .none:
            try failIO(-1)
        }
    }

    /// Explicitly closes the descriptor and consumes `self`.
    public consuming func close() {
        if let conn = connection.take() {
            conn.close()
        }
    }
}

// MARK: - Monomorphized Status Normalization Pipeline

/// A noncopyable-capable normalization stage applied to parsed ``MastodonStatus`` values.
public protocol StatusStage: ~Copyable {
    /// Normalizes `status` in place.
    func transform(_ status: inout MastodonStatus)
}

/// Statically composes two ``StatusStage`` stages with zero existential boxing.
public struct StageChain<First: StatusStage & ~Copyable, Second: StatusStage & ~Copyable>: StatusStage, ~Copyable {
    public let first: First
    public let second: Second

    @inline(always)
    public init(_ first: consuming First, _ second: consuming Second) {
        self.first = first
        self.second = second
    }

    @inline(always)
    public func transform(_ status: inout MastodonStatus) {
        first.transform(&status)
        second.transform(&status)
    }
}

extension StageChain: Copyable where First: Copyable, Second: Copyable {}
extension StageChain: Sendable where First: Sendable & ~Copyable, Second: Sendable & ~Copyable {}

/// Result builder that fuses multiple ``StatusStage`` stages into one monomorphized ``StageChain``.
@resultBuilder
public enum StatusPipelineBuilder {
    @inline(always)
    public static func buildPartialBlock<S: StatusStage & ~Copyable>(first: consuming S) -> S { first }

    @inline(always)
    public static func buildPartialBlock<A: StatusStage & ~Copyable, B: StatusStage & ~Copyable>(
        accumulated: consuming A,
        next: consuming B
    ) -> StageChain<A, B> {
        StageChain(accumulated, next)
    }
}

/// A compile-time fused normalization pipeline for incoming Mastodon timeline batches.
public struct StatusPipeline<Root: StatusStage & ~Copyable>: ~Copyable {
    public let root: Root

    @inline(always)
    public init(@StatusPipelineBuilder _ build: () -> Root) {
        self.root = build()
    }

    /// Applies every stage in order across `statuses` in place.
    @inline(always)
    public borrowing func runAll(on statuses: inout [MastodonStatus]) {
        for i in statuses.indices {
            root.transform(&statuses[i])
        }
    }
}

extension StatusPipeline: Copyable where Root: Copyable {}
extension StatusPipeline: Sendable where Root: Sendable & ~Copyable {}

/// Populates an empty `displayName` with the account's `username` during ingestion.
public struct NormalizeAuthorStage: StatusStage, Sendable {
    public init() {}

    @inline(always)
    public func transform(_ status: inout MastodonStatus) {
        if status.account.displayName.isEmpty {
            status.account.displayName = status.account.username
        }
    }
}

/// Ensures posts carrying a content warning also mark attached media sensitive.
public struct EnforceCWMediaGuardStage: StatusStage, Sendable {
    public init() {}

    @inline(always)
    public func transform(_ status: inout MastodonStatus) {
        if !status.spoilerText.isEmpty && !status.attachments.isEmpty && !status.sensitive {
            status.sensitive = true
        }
    }
}

/// Defaults missing ISO-639 language tags to `"und"` inline in `SmallUTF8<8>`.
public struct DefaultLanguageStage: StatusStage, Sendable {
    public init() {}

    @inline(always)
    public func transform(_ status: inout MastodonStatus) {
        if status.language.isEmpty {
            status.language = SmallUTF8<8>("und")
        }
    }
}

// MARK: - Monomorphized Borrowing Filter Predicate Chain

/// A noncopyable-capable status filter predicate that borrows each status with zero ARC traffic.
public protocol StatusPredicate: ~Copyable {
    /// Evaluates whether `status` should be shown, warned, or hidden.
    func evaluate(_ status: borrowing MastodonStatus) -> FilterDecision
}

/// Statically combines two ``StatusPredicate`` rules with short-circuiting `.hide` priority.
public struct PredicateChain<A: StatusPredicate & ~Copyable, B: StatusPredicate & ~Copyable>: StatusPredicate, ~Copyable {
    public let first: A
    public let second: B

    @inline(always)
    public init(_ first: consuming A, _ second: consuming B) {
        self.first = first
        self.second = second
    }

    @inline(always)
    public func evaluate(_ status: borrowing MastodonStatus) -> FilterDecision {
        let r1 = first.evaluate(status)
        if case .hide = r1 { return .hide }
        let r2 = second.evaluate(status)
        if case .hide = r2 { return .hide }
        if case .warn = r1 { return r1 }
        return r2
    }
}

extension PredicateChain: Copyable where A: Copyable, B: Copyable {}
extension PredicateChain: Sendable where A: Sendable & ~Copyable, B: Sendable & ~Copyable {}

/// Result builder that fuses ``StatusPredicate`` values into one zero-allocation ``PredicateChain``.
@resultBuilder
public enum FilterChainBuilder {
    @inline(always)
    public static func buildPartialBlock<P: StatusPredicate & ~Copyable>(first: consuming P) -> P { first }

    @inline(always)
    public static func buildPartialBlock<A: StatusPredicate & ~Copyable, B: StatusPredicate & ~Copyable>(
        accumulated: consuming A,
        next: consuming B
    ) -> PredicateChain<A, B> {
        PredicateChain(accumulated, next)
    }
}

/// A statically compiled status predicate chain with zero heap or existential overhead.
public struct CompiledFilterChain<Root: StatusPredicate & ~Copyable>: ~Copyable {
    public let root: Root

    @inline(always)
    public init(@FilterChainBuilder _ build: () -> Root) {
        self.root = build()
    }

    /// Evaluates the fused predicate chain against a borrowed status.
    @inline(always)
    public borrowing func evaluate(_ status: borrowing MastodonStatus) -> FilterDecision {
        root.evaluate(status)
    }
}

extension CompiledFilterChain: Copyable where Root: Copyable {}
extension CompiledFilterChain: Sendable where Root: Sendable & ~Copyable {}

/// Case-insensitive SIMD keyword predicate backed by inline `SmallUTF8<32>` storage.
public struct InlineKeywordPredicate: StatusPredicate, Sendable {
    public let title: String
    public let keyword: SmallUTF8<32>
    public let action: FilterAction

    public init(title: String, keyword: String, action: FilterAction) {
        self.title = title
        self.keyword = SmallUTF8<32>(keyword)
        self.action = action
    }

    @inline(always)
    public func evaluate(_ status: borrowing MastodonStatus) -> FilterDecision {
        guard !keyword.isEmpty else { return .show }
        let kw = keyword.span
        if containsASCIICaseInsensitive(status.contentHTML.utf8Span.span, kw)
            || (!status.spoilerText.isEmpty && containsASCIICaseInsensitive(status.spoilerText.utf8Span.span, kw))
        {
            return action == .hide ? .hide : .warn(title: title)
        }
        return .show
    }
}

/// Optional predicate flagging automated bot accounts.
public struct BotNoticePredicate: StatusPredicate, Sendable {
    public let warnBots: Bool

    public init(warnBots: Bool = false) {
        self.warnBots = warnBots
    }

    @inline(always)
    public func evaluate(_ status: borrowing MastodonStatus) -> FilterDecision {
        if warnBots && status.account.isBot {
            return .warn(title: "Automated Account")
        }
        return .show
    }
}

// MARK: - Variadic Parameter Packs & Generic Int Parameter Folds

/// Returns the static count of arguments in a heterogeneous variadic parameter pack.
public func packArity<each T>(_ values: repeat each T) -> Int {
    var count = 0
    for _ in repeat each values { count &+= 1 }
    return count
}

/// Applies matched transform closures across a heterogeneous parameter pack with zero heap allocation.
public func mapPack<each T, each U>(
    _ values: repeat each T,
    using transforms: repeat (each T) -> each U
) -> (repeat each U) {
    (repeat (each transforms)(each values))
}

/// Evaluates whether every Boolean flag in a stack-allocated `InlineArray<N, Bool>` is `true`.
@inline(always)
public func allInlineTrue<let N: Int>(_ flags: borrowing InlineArray<N, Bool>) -> Bool {
    for i in 0..<N where !flags[i] { return false }
    return true
}
