// What the app knows, and what can be done with it.

public import Loom
import LoomFlow
import LoomMedia
import LoomSystem
public import LoomViews
public import MasthainCore
public import VectorSymbols
import _Concurrency

/// Where somebody can go in the sidebar.
public enum MasthainDestination: Int, CaseIterable, Hashable, Sendable {
    case home, local, federated, trending, explore, notifications, bookmarks, profile

    public var title: String {
        switch self {
        case .home: "Home"
        case .local: "Local"
        case .federated: "Federated"
        case .trending: "Trending"
        case .explore: "Explore"
        case .notifications: "Notifications"
        case .bookmarks: "Bookmarks"
        case .profile: "Profile"
        }
    }
    public var symbol: Symbol {
        switch self {
        case .home: .house
        case .local: .people
        case .federated: .globe
        case .trending: .bolt
        case .explore: .search
        case .notifications: .bell
        case .bookmarks: .bookmark
        case .profile: .person
        }
    }
    var timeline: TimelineKind? {
        switch self {
        case .home: .home
        case .local: .local
        case .federated: .federated
        case .trending: .trending
        case .bookmarks: .bookmarks
        case .explore, .notifications, .profile: nil
        }
    }
}

/// What somebody has opened over that.
public enum DetailRoute: Equatable, Hashable, Sendable {
    case thread(MastodonStatus), account(MastodonAccount)
}

/// Some servers to begin with.
public let featuredInstances = ["iosdev.space", "mastodon.social", "hachyderm.io", "infosec.exchange"]

/// Something from the server, and how far it is on its way.
public struct Loaded<Value> {
    public var value: Value
    public internal(set) var isLoading = false
    /// Why there is nothing new, for people.
    public internal(set) var problem = ""
}

/// What the app knows, and what can be done with it.
///
/// What the server says is kept under what was asked for: an answer that comes late finds its place, and never that of something else that
/// somebody has gone to meanwhile. What somebody does is seen at once, and is taken back if the server doesn't want it.
public final class MasthainStore {
    // Who and where
    @Shared public private(set) var session = SessionCredentials()
    @Shared public private(set) var signedInAccount: MastodonAccount?
    @Shared public private(set) var destination = MasthainDestination.local
    @Shared public private(set) var activeHashtag: String?
    @Shared public private(set) var detailStack: [DetailRoute] = []

    // What the server says
    @Shared private var feeds: [Feed: Loaded<Page>] = [:]
    @Shared private var threads: [String: Loaded<StatusContext>] = [:]
    @Shared public private(set) var relationships: [String: AccountRelationship] = [:]
    @Shared public private(set) var trendingTags: [TrendingTag] = []
    @Shared public private(set) var trendingLinks: [MastodonCard] = []
    @Shared public private(set) var notifications = Loaded<[MastodonNotification]>(value: [])
    @Shared public private(set) var searchResults: Loaded<SearchResults>?
    @Shared public private(set) var longestPost = 500
    /// Posts that somebody has done something with, as they are now.
    @Shared private var touched: [String: MastodonStatus] = [:]
    /// The newest notification that somebody has seen.
    @Shared private var lastSeen = ""

    // What is on screen
    @Shared public var exploreTab = ExploreTab.posts
    @Shared public var notificationFilter = NotificationFilter.all
    @Shared public var profileTab = ProfileTab.posts
    @Shared public var searchQuery = ""
    @Shared public var toasts: [Toast] = []
    /// What is written now, if the composer is open.
    @Shared public var draft: PostDraft?
    @Shared public private(set) var isPosting = false
    @Shared public private(set) var postProblem = ""
    @Shared public var showAccountSheet = false
    @Shared public var showFiltersSheet = false
    @Shared public var showSettingsSheet = false
    @Shared public private(set) var isSigningIn = false
    @Shared public private(set) var signInMessage = ""
    @Shared public var activeAltText: String?
    @Shared public private(set) var lightboxAttachments: [MastodonAttachment] = []
    @Shared public private(set) var lightboxIndex = 0
    @Shared public var lightboxShowAltDrawer = false
    @Shared private var opened: Set<String> = []

