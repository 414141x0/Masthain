// Client.swift — FuzzyMatcherSIMD, StatusFilterEngine, HTTPCodec, and live MastodonClient<Transport>.

import Parallel
import SIMDKit
import TLS

// MARK: - FuzzyMatcherSIMD

/// Zero-copy fuzzy matcher over `UTF8Span` / `Span<UInt8>` with sequential match bonuses.
public enum FuzzyMatcherSIMD {
    /// Scores how well `pattern` fuzzy-matches `text` without allocating lowercase strings.
    public static func match(pattern: String, text: String) -> (matched: Bool, score: Int) {
        matchSpans(pattern: pattern.utf8Span.span, text: text.utf8Span.span)
    }

    @inline(always)
    private static func foldASCII(_ b: UInt8) -> UInt8 {
        (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
    }

    /// Evaluates fuzzy match quality directly over borrowed UTF-8 byte spans.
    public static func matchSpans(pattern: borrowing Span<UInt8>, text: borrowing Span<UInt8>) -> (matched: Bool, score: Int) {
        if pattern.count == 0 { return (true, 0) }
        if text.count == 0 { return (false, -1) }

        var pIdx = 0
        var sIdx = 0
        var lastMatch = -1
        var score = 0

        while pIdx < pattern.count && sIdx < text.count {
            if foldASCII(pattern[pIdx]) == foldASCII(text[sIdx]) {
                let prev = lastMatch >= 0 ? lastMatch : 0
                let dist = sIdx &- prev
                if dist > 1 { score &-= (dist &- 1) }
                lastMatch = sIdx
                pIdx &+= 1
                sIdx &+= 1
                score &+= 2
            } else {
                sIdx &+= 1
                if sIdx >= text.count {
                    pIdx &+= 1
                    sIdx = lastMatch >= 0 ? (lastMatch &+ 1) : 0
                    score &-= 2
                }
            }
        }
        return (score > 0, score)
    }
}

// MARK: - StatusFilterEngine

/// Action applied when a keyword filter matches a status.
public enum FilterAction: UInt8, Equatable, Hashable, Sendable {
    case warn = 0
    case hide = 1
}

/// A user-configured keyword mute or content-warning rule stored inline in ``SmallUTF8``.
public struct FilterRule: Equatable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let title: String
    public let keyword: SmallUTF8<48>
    public let action: FilterAction
    public var isEnabled: Bool

    public init(id: Int, title: String, keyword: String, action: FilterAction = .warn, isEnabled: Bool = true) {
        self.id = id
        self.title = title
        self.keyword = SmallUTF8<48>(keyword)
        self.action = action
        self.isEnabled = isEnabled
    }
}

/// Outcome of evaluating filter rules against a ``MastodonStatus``.
public enum FilterDecision: Equatable, Sendable {
    case show
    case warn(title: String)
    case hide
}

/// Mutable state owned inside ``StatusFilterEngine``'s `UniqueBox`.
public struct FilterCacheState: Sendable {
    public var generation: Int = 1
    public var rules: [FilterRule] = []
    public var hideBoosts: Bool = false
    public var hideReplies: Bool = false
    public init() {}
}

/// Generation-tracked keyword and boost/reply filter engine boxed in `UniqueBox`.
public struct StatusFilterEngine: ~Copyable, Sendable {
    private var state: UniqueBox<FilterCacheState>

    /// Creates a filter engine with clean defaults.
    public init() {
        self.state = UniqueBox(FilterCacheState())
    }

    public var generation: Int { state.value.generation }
    public var rules: [FilterRule] { state.value.rules }

    public var hideBoosts: Bool {
        get { state.value.hideBoosts }
        set { state.value.hideBoosts = newValue; state.value.generation &+= 1 }
    }

    public var hideReplies: Bool {
        get { state.value.hideReplies }
        set { state.value.hideReplies = newValue; state.value.generation &+= 1 }
    }

    /// Adds a new keyword filter rule.
    public mutating func addRule(title: String, keyword: String, action: FilterAction) {
        let nextID = (state.value.rules.last?.id ?? 0) &+ 1
        state.value.rules.append(FilterRule(id: nextID, title: title, keyword: keyword, action: action, isEnabled: true))
        state.value.generation &+= 1
    }

