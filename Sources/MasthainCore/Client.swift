// Asking a Mastodon server.

import JSON
public import TLS
public import TLSCore

/// Why something couldn't be done.
public enum MasthainError: Error, Equatable, Sendable {
    /// The server can't be reached, or not safely.
    case unreachable(TLSError)
    /// The server doesn't want to, and says why if it says anything.
    case refused(status: Int, reason: String)
    /// What came isn't what a Mastodon server sends.
    case unreadable
    case signInNeeded
    case cannotOpenBrowser
    /// Nobody has said yes in the browser.
    case notAuthorized

    /// For people.
    public var message: String {
        switch self {
        case .unreachable(.connectFailed): "The server can't be reached. Is its name right, and are you online?"
        case .unreachable(.certificateVerificationFailed), .unreachable(.certificateVerifySignatureFailed): "The server can't prove that it is who it says it is."
        case .unreachable(.responseTooLarge): "It is too large."
        case .unreachable: "The connection to the server was lost."
        case .refused(_, let reason) where !reason.isEmpty: reason
        case .refused(let status, _):
            switch status {
            case 401, 403: "The server doesn't allow that. You may have to sign in again."
            case 404, 410: "It isn't there any more."
            case 429: "The server has been asked too often. Try again in a few minutes."
            case 500...: "The server has a problem. Try again later."
            default: "The server says no (\(status))."
            }
        case .unreadable: "This doesn't seem to be a Mastodon server."
        case .signInNeeded: "You have to sign in for that."
        case .cannotOpenBrowser: "The browser couldn't be opened."
        case .notAuthorized: "Nobody has allowed it in the browser. Try again."
        }
    }
}

/// What is asked of a server.
public struct MastodonRequest: Sendable {
    public let method: String, url: String, accessToken: String, headers: [HTTPHeader], body: [UInt8], maxBytes: Int

    init(method: String = "GET", url: String, accessToken: String = "", headers: [HTTPHeader] = [], body: [UInt8] = [], maxBytes: Int = 4 << 20) {
        self.method = method; self.url = url; self.accessToken = accessToken; self.headers = headers; self.body = body; self.maxBytes = maxBytes
    }
}

/// Some of a list, and how to go on.
public struct Page: Sendable {
    public var statuses: [MastodonStatus] = []
    /// Where older ones are. Empty at the end.
    public var next = ""
    public init() {}
}

/// A list of posts.
public enum Feed: Hashable, Sendable {
    case timeline(TimelineKind), hashtag(String)
    /// What somebody has posted, by their ``MastodonAccount/id``.
    case account(String, ProfileTab)
}

/// Asks one server, for one person or a guest. Everything waits for the answer, so call it from a task that isn't the interface's.
public struct MastodonClient: Sendable {
    /// Something that knows what a server says: the net, or in tests what they want.
    public typealias Transport = @Sendable (MastodonRequest) throws(TLSError) -> HTTPSResponse

    public let session: SessionCredentials
    let transport: Transport

    public init(_ session: SessionCredentials, transport: @escaping Transport = MastodonClient.net) { self.session = session; self.transport = transport }

    /// Asks over the net, always encrypted.
    public static let net: Transport = { r throws(TLSError) in
        try HTTPSClient.send(method: r.method, url: r.url, headers: r.headers, body: r.body, authorization: r.accessToken.isEmpty ? "" : "Bearer \(r.accessToken)", userAgent: "Masthain/1.0", maxBytes: r.maxBytes)
    }

    // MARK: Reading