    // What somebody likes
    @Shared public var themePreset = MasthainThemePreset.indigo
    @Shared public var displayDensity = StatusDisplayDensity.large
    @Shared public var mediaDisplayMode = MediaDisplayMode.hideSensitive
    @Shared public var autoPlayGIFs = true
    @Shared public var autoPlayVideos = false
    @Shared public var muteVideosByDefault = true
    @Shared public var showAltBadges = true
    @Shared public var filter = StatusFilter()

    let media: RemoteMedia, blurs = Blurs()
    var services: Services?
    private let transport: MastodonClient.Transport
    /// What is done on the server is done in the order in which somebody has done it.
    private var doing: Task<Void, Never>?, signingIn: Task<Void, Never>?

    /// - Parameter transport: How servers are asked. Tests give their own.
    public init(transport: @escaping MastodonClient.Transport = MastodonClient.net) {
        self.transport = transport
        media = RemoteMedia(transport)
    }

    public var accentColor: Color { Color(themePreset.accentHex) }

    // MARK: Asking

    /// Asks away from the interface.
    @concurrent private static func ask<Answer: Sendable>(_ client: MastodonClient, _ question: @Sendable (MastodonClient) throws(MasthainError) -> Answer) async -> Result<Answer, MasthainError> {
        do { return .success(try question(client)) } catch { return .failure(error) }
    }
    /// - Returns: Nothing if somebody has gone to another server meanwhile: nobody wants to know any more what this one says.
    private func ask<Answer: Sendable>(_ question: @escaping @Sendable (MastodonClient) throws(MasthainError) -> Answer) async -> Result<Answer, MasthainError>? {
        let asked = session, answer = await Self.ask(MastodonClient(asked, transport: transport), question)
        return asked == session ? answer : nil
    }

    // MARK: Posts

    /// The list that is seen where somebody is.
    public var currentFeed: Feed { activeHashtag.map { .hashtag($0) } ?? .timeline(destination.timeline ?? .local) }

    public func feed(_ feed: Feed) -> Loaded<Page> { feeds[feed] ?? Loaded(value: Page()) }

    /// Gets a list anew, or what is older than what there is.
    public func load(_ feed: Feed, older: Bool = false) async {
        var now = self.feed(feed)
        if now.isLoading || older && now.value.next.isEmpty { return }
        now.isLoading = true; now.problem = ""
        feeds[feed] = now
        let next = older ? now.value.next : ""
        guard let answer = await ask({ c throws(MasthainError) in try c.posts(feed, next: next) }) else { return }
        now.isLoading = false
        switch answer {
        case .success(var page):
            if older {
                let known = Set(now.value.statuses.map { $0.id })
                page.statuses = now.value.statuses + page.statuses.filter { !known.contains($0.id) }
            }
            // They are newer than what was touched.
            if !touched.isEmpty && doing == nil { for s in page.statuses { touched[s.id] = nil } }
            now.value = page
        case .failure(let why): now.problem = why.message
        }
        feeds[feed] = now
    }
    private func loadIfNew(_ feed: Feed) { if feeds[feed] == nil { Task { await load(feed) } } }

    /// A post as it is now, whatever a list says that was loaded before.
    public func latest(_ status: MastodonStatus) -> MastodonStatus {
        guard let new = touched[status.id] else { return status }
        var s = status
        s.update(from: new)
        return s
    }
    public func thread(_ status: MastodonStatus) -> Loaded<StatusContext> { threads[status.id] ?? Loaded(value: StatusContext()) }
    private func loadThread(_ id: String) async {
        var now = threads[id] ?? Loaded(value: StatusContext())
        now.isLoading = true; now.problem = ""
        threads[id] = now
        guard let answer = await ask({ c throws(MasthainError) in try c.context(of: id) }) else { return }
        now.isLoading = false
        switch answer { case .success(let c): now.value = c; case .failure(let why): now.problem = why.message }
        threads[id] = now
    }

    // MARK: Going somewhere