    /// Toggles an existing rule by identifier.
    public mutating func toggleRule(id: Int) {
        for i in state.value.rules.indices where state.value.rules[i].id == id {
            state.value.rules[i].isEnabled.toggle()
            state.value.generation &+= 1
        }
    }

    /// Removes a rule by identifier.
    public mutating func removeRule(id: Int) {
        state.value.rules.removeAll { $0.id == id }
        state.value.generation &+= 1
    }

    /// Evaluates active filters against a borrowed status with zero ARC traffic.
    public func evaluate(_ status: borrowing MastodonStatus) -> FilterDecision {
        if state.value.hideBoosts && status.rebloggedBy != nil { return .hide }
        if state.value.hideReplies && status.inReplyToId != nil { return .hide }

        let bodyBytes = status.contentHTML.utf8Span.span
        let cwBytes = status.spoilerText.utf8Span.span
        var warnTitle: String? = nil

        for rule in state.value.rules where rule.isEnabled && !rule.keyword.isEmpty {
            let kw = rule.keyword.span
            if containsASCIICaseInsensitive(bodyBytes, kw) || containsASCIICaseInsensitive(cwBytes, kw) {
                if rule.action == .hide { return .hide }
                warnTitle = rule.title
            }
        }
        if let warnTitle { return .warn(title: warnTitle) }
        return .show
    }
}

// MARK: - HTTPCodec (Zero-Copy OutputSpan Encoder & RawSpan Link Header Parser)

/// Non-escapable parsed HTTP/1.1 response view slicing directly into a raw response buffer.
public struct HTTPResponseView: ~Escapable {
    public let statusCode: Int
    public let body: Span<UInt8>
    public let nextMaxID: Span<UInt8>

    @_lifetime(copy body, copy nextMaxID)
    public init(statusCode: Int, body: Span<UInt8>, nextMaxID: Span<UInt8>) {
        self.statusCode = statusCode
        self.body = body
        self.nextMaxID = nextMaxID
    }
}

/// Zero-copy HTTP/1.1 request encoder (`OutputSpan<UInt8>`) and response/pagination parser (`Span<UInt8>`).
public enum HTTPCodec {
    /// Writes an HTTP/1.1 GET request directly into `out`.
    public static func encodeGET(host: String, path: String, into out: inout OutputSpan<UInt8>) {
        WireEncoder.writeASCII("GET ", into: &out)
        WireEncoder.writeASCII(path, into: &out)
        WireEncoder.writeASCII(" HTTP/1.1\r\nHost: ", into: &out)
        WireEncoder.writeASCII(host, into: &out)
        WireEncoder.writeASCII("\r\nUser-Agent: Masthain/1.0\r\nAccept: application/json\r\nConnection: close\r\n\r\n", into: &out)
    }

    /// Parses status code, `Link: ... max_id=...` pagination cursor, and body slice directly from `raw`.
    @_lifetime(copy raw)
    public static func parseResponse(_ raw: Span<UInt8>) -> HTTPResponseView? {
        var cur = ByteCursor(raw)
        guard let sp1 = cur.findNext(where: { $0 .== 0x20 }) else { return nil }
        cur.position = sp1 &+ 1
        var status = 0
        for _ in 0..<3 {
            guard let b = cur.peek, b >= 0x30 && b <= 0x39 else { return nil }
            status = status &* 10 &+ Int(b &- 0x30)
            cur.advance()
        }

        var bodyStart = raw.count
        var scan = cur.position
        while scan &+ 3 < raw.count {
            guard let cr = raw.bytes.firstByte(from: scan, where: { $0 .== 0x0D }) else { break }
            if cr &+ 3 < raw.count && raw[cr &+ 1] == 0x0A && raw[cr &+ 2] == 0x0D && raw[cr &+ 3] == 0x0A {
                bodyStart = cr &+ 4
                break
            }
            scan = cr &+ 1
        }

        var nextMaxStart = 0
        var nextMaxEnd = 0
        let maxKey = "max_id=".utf8Span.span
        var i = 0
        while i &+ maxKey.count < bodyStart {
            var m = true
            for k in 0..<maxKey.count where raw[i &+ k] != maxKey[k] { m = false; break }
            if m {
                let s = i &+ maxKey.count
                var e = s
                while e < bodyStart && raw[e] >= 0x30 && raw[e] <= 0x39 { e &+= 1 }
                nextMaxStart = s
                nextMaxEnd = e
                break
            }
            i &+= 1
        }

        return HTTPResponseView(
            statusCode: status,
            body: raw.extracting(bodyStart..<raw.count),
            nextMaxID: raw.extracting(nextMaxStart..<nextMaxEnd)
        )
    }
}