    /// - Parameter next: ``Page/next`` of the page before.
    public func posts(_ feed: Feed, next: String = "") throws(MasthainError) -> Page {
        if case .timeline(let kind) = feed, kind.requiresAuth, !session.isSignedIn { throw .signInNeeded }
        let path = switch feed {
        case .timeline(.home): "timelines/home?limit=20"
        case .timeline(.local): "timelines/public?local=true&limit=20"
        case .timeline(.federated): "timelines/public?limit=20"
        case .timeline(.trending): "trends/statuses?limit=20"
        case .timeline(.bookmarks): "bookmarks?limit=20"
        case .hashtag(let name): "timelines/tag/\(percentEncodeURLComponent(name))?limit=20"
        case .account(let id, let tab): "accounts/\(percentEncodeURLComponent(id))/statuses?" + (tab == .media ? "only_media=true&limit=30" : "exclude_replies=\(tab == .posts)&limit=20")
        }
        let response = try ask(next.isEmpty ? path : next)
        var json = JSONReader(response.body.span), page = Page(), seen: Set<String> = []
        // The same post can be passed on by several.
        page.statuses = json.compactMap { MastodonStatus(&$0) }.filter { seen.insert($0.id).inserted }
        if !json.isAtEnd() { throw .unreadable }
        page.next = Self.next(response.header("link") ?? "", on: session.instance)
        return page
    }
    public func context(of status: String) throws(MasthainError) -> StatusContext {
        try read("statuses/\(percentEncodeURLComponent(status))/context") { StatusContext(&$0) }
    }
    /// Looks for "@name@server".
    public func account(_ handle: String) throws(MasthainError) -> MastodonAccount {
        try read("accounts/lookup?acct=\(percentEncodeURLComponent(handle))") { MastodonAccount(&$0) }
    }
    /// Who has signed in.
    public func myself() throws(MasthainError) -> MastodonAccount { try read("accounts/verify_credentials") { MastodonAccount(&$0) } }
    public func relationship(to account: String) throws(MasthainError) -> AccountRelationship {
        try read("accounts/relationships?id[]=\(percentEncodeURLComponent(account))") { $0.compactMap { AccountRelationship(&$0) }.first }
    }
    public func notifications() throws(MasthainError) -> [MastodonNotification] { try read("notifications?limit=30") { $0.compactMap { MastodonNotification(&$0) } } }
    /// How many characters a post can have.
    public func longestPost() throws(MasthainError) -> Int {
        try read("https://\(session.instance)/api/v2/instance") { json in
            var most: Int?
            json.object { key, json in
                if key == "configuration" { json.object { key, json in if key == "statuses" { json.object { key, json in if key == "max_characters" { most = json.integer() } } } } }
            }
            return most
        }
    }
    public func trendingTags() throws(MasthainError) -> [TrendingTag] { try read("trends/tags?limit=15") { $0.compactMap { TrendingTag(&$0) } } }
    public func trendingLinks() throws(MasthainError) -> [MastodonCard] { try read("trends/links?limit=10") { $0.compactMap { MastodonCard(&$0) } } }
    public func search(_ text: String) throws(MasthainError) -> SearchResults {
        try read("https://\(session.instance)/api/v2/search?limit=12&q=\(percentEncodeURLComponent(text))") { SearchResults(&$0) }
    }

    /// The bytes of a picture, a film or a sound, from wherever it is. Nobody is told who asks.
    public func download(_ url: String, maxBytes: Int) throws(MasthainError) -> [UInt8] {
        try send(MastodonRequest(url: url, maxBytes: maxBytes)).body
    }

    // MARK: Doing

    public func post(_ draft: PostDraft) throws(MasthainError) -> MastodonStatus {
        try read("statuses", method: "POST", body: draft.json, headers: [HTTPHeader(name: "Idempotency-Key", value: draft.key)]) { MastodonStatus(&$0) }
    }
        /// - Returns: The post, as it is now.
    public func set(_ mark: StatusMark, _ isOn: Bool, on status: String) throws(MasthainError) -> MastodonStatus {
        try read("statuses/\(percentEncodeURLComponent(status))/\(isOn ? "" : "un")\(mark.rawValue)", method: "POST") { MastodonStatus(&$0) }
    }
    public func setFollowing(_ follow: Bool, _ account: String) throws(MasthainError) -> AccountRelationship {
        try read("accounts/\(percentEncodeURLComponent(account))/\(follow ? "follow" : "unfollow")", method: "POST") { AccountRelationship(&$0) }
    }
    /// - Returns: The poll, as it is now.
    public func vote(_ choices: [Int], in poll: String) throws(MasthainError) -> MastodonPoll {
        try read("polls/\(percentEncodeURLComponent(poll))/votes", method: "POST", body: body { $0.field("choices", choices) }) { MastodonPoll(&$0) }
    }

    // MARK: Signing in

    /// What this app is called on a server, and proves there that it is it.
    struct App { var id = "", secret = "" }