    /// Is called once there is an interface.
    public func begin() async {
        if feeds.isEmpty { await load(currentFeed) }
    }
    public func go(to next: MasthainDestination) {
        media.pause()
        destination = next; activeHashtag = nil; detailStack = []
        if let t = next.timeline { loadIfNew(.timeline(t)) }
        switch next {
        case .explore: if trendingTags.isEmpty { Task { await loadExplore() } }
        case .notifications: Task { await loadNotifications() }
        case .profile: if let me = signedInAccount { show(profileOf: me) }
        default: break
        }
    }
    public func openHashtag(_ tag: String) {
        media.pause()
        activeHashtag = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        if destination.timeline == nil { destination = session.isSignedIn ? .home : .local }
        detailStack = []
        loadIfNew(currentFeed)
    }
    public func clearHashtag() { activeHashtag = nil; loadIfNew(currentFeed) }
    public func openThread(_ status: MastodonStatus) {
        media.pause()
        detailStack.append(.thread(status))
        Task { await loadThread(status.id) }
    }
    public func openAccount(_ account: MastodonAccount) {
        media.pause()
        detailStack.append(.account(account))
        show(profileOf: account)
    }
    /// Looks somebody up by their name, such as "@me@mastodon.social".
    public func openAccount(named handle: String) async {
        let name = String(handle.drop { $0 == "@" })
        switch await ask({ c throws(MasthainError) in try c.account(name) }) {
        case .success(let a): openAccount(a)
        case .failure(let why): toast(why.message, .warning)
        case nil: break
        }
    }
    private func show(profileOf account: MastodonAccount) {
        profileTab = .posts
        loadIfNew(.account(account.id, .posts))
        if session.isSignedIn, relationships[account.id] == nil, account.id != signedInAccount?.id {
            Task { if case .success(let r) = await ask({ c throws(MasthainError) in try c.relationship(to: account.id) }) { relationships[account.id] = r } }
        }
    }
    public func selectProfileTab(_ tab: ProfileTab, for account: String) { profileTab = tab; loadIfNew(.account(account, tab)) }
    public func popDetail() {
        media.pause()
        if !detailStack.isEmpty { detailStack.removeLast() }
        // The tab belongs to the one that was left.
        if case .account(let a) = detailStack.last { selectProfileTab(.posts, for: a.id) }
    }
    /// Follows a link in a post: to a hashtag or somebody here, and to all others in the browser.
    public func openLink(_ link: String) {
        if link.hasPrefix("#") { openHashtag(link) } else if link.hasPrefix("@") { Task { await openAccount(named: link) } } else { openInBrowser(link) }
    }
    public func openInBrowser(_ url: String) { if url.hasPrefix("https://") || url.hasPrefix("http://") { services?.open(url) } }

    // MARK: Finding

    public func loadExplore() async {
        loadIfNew(.timeline(.trending))
        if case .success(let tags) = await ask({ c throws(MasthainError) in try c.trendingTags() }) { trendingTags = tags }
        if case .success(let links) = await ask({ c throws(MasthainError) in try c.trendingLinks() }) { trendingLinks = links }
    }
    public func search() async {
        let text = searchQuery
        if text.isEmpty { return clearSearch() }
        searchResults = Loaded(value: SearchResults(), isLoading: true)
        guard let answer = await ask({ c throws(MasthainError) in try c.search(text) }), text == searchQuery else { return }
        switch answer {
        case .success(let found): searchResults = Loaded(value: found)
        case .failure(let why): searchResults = Loaded(value: SearchResults(), problem: why.message)
        }
    }
    public func clearSearch() { searchQuery = ""; searchResults = nil }

    // MARK: Notifications

    public func loadNotifications() async {
        if !session.isSignedIn || notifications.isLoading { return }
        notifications.isLoading = true; notifications.problem = ""
        guard let answer = await ask({ c throws(MasthainError) in try c.notifications() }) else { return }
        notifications.isLoading = false
        switch answer { case .success(let all): notifications.value = all; case .failure(let why): notifications.problem = why.message }
        if destination == .notifications { sawNotifications() }
    }
    public func sawNotifications() { if let n = notifications.value.first { lastSeen = n.id } }
    /// How many nobody has seen.
    public var unread: Int { notifications.value.firstIndex { $0.id == lastSeen } ?? notifications.value.count }
    public var filteredNotifications: [MastodonNotification] { notifications.value.filter { notificationFilter.matches($0.kind) } }

    // MARK: Who