// MARK: - Parametrically Polymorphic Mastodon Transport & Client

/// Statically dispatched network transport protocol borrowing response `Span<UInt8>` with zero extra copies.
public protocol MastodonTransport: Sendable {
    /// Executes an HTTP request and borrows the raw response bytes into `body`.
    func withRequest(
        method: String,
        url: String,
        accessToken: String,
        jsonBody: [UInt8],
        maxBytes: Int,
        _ body: (Span<UInt8>) -> Void
    )
}

/// Live HTTPS transport backed purely by our Embedded Swift ``TLS/HTTPSClient``
/// (`CryptoCore` X25519/P-256/P-384 + ChaCha20-Poly1305/AES-GCM + X.509 + `ByteCodecs` gzip).
/// Zero `/usr/bin/curl`, zero `URLSession`, zero Apple frameworks.
public struct LiveHTTPTransport: MastodonTransport, Sendable {
    public init() {}

    @inline(never)
    public func withRequest(
        method: String,
        url: String,
        accessToken: String,
        jsonBody: [UInt8],
        maxBytes: Int,
        _ body: (Span<UInt8>) -> Void
    ) {
        guard let response = try? HTTPSClient.request(
            method: method,
            url: url,
            accessToken: accessToken,
            jsonBody: jsonBody,
            maxBytes: maxBytes
        ),
              response.statusCode >= 200,
              response.statusCode < 300,
              !response.body.isEmpty
        else {
            return
        }
        body(response.body.span)
    }
}