    /// Lets somebody sign in in their browser, and waits for that (RFC 8252 and 7636).
    ///
    /// The app never sees a password. What comes back from the browser is of no use to anybody else who sees it: only who began this can make a token of it.
    public static func signIn(to server: String, transport: @escaping Transport = MastodonClient.net) throws(MasthainError) -> SessionCredentials {
        let client = Self(SessionCredentials(instance: server), transport: transport), server = client.session.instance, scopes = "read write follow"
        let login: LoginListener
        do { login = try LoginListener() } catch { throw .cannotOpenBrowser }
        let app = try client.register(redirect: login.redirect, scopes: scopes)
        let url = "https://\(server)/oauth/authorize?response_type=code&client_id=\(percentEncodeURLComponent(app.id))&scope=\(percentEncodeURLComponent(scopes))"
            + "&redirect_uri=\(percentEncodeURLComponent(login.redirect))&state=\(login.state)&code_challenge=\(login.challenge)&code_challenge_method=S256"
        guard Browser.open(url) else { throw .cannotOpenBrowser }
        guard let code = login.waitForCode(appName: "Masthain") else { throw .notAuthorized }
        return SessionCredentials(instance: server, accessToken: try client.token(app, redirect: login.redirect, code: code, verifier: login.verifier))
    }
    func register(redirect: String, scopes: String) throws(MasthainError) -> App {
        let body = body {
            $0.field("client_name", "Masthain")
            $0.field("redirect_uris", redirect)
            $0.field("scopes", scopes)
            $0.field("website", "https://github.com/414141x0/Masthain")
        }
        return try read("apps", method: "POST", body: body) { json in
            var app = App()
            json.object { key, json in if key == "client_id" { json.read(&app.id) } else if key == "client_secret" { json.read(&app.secret) } }
            return app.id.isEmpty ? nil : app
        }
    }
    func token(_ app: App, redirect: String, code: String, verifier: String) throws(MasthainError) -> String {
        let body = body {
            $0.field("grant_type", "authorization_code")
            $0.field("client_id", app.id)
            $0.field("client_secret", app.secret)
            $0.field("redirect_uri", redirect)
            $0.field("code", code)
            $0.field("code_verifier", verifier)
        }
        return try read("https://\(session.instance)/oauth/token", method: "POST", body: body) { json in
            var token = ""
            json.object { key, json in if key == "access_token" { json.read(&token) } }
            return token.isEmpty ? nil : token
        }
    }

    // MARK: Asking

    private func body(_ fields: (inout JSONWriter) -> Void) -> [UInt8] {
        var json = JSONWriter()
        json.object(fields)
        return json.bytes
    }

    private func send(_ request: MastodonRequest) throws(MasthainError) -> HTTPSResponse {
        let response: HTTPSResponse
        do { response = try transport(request) } catch { throw .unreachable(error) }
        guard 200..<300 ~= response.statusCode else {
            var json = JSONReader(response.body.span), reason = ""
            json.object { key, json in if key == "error" { json.read(&reason) } }
            throw .refused(status: response.statusCode, reason: String(reason.prefix(200)))
        }
        return response
    }
    /// - Parameter path: What follows "/api/v1/", or a whole address.
    private func ask(_ path: String, method: String = "GET", body: [UInt8] = [], headers: [HTTPHeader] = []) throws(MasthainError) -> HTTPSResponse {
        let start = "https://\(session.instance)/", url = path.hasPrefix(start) ? path : "\(start)api/v1/\(path)"
        return try send(MastodonRequest(method: method, url: url, accessToken: session.accessToken, headers: headers, body: body))
    }
    private func read<Answer>(_ path: String, method: String = "GET", body: [UInt8] = [], headers: [HTTPHeader] = [], _ make: (inout JSONReader) -> Answer?) throws(MasthainError) -> Answer {
        let response = try ask(path, method: method, body: body, headers: headers)
        var json = JSONReader(response.body.span)
        guard let answer = make(&json), json.isAtEnd() else { throw .unreadable }
        return answer
    }
    /// The address for `rel="next"` in a header such as `<https://…?max_id=1>; rel="next", <https://…>; rel="prev"`. Only one on the same server, since the token goes along.
    static func next(_ links: String, on server: String) -> String {
        for part in links.split(separator: ",") {
            guard part.hasSuffix(#"rel="next""#), let a = part.firstIndex(of: "<"), let b = part.firstIndex(of: ">"), a < b else { continue }
            let url = String(part[part.index(after: a)..<b])
            return url.hasPrefix("https://\(server)/") ? url : ""
        }
        return ""
    }
}