    /// Goes to a server as a guest.
    public func browse(_ server: String) async {
        enter(SessionCredentials(instance: server), nil)
        toast("Now on \(session.instance)", .globe)
        await load(currentFeed)
    }
    /// - Parameter token: What was made on the web site of the server. Without one, somebody signs in in their browser.
    public func signIn(to server: String, token: String = "") {
        signingIn?.cancel()
        let server = SessionCredentials.normalizeInstance(server), token = String(token.filter { !$0.isWhitespace }), transport = transport
        isSigningIn = true
        signInMessage = token.isEmpty ? "Allow it on \(server) in your browser." : "Asking \(server)…"
        signingIn = Task {
            let answer = await Self.ask(MastodonClient(SessionCredentials(instance: server, accessToken: token), transport: transport)) { c throws(MasthainError) in
                let session = c.session.isSignedIn ? c.session : try MastodonClient.signIn(to: server, transport: transport)
                return (session, try MastodonClient(session, transport: transport).myself())
            }
            // Somebody has begun anew or has given up.
            if Task.isCancelled { return }
            isSigningIn = false
            switch answer {
            case .success((let session, let me)):
                enter(session, me)
                toast("Welcome, \(me.effectiveName)", .checkCircle)
                await load(currentFeed)
                await loadNotifications()
            case .failure(let why): signInMessage = why.message
            }
        }
    }
    public func stopSigningIn() { signingIn?.cancel(); isSigningIn = false; signInMessage = "" }
    public func signOut() {
        enter(SessionCredentials(instance: session.instance), nil)
        toast("Signed out", .person)
        loadIfNew(currentFeed)
    }
    /// Everything that a server has said is only true there, and for who has asked.
    private func enter(_ session: SessionCredentials, _ me: MastodonAccount?) {
        media.pause()
        self.session = session; signedInAccount = me
        feeds = [:]; threads = [:]; relationships = [:]; touched = [:]; trendingTags = []; trendingLinks = []
        notifications = Loaded(value: []); searchResults = nil; lastSeen = ""; opened = []
        activeHashtag = nil; detailStack = []; destination = me == nil ? .local : .home
        showAccountSheet = false; signInMessage = ""; longestPost = 500
        Task { if case .success(let n) = await ask({ c throws(MasthainError) in try c.longestPost() }) { longestPost = n } }
    }
    /// - Returns: Whether somebody is signed in. If not, they are asked to.
    private func isSignedIn(for what: String) -> Bool {
        if session.isSignedIn { return true }
        signInMessage = "Sign in to \(what)."
        showAccountSheet = true
        return false
    }

    // MARK: Doing

    private func then(_ work: @escaping () async -> Void) {
        let before = doing
        doing = Task { await before?.value; await work() }
    }
    /// Favourites, boosts or bookmarks a post, or takes that back.
    public func toggle(_ mark: StatusMark, _ status: MastodonStatus) {
        guard isSignedIn(for: mark.rawValue + " posts") else { return }
        var new = latest(status)
        let isOn = !new.has(mark), id = status.id
        new.set(mark, isOn)
        touched[id] = new
        then { [self] in
            if case .failure(let why) = await ask({ c throws(MasthainError) in try c.set(mark, isOn, on: id) }) {
                // Only this: something else may have been done meanwhile.
                touched[id]?.set(mark, !isOn)
                toast(why.message, .warning)
            }
        }
    }
    public func vote(_ choices: [Int], on status: MastodonStatus) {
        guard isSignedIn(for: "vote"), let poll = latest(status).poll, !poll.voted, !poll.expired, !choices.isEmpty else { return }
        let id = poll.id
        then { [self] in
            switch await ask({ c throws(MasthainError) in try c.vote(choices, in: id) }) {
            case .success(let new): var s = latest(status); s.poll = new; touched[status.id] = s
            case .failure(let why): toast(why.message, .warning)
            case nil: break
            }
        }
    }
    public func toggleFollow(_ account: MastodonAccount) {
        guard isSignedIn(for: "follow people") else { return }
        let old = relationships[account.id] ?? AccountRelationship(id: account.id), follows = !(old.following || old.requested), id = account.id
        var new = old
        // Who has to be asked first isn't followed yet.
        new.following = follows && !account.isLocked; new.requested = follows && account.isLocked
        relationships[id] = new
        then { [self] in
            switch await ask({ c throws(MasthainError) in try c.setFollowing(follows, id) }) {
            case .success(let r): relationships[id] = r
            case .failure(let why): relationships[id] = old; toast(why.message, .warning)
            case nil: break
            }
        }
    }