/// Percent-encodes a UTF-8 query or path component using `OutputSpan<UInt8>` (zero Foundation).
public func percentEncodeURLComponent(_ value: String) -> String {
    let bytes = value.utf8Span.span
    let hex: InlineArray<16, UInt8> = [
        0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
        0x38, 0x39, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46,
    ]
    let encoded = [UInt8](capacity: bytes.count &* 3) { out in
        for i in 0..<bytes.count {
            let b = bytes[i]
            let isUnreserved = (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
                || (b >= 0x30 && b <= 0x39) || b == 0x2D || b == 0x5F || b == 0x2E || b == 0x7E
            if isUnreserved {
                out.append(b)
            } else {
                out.append(0x25) // '%'
                out.append(hex[Int(b >> 4)])
                out.append(hex[Int(b & 0x0F)])
            }
        }
    }
    return String(decoding: encoded, as: UTF8.self)
}

/// Generic Mastodon REST v1/v2 client statically parameterized over any ``MastodonTransport``.
public struct MastodonClient<Transport: MastodonTransport>: Sendable {
    public let transport: Transport

    public init(transport: Transport) {
        self.transport = transport
    }

    private func endpointURL(session: SessionCredentials, path: String) -> String {
        "https://\(session.instance)\(path)"
    }

    private func normalize(_ statuses: inout [MastodonStatus]) {
        let pipeline = StatusPipeline {
            NormalizeAuthorStage()
            EnforceCWMediaGuardStage()
            DefaultLanguageStage()
        }
        pipeline.runAll(on: &statuses)
    }

    /// Fetches a live Mastodon timeline (`home`, `local`, `federated`, `trending`, or `bookmarks`).
    public func fetchTimeline(
        session: SessionCredentials,
        kind: TimelineKind,
        maxID: String? = nil,
        limit: Int = 20
    ) throws(MasthainError) -> [MastodonStatus] {
        if kind.requiresAuth && !session.isSignedIn { throw .authenticationRequired }
        var path: String = switch kind {
        case .home: "/api/v1/timelines/home?limit=\(limit)"
        case .local: "/api/v1/timelines/public?local=true&limit=\(limit)"
        case .federated: "/api/v1/timelines/public?limit=\(limit)"
        case .trending: "/api/v1/trends/statuses?limit=\(limit)"
        case .bookmarks: "/api/v1/bookmarks?limit=\(limit)"
        }
        if let maxID, !maxID.isEmpty {
            path += "&max_id=\(percentEncodeURLComponent(maxID))"
        }
        var statuses: [MastodonStatus]? = nil
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: path),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 768 * 1024
        ) { span in
            var parsed = MasthainJSON.parseStatuses(span, instanceDomain: session.instance)
            normalize(&parsed)
            statuses = parsed
        }
        guard let statuses else { throw .emptyPayload }
        return statuses
    }

    /// Fetches live public statuses tagged with `#tag` (`/api/v1/timelines/tag/:tag`).
    public func fetchHashtagTimeline(session: SessionCredentials, tag: String, limit: Int = 20) throws(MasthainError) -> [MastodonStatus] {
        let clean = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        let path = "/api/v1/timelines/tag/\(percentEncodeURLComponent(clean))?limit=\(limit)"
        var statuses: [MastodonStatus]? = nil
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: path),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 768 * 1024
        ) { span in
            var parsed = MasthainJSON.parseStatuses(span, instanceDomain: session.instance)
            normalize(&parsed)
            statuses = parsed
        }
        guard let statuses else { throw .emptyPayload }
        return statuses
    }

    /// Fetches real ancestor and reply thread context for `statusID` (`/api/v1/statuses/:id/context`).
    public func fetchContext(session: SessionCredentials, statusID: String) -> StatusContext {
        let path = "/api/v1/statuses/\(percentEncodeURLComponent(statusID))/context"
        var ctx = StatusContext()
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: path),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 512 * 1024
        ) { span in
            let parsed = MasthainJSON.parseStatusContext(span, instanceDomain: session.instance)
            var anc = parsed.ancestors
            var desc = parsed.descendants
            normalize(&anc)
            normalize(&desc)
            ctx = StatusContext(ancestors: anc, descendants: desc)
        }
        return ctx
    }

    /// Fetches recent statuses authored by `accountID` (`/api/v1/accounts/:id/statuses`).
    public func fetchAccountStatuses(
        session: SessionCredentials,
        accountID: String,
        limit: Int = 20,
        onlyMedia: Bool = false,
        excludeReplies: Bool = false
    ) -> [MastodonStatus] {
        var path = "/api/v1/accounts/\(percentEncodeURLComponent(accountID))/statuses?limit=\(limit)"
        path += excludeReplies ? "&exclude_replies=true" : "&exclude_replies=false"
        if onlyMedia { path += "&only_media=true" }
        var out: [MastodonStatus] = []
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: path),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 768 * 1024
        ) { span in
            var parsed = MasthainJSON.parseStatuses(span, instanceDomain: session.instance)
            normalize(&parsed)
            out = parsed
        }
        return out
    }

    /// Fetches relationship states for one or more account IDs (`/api/v1/accounts/relationships`).
    public func fetchRelationships(session: SessionCredentials, accountIDs: [String]) -> [AccountRelationship] {
        guard session.isSignedIn, !accountIDs.isEmpty else { return [] }
        var query = ""
        for (i, id) in accountIDs.enumerated() {
            query += (i == 0 ? "?" : "&") + "id[]=\(percentEncodeURLComponent(id))"
        }
        var out: [AccountRelationship] = []
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: "/api/v1/accounts/relationships\(query)"),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 128 * 1024
        ) { span in
            out = MasthainJSON.parseRelationships(span)
        }
        return out
    }

    /// Follows or unfollows `accountID` (`POST /api/v1/accounts/:id/follow` or `unfollow`).
    public func setFollowing(session: SessionCredentials, accountID: String, follow: Bool) -> AccountRelationship? {
        guard session.isSignedIn else { return nil }
        let action = follow ? "follow" : "unfollow"
        let path = "/api/v1/accounts/\(percentEncodeURLComponent(accountID))/\(action)"
        var rel: AccountRelationship? = nil
        transport.withRequest(
            method: "POST",
            url: endpointURL(session: session, path: path),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 64 * 1024
        ) { span in
            rel = MasthainJSON.parseSingleRelationship(span)
        }
        return rel
    }

    /// Fetches live trending hashtags (`/api/v1/trends/tags`).
    public func fetchTrendingTags(session: SessionCredentials, limit: Int = 12) -> [TrendingTag] {
        var tags: [TrendingTag] = []
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: "/api/v1/trends/tags?limit=\(limit)"),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 256 * 1024
        ) { span in
            tags = MasthainJSON.parseTrendingTags(span)
        }
        return tags
    }

    /// Fetches live trending news/links (`/api/v1/trends/links`).
    public func fetchTrendingLinks(session: SessionCredentials, limit: Int = 10) -> [MastodonCard] {
        var links: [MastodonCard] = []
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: "/api/v1/trends/links?limit=\(limit)"),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 256 * 1024
        ) { span in
            links = MasthainJSON.parseTrendingLinks(span)
        }
        return links
    }

    /// Executes a live server search (`/api/v2/search`) for accounts, hashtags, and statuses.
    public func search(session: SessionCredentials, query: String, limit: Int = 10) -> SearchResults {
        let q = percentEncodeURLComponent(query)
        var res = SearchResults()
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: "/api/v2/search?q=\(q)&limit=\(limit)"),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 512 * 1024
        ) { span in
            let parsed = MasthainJSON.parseSearchResults(span, instanceDomain: session.instance)
            var st = parsed.statuses
            normalize(&st)
            res = SearchResults(accounts: parsed.accounts, statuses: st, hashtags: parsed.hashtags)
        }
        return res
    }

    /// Verifies Bearer token credentials via `/api/v1/accounts/verify_credentials`.
    public func verifyCredentials(session: SessionCredentials) -> MastodonAccount? {
        guard session.isSignedIn else { return nil }
        var account: MastodonAccount? = nil
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: "/api/v1/accounts/verify_credentials"),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 128 * 1024
        ) { span in
            account = MasthainJSON.parseAccount(span)
        }
        return account
    }

    /// Fetches authenticated user notifications (`/api/v1/notifications`).
    public func fetchNotifications(session: SessionCredentials, limit: Int = 20) -> [MastodonNotification] {
        guard session.isSignedIn else { return [] }
        var out: [MastodonNotification] = []
        transport.withRequest(
            method: "GET",
            url: endpointURL(session: session, path: "/api/v1/notifications?limit=\(limit)"),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 512 * 1024
        ) { span in
            out = MasthainJSON.parseNotifications(span, instanceDomain: session.instance)
        }
        return out
    }

    /// Publishes a new status or reply via `POST /api/v1/statuses`.
    public func postStatus(
        session: SessionCredentials,
        content: String,
        spoilerText: String = "",
        visibility: StatusVisibility = .public,
        inReplyToId: String? = nil,
        pollOptions: [String] = [],
        sensitive: Bool = false,
        pollExpiresIn: Int = 86400,
        pollMultiple: Bool = false
    ) -> MastodonStatus? {
        guard session.isSignedIn else { return nil }
        let payload = MasthainJSON.encodeCreateStatus(
            status: content,
            spoilerText: spoilerText,
            visibility: visibility,
            inReplyToId: inReplyToId,
            pollOptions: pollOptions,
            sensitive: sensitive,
            pollExpiresIn: pollExpiresIn,
            pollMultiple: pollMultiple
        )
        var created: MastodonStatus? = nil
        transport.withRequest(
            method: "POST",
            url: endpointURL(session: session, path: "/api/v1/statuses"),
            accessToken: session.accessToken,
            jsonBody: payload,
            maxBytes: 128 * 1024
        ) { span in
            created = MasthainJSON.parseSingleStatus(span, instanceDomain: session.instance)
        }
        return created
    }

    /// Performs an authenticated status mutation (`favourite`, `unfavourite`, `reblog`, `unreblog`, `bookmark`, `unbookmark`).
    public func performStatusAction(session: SessionCredentials, statusID: String, action: String) -> MastodonStatus? {
        guard session.isSignedIn else { return nil }
        let path = "/api/v1/statuses/\(percentEncodeURLComponent(statusID))/\(action)"
        var updated: MastodonStatus? = nil
        transport.withRequest(
            method: "POST",
            url: endpointURL(session: session, path: path),
            accessToken: session.accessToken,
            jsonBody: [],
            maxBytes: 128 * 1024
        ) { span in
            updated = MasthainJSON.parseSingleStatus(span, instanceDomain: session.instance)
        }
        return updated
    }

    /// Submits a poll vote via `POST /api/v1/polls/:id/votes`.
    public func votePoll(session: SessionCredentials, pollID: String, choices: [Int]) -> Bool {
        guard session.isSignedIn, !choices.isEmpty else { return false }
        let body = [UInt8](capacity: 128) { out in
            WireEncoder.writeASCII("{\"choices\":[", into: &out)
            for i in choices.indices {
                if i > 0 { WireEncoder.writeASCII(",", into: &out) }
                WireEncoder.writeInt(choices[i], into: &out)
            }
            WireEncoder.writeASCII("]}", into: &out)
        }
        var ok = false
        transport.withRequest(
            method: "POST",
            url: endpointURL(session: session, path: "/api/v1/polls/\(percentEncodeURLComponent(pollID))/votes"),
            accessToken: session.accessToken,
            jsonBody: body,
            maxBytes: 64 * 1024
        ) { span in
            ok = !span.isEmpty
        }
        return ok
    }

    /// Downloads raw binary image bytes (JPEG, PNG, WebP, GIF, HEIC) for avatars, headers, or media attachments.
    public func downloadMediaBytes(url: String, maxBytes: Int = 4 * 1024 * 1024) -> [UInt8]? {
        guard url.hasPrefix("https://") || url.hasPrefix("http://") else { return nil }
        var bytes: [UInt8]? = nil
        transport.withRequest(
            method: "GET",
            url: url,
            accessToken: "",
            jsonBody: [],
            maxBytes: maxBytes
        ) { span in
            guard !span.isEmpty else { return }
            bytes = [UInt8](capacity: span.count) { out in
                for i in 0..<span.count { out.append(span[i]) }
            }
        }
        return bytes
    }

    /// Downloads a full-resolution image asset (up to 12 MB) for lightbox viewing or saving to disk.
    public func downloadFullImageBytes(url: String, maxBytes: Int = 12 * 1024 * 1024) -> [UInt8]? {
        downloadMediaBytes(url: url, maxBytes: maxBytes)
    }

    /// Downloads a playable video, GIFV, or audio file (MP4, MOV, WebM, MP3, AAC, Opus) up to 28 MB.
    public func downloadVideoBytes(url: String, maxBytes: Int = 28 * 1024 * 1024) -> [UInt8]? {
        downloadMediaBytes(url: url, maxBytes: maxBytes)
    }

    /// Opens an external HTTP/HTTPS URL in the system browser via pure POSIX `posix_spawn`.
    @discardableResult
    public static func openExternalBrowser(url: String) -> Bool {
        guard url.hasPrefix("https://") || url.hasPrefix("http://") else { return false }
        return HTTPSClient.openBrowser(url: url)
    }

    /// Downloads multiple remote media URLs concurrently across CPU cores using `swift-parallel` (`Range<Int>.concurrentMap`).
    @inline(never)
    public func downloadMediaBatchParallel(
        urls: [String],
        maxBytes: Int = 2 * 1024 * 1024,
        maxWorkers: Int = 6
    ) async -> [(url: String, bytes: [UInt8]?)] {
        guard !urls.isEmpty else { return [] }
        let client = self
        let workers = min(max(1, maxWorkers), max(1, Parallel.cores))
        return await (0..<urls.count).concurrentMap(workers: workers) { i in
            let u = urls[i]
            return (url: u, bytes: client.downloadMediaBytes(url: u, maxBytes: maxBytes))
        }
    }

    // MARK: OAuth 2.0 Direct Browser Sign-In (RFC 8252 Loopback Redirect over Pure TLS 1.3)

    /// Dynamically registers Masthain as an OAuth 2.0 client on `instance` via `POST /api/v1/apps`.
    public func registerOAuthApp(
        instance: String,
        redirectURI: String,
        scopes: String = "read write follow"
    ) -> MasthainJSON.OAuthAppRegistration? {
        let normalized = SessionCredentials.normalizeInstance(instance)
        let body = MasthainJSON.encodeRegisterOAuthApp(
            clientName: "Masthain",
            redirectURI: redirectURI,
            scopes: scopes
        )
        var reg: MasthainJSON.OAuthAppRegistration? = nil
        transport.withRequest(
            method: "POST",
            url: "https://\(normalized)/api/v1/apps",
            accessToken: "",
            jsonBody: body,
            maxBytes: 64 * 1024
        ) { span in
            reg = MasthainJSON.parseOAuthApp(span)
        }
        return reg
    }

    /// Exchanges an OAuth 2.0 authorization `code` for a Bearer `access_token` via `POST /oauth/token`.
    public func exchangeOAuthCode(
        instance: String,
        app: MasthainJSON.OAuthAppRegistration,
        redirectURI: String,
        code: String,
        scopes: String = "read write follow"
    ) -> String? {
        let normalized = SessionCredentials.normalizeInstance(instance)
        let body = MasthainJSON.encodeOAuthTokenExchange(
            clientID: app.clientID,
            clientSecret: app.clientSecret,
            redirectURI: redirectURI,
            code: code,
            scopes: scopes
        )
        var token: String? = nil
        transport.withRequest(
            method: "POST",
            url: "https://\(normalized)/oauth/token",
            accessToken: "",
            jsonBody: body,
            maxBytes: 64 * 1024
        ) { span in
            token = MasthainJSON.parseOAuthAccessToken(span)
        }
        return token
    }

    /// Executes the full RFC 8252 native-app OAuth 2.0 loopback sign-in flow:
    /// binds `127.0.0.1:<ephemeral>`, registers the app on `instance`, opens the system browser to `/oauth/authorize`,
    /// receives the loopback callback code, and exchanges it over pure Embedded Swift TLS 1.3 for a Bearer token.
    @inline(never)
    public func performInteractiveOAuthLogin(instance rawInstance: String) throws(MasthainError) -> SessionCredentials {
        let instance = SessionCredentials.normalizeInstance(rawInstance)
        guard let listener = HTTPSClient.startLoopbackOAuthListener() else {
            throw .oauthBrowserLaunchFailed
        }
        var activeFD = listener.listenFD
        defer { if activeFD >= 0 { HTTPSClient.closeLoopbackListener(activeFD) } }
        let redirectURI = "http://127.0.0.1:\(listener.port)/callback"
        let scopes = "read write follow"
        guard let app = registerOAuthApp(instance: instance, redirectURI: redirectURI, scopes: scopes) else {
            throw .oauthRegistrationFailed
        }
        let authURL = "https://\(instance)/oauth/authorize?client_id=\(percentEncodeURLComponent(app.clientID))&scope=\(percentEncodeURLComponent(scopes))&redirect_uri=\(percentEncodeURLComponent(redirectURI))&response_type=code"
        guard HTTPSClient.openBrowser(url: authURL) else {
            throw .oauthBrowserLaunchFailed
        }
        let fd = activeFD
        activeFD = -1
        guard let code = HTTPSClient.waitForOAuthCode(listenFD: fd), !code.isEmpty else {
            throw .oauthCancelledOrTimedOut
        }
        guard let token = exchangeOAuthCode(
            instance: instance,
            app: app,
            redirectURI: redirectURI,
            code: code,
            scopes: scopes
        ) else {
            throw .oauthTokenExchangeFailed
        }
        return SessionCredentials(instance: instance, accessToken: token)
    }
}