    // MARK: Writing

    public func compose(_ new: PostDraft = PostDraft()) { if isSignedIn(for: "post") { postProblem = ""; draft = new } }
    public func reply(to status: MastodonStatus) { compose(.answer(to: status, from: signedInAccount)) }
    public func share(_ url: String, title: String = "") { compose(PostDraft(text: title.isEmpty ? "\n\n\(url)" : "\(title)\n\(url)")) }
    /// - Returns: Whether it is posted. If not, ``postProblem`` says why, and the text is still where it was written.
    @discardableResult public func post(_ new: PostDraft) async -> Bool {
        if isPosting || !isSignedIn(for: "post") { return false }
        isPosting = true; postProblem = ""
        let answer = await ask { c throws(MasthainError) in try c.post(new) }
        isPosting = false
        switch answer {
        case .success(let s):
            draft = nil
            for f in [Feed.timeline(.home), signedInAccount.map { .account($0.id, .posts) }] { if let f, new.replyTo == nil { feeds[f]?.value.statuses.insert(s, at: 0) } }
            if let to = new.replyTo {
                var parent = latest(to)
                parent.repliesCount += 1
                touched[to.id] = parent
                threads[to.id]?.value.descendants.append(s)
            }
            toast("Posted", .checkCircle)
            return true
        case .failure(let why): postProblem = why.message
        case nil: break
        }
        return false
    }

    // MARK: Looking

    public func openLightbox(_ all: [MastodonAttachment], at i: Int = 0) {
        if all.isEmpty { return }
        lightboxAttachments = all; lightboxShowAltDrawer = false
        showInLightbox(i)
    }
    public func openLightbox(_ url: String, title: String) {
        if url.isEmpty { return }
        var a = MastodonAttachment(id: url)
        a.url = url; a.previewURL = url; a.altText = title
        openLightbox([a])
    }
    public func showInLightbox(_ i: Int) {
        lightboxIndex = min(max(i, 0), lightboxAttachments.count - 1)
        let a = lightboxAttachments[lightboxIndex]
        media.pause()
        if a.isPlayableVideo || a.isAudio { play(a, isMuted: a.kind == .gifv) } else { _ = media.photo(a.fullResolutionURL, isNext: true) }
    }
    public func closeLightbox() { lightboxAttachments = []; media.pause() }
    func play(_ a: MastodonAttachment, isMuted: Bool) { if let c = media.clip(a.fullResolutionURL) { media.play(c, loops: a.kind == .gifv, isMuted: isMuted) } }

    public func save(_ a: MastodonAttachment) async {
        guard let data = await download(a.fullResolutionURL, maxBytes: 256 << 20, transport) else { return toast("It couldn't be loaded.", .warning) }
        if let name = Files.saveToDownloads(data, as: a.suggestedFilename) { toast("\(name) is in Downloads", .checkCircle) } else { toast("It couldn't be saved.", .warning) }
    }
    public func copy(_ text: String, _ message: String) { services?.copy(text); toast(message, .copy) }
    func toast(_ text: String, _ symbol: Symbol) { toasts = toasts.suffix(4) + [Toast(text, symbol: symbol)] }

    /// What of a post somebody has opened although it was closed.
    enum Closed: String { case text, media, filtered }
    func isOpen(_ what: Closed, _ s: MastodonStatus) -> Bool { opened.contains(what.rawValue + s.id) }
    func toggle(_ what: Closed, _ s: MastodonStatus) { let k = what.rawValue + s.id; if opened.remove(k) == nil { opened.insert(k) } }
    func hidesMedia(_ s: MastodonStatus) -> Bool {
        switch mediaDisplayMode {
        case .alwaysShow: false
        case .hideSensitive: s.sensitive && !isOpen(.media, s)
        case .hideAll: !isOpen(.media, s)
        }
    }
}
