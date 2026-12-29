// MasthainStore.swift — Reactive @Shared Mastodon application store with live async networking,
// background multi-core image decoding (Photo.decoded), and BlurHash placeholder caching.

public import Loom
import LoomFlow
import LoomSystem
public import LoomViews
public import MasthainCore
public import VectorSymbols

/// Primary sidebar and tab destinations in Masthain.
public enum MasthainDestination: Int, CaseIterable, Hashable, Sendable {
    case home = 0
    case local = 1
    case federated = 2
    case trending = 3
    case explore = 4
    case notifications = 5
    case bookmarks = 6
    case profile = 7

    /// Display title shown in navigation chrome.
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

    /// Vector symbol paired with this destination.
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
}

/// Detail navigation route pushed over the current timeline or explore column.
public enum DetailRoute: Equatable, Hashable, Sendable {
    /// A single status thread showing ancestors and replies.
    case thread(MastodonStatus)
    /// A Mastodon user's profile and recent posts.
    case account(MastodonAccount)
}

/// Curated public Fediverse servers users can switch between with one click.
public let featuredInstances: [String] = [
    "iosdev.space",
    "mastodon.social",
    "hachyderm.io",
    "swiftdev.space",
    "infosec.exchange",
]

/// Main-actor reactive store managing live Mastodon sessions, timelines, search, threads, profiles,
/// and progressive BlurHash-to-real-photo image loading.
public final class MasthainStore {
    // MARK: Navigation & Session State
    @Shared public var destination: MasthainDestination? = .local
    @Shared public var session: SessionCredentials = SessionCredentials(instance: "iosdev.space")
    @Shared public var signedInAccount: MastodonAccount? = nil
    @Shared public var activeHashtag: String? = nil
    @Shared public var detailStack: [DetailRoute] = []

    // MARK: Live Feed & Explore Data
    @Shared public var statuses: [MastodonStatus] = []
    @Shared public var localBookmarks: [MastodonStatus] = []
    @Shared public var trendingTags: [TrendingTag] = []
    @Shared public var trendingLinks: [MastodonCard] = []
    @Shared public var notifications: [MastodonNotification] = []

    // MARK: Thread & Author Profile Cache
    @Shared public var threadContext: StatusContext = StatusContext()
    @Shared public var threadLoading: Bool = false
    @Shared public var profileStatuses: [MastodonStatus] = []
    @Shared public var profileLoading: Bool = false

    // MARK: Live Search
    @Shared public var searchQuery: String = ""
    @Shared public var searchResults: SearchResults = SearchResults()
    @Shared public var isSearching: Bool = false

    // MARK: Loading, Feedback & Sheets
    @Shared public var isLoadingFeed: Bool = false
    @Shared public var isLoadingMore: Bool = false
    @Shared public var statusMessage: String = ""
    @Shared public var showComposeSheet: Bool = false
    @Shared public var composeReplyTarget: MastodonStatus? = nil
    @Shared public var showAccountSheet: Bool = false
    @Shared public var showFiltersSheet: Bool = false
    @Shared public var authFeedback: String = ""
    @Shared public var isVerifyingAuth: Bool = false

    // MARK: Filters & Media Caches
    @Shared public var filterVersion: Int = 1
    @Shared public var mediaVersion: Int = 0
    @Shared public var workSeq: Int = 0
    @Shared public var mediaQueueSeq: Int = 0
    @Shared public var expandedCWIDs: [String] = []
    @Shared public var revealedMediaIDs: [String] = []
    @Shared public var revealedFilteredIDs: [String] = []
    @Shared public var activeAltText: String? = nil

    private enum PendingWork: Sendable {
        case loadFeed
        case loadMore
        case loadExplore
        case loadNotifications
        case search
        case loadThread(statusID: String)
        case loadProfile(accountID: String)
        case connect(instance: String, token: String)
        case oauthSignIn(instance: String)
        case postStatus(text: String, spoiler: String, visibility: StatusVisibility, replyTo: String?, poll: [String])
        case statusAction(statusID: String, action: String)
        case votePoll(pollID: String, choice: Int)
    }

    private var pendingWork: [PendingWork] = []
    private var pendingPhotoURLs: [String] = []
    private var pendingBlurHashes: [BlurHashBatchItem] = []
    private var blurHashCache = OwnedBlurHashCache()
    private var filterEngine = StatusFilterEngine()
    private var remotePhotos: [String: Photo] = [:]
    private var inflightPhotoURLs: Set<String> = []
    private var failedPhotoURLs: Set<String> = []
    private var hasBootstrapped = false

    private func enqueue(_ item: PendingWork) {
        pendingWork.append(item)
        workSeq &+= 1
    }

    /// Processes all queued interactive network actions on Loom's structured task lane.
    public func processPendingWork() async {
        while !pendingWork.isEmpty {
            let item = pendingWork.removeFirst()
            switch item {
            case .loadFeed:
                await loadCurrentFeed()
            case .loadMore:
                await loadMorePosts()
            case .loadExplore:
                await loadExploreData()
            case .loadNotifications:
                await loadNotifications()
            case .search:
                await runLiveSearch()
            case .loadThread(let statusID):
                let ctx = await Self.fetchContextBackground(session: session, statusID: statusID)
                threadContext = ctx
                threadLoading = false
                prefetchVisibleMedia(for: ctx.ancestors)
                prefetchVisibleMedia(for: ctx.descendants)
            case .loadProfile(let accountID):
                await loadProfileStatuses(for: accountID)
            case .connect(let instance, let token):
                await connect(instance: instance, accessToken: token)
            case .oauthSignIn(let instance):
                await signInWithOAuth(instance: instance)
            case .postStatus(let text, let spoiler, let visibility, let replyTo, let poll):
                if let created = await Self.postStatusBackground(
                    session: session,
                    content: text,
                    spoilerText: spoiler,
                    visibility: visibility,
                    inReplyToId: replyTo,
                    pollOptions: poll
                ) {
                    statuses.insert(created, at: 0)
                    if let replyTo { mutateStatus(id: replyTo) { $0.repliesCount &+= 1 } }
                }
            case .statusAction(let statusID, let action):
                _ = await Self.performActionBackground(session: session, statusID: statusID, action: action)
            case .votePoll(let pollID, let choice):
                _ = await Self.votePollBackground(session: session, pollID: pollID, choice: choice)
            }
        }
    }

    /// Decodes queued BlurHash placeholders and downloads remote avatars/media concurrently across CPU cores
    /// via `swift-parallel` (`BlurHashSIMD.decodeBatchParallel` + `MastodonClient.downloadMediaBatchParallel`).
    public func processMediaQueue() async {
        // 1. Multi-core Parallel batch BlurHash pre-decoding
        if !pendingBlurHashes.isEmpty {
            let bhBatch = pendingBlurHashes
            pendingBlurHashes.removeAll(keepingCapacity: true)
            let decodedBH = await BlurHashSIMD.decodePhotosParallel(bhBatch)
            var updatedBH = false
            for entry in decodedBH {
                if let photo = entry.photo {
                    blurHashCache.insertDecoded(cacheKey: entry.cacheKey, photo: photo)
                    updatedBH = true
                }
            }
            if updatedBH { mediaVersion &+= 1 }
        }

        // 2. Multi-core Parallel batch TLS 1.3 media download + off-main-thread decode
        while !pendingPhotoURLs.isEmpty {
            let batchCount = min(6, pendingPhotoURLs.count)
            var batch: [String] = []
            batch.reserveCapacity(batchCount)
            for _ in 0..<batchCount {
                let url = pendingPhotoURLs.removeFirst()
                if remotePhotos[url] == nil && !failedPhotoURLs.contains(url) {
                    batch.append(url)
                } else {
                    inflightPhotoURLs.remove(url)
                }
            }
            guard !batch.isEmpty else { continue }

            let downloaded = await Self.downloadMediaBatchBackground(urls: batch)
            var anyUpdated = false
            for item in downloaded {
                inflightPhotoURLs.remove(item.url)
                if let bytes = item.bytes, let photo = await Photo.decoded(bytes) {
                    if remotePhotos.count > 180 { remotePhotos.removeAll() }
                    remotePhotos[item.url] = photo
                    anyUpdated = true
                } else {
                    failedPhotoURLs.insert(item.url)
                }
            }
            if anyUpdated { mediaVersion &+= 1 }
        }
    }

    /// Creates a store configured for live Mastodon connectivity.
    public init() {}

    /// Creates a store pre-populated with statuses (used by deterministic headless UI verification).
    public init(initialStatuses: [MastodonStatus], trendingTags: [TrendingTag] = []) {
        self.statuses = initialStatuses
        self.trendingTags = trendingTags
        self.hasBootstrapped = true
    }

    // MARK: Initial Live Bootstrap

    /// Connects live to the active Mastodon server on first appearance without blocking the UI thread.
    public func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        await loadCurrentFeed()
        await loadExploreData()
    }

    // MARK: Background Network Helpers (Off Main Thread)

    @concurrent
    private static func fetchTimelineBackground(
        session: SessionCredentials,
        kind: TimelineKind,
        hashtag: String?,
        maxID: String?
    ) async -> [MastodonStatus]? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        if let hashtag, !hashtag.isEmpty {
            return try? client.fetchHashtagTimeline(session: session, tag: hashtag, limit: 20)
        }
        return try? client.fetchTimeline(session: session, kind: kind, maxID: maxID, limit: 20)
    }

    @concurrent
    private static func fetchExploreBackground(session: SessionCredentials) async -> ([TrendingTag], [MastodonCard]) {
        let client = MastodonClient(transport: LiveHTTPTransport())
        let tags = client.fetchTrendingTags(session: session, limit: 12)
        let links = client.fetchTrendingLinks(session: session, limit: 8)
        return (tags, links)
    }

    @concurrent
    private static func fetchContextBackground(session: SessionCredentials, statusID: String) async -> StatusContext {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.fetchContext(session: session, statusID: statusID)
    }

    @concurrent
    private static func fetchAccountStatusesBackground(session: SessionCredentials, accountID: String) async -> [MastodonStatus] {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.fetchAccountStatuses(session: session, accountID: accountID, limit: 20)
    }

    @concurrent
    private static func searchBackground(session: SessionCredentials, query: String) async -> SearchResults {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.search(session: session, query: query, limit: 10)
    }

    @concurrent
    private static func fetchNotificationsBackground(session: SessionCredentials) async -> [MastodonNotification] {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.fetchNotifications(session: session, limit: 20)
    }

    @concurrent
    private static func verifyCredentialsBackground(session: SessionCredentials) async -> MastodonAccount? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.verifyCredentials(session: session)
    }

    @concurrent
    private static func downloadMediaBatchBackground(urls: [String]) async -> [(url: String, bytes: [UInt8]?)] {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return await client.downloadMediaBatchParallel(urls: urls, maxBytes: 2 * 1024 * 1024, maxWorkers: 6)
    }

    @concurrent
    private static func performOAuthLoginBackground(instance: String) async -> (session: SessionCredentials?, error: MasthainError?) {
        let client = MastodonClient(transport: LiveHTTPTransport())
        do {
            let creds = try client.performInteractiveOAuthLogin(instance: instance)
            return (creds, nil)
        } catch {
            return (nil, error)
        }
    }

    @concurrent
    private static func postStatusBackground(
        session: SessionCredentials,
        content: String,
        spoilerText: String,
        visibility: StatusVisibility,
        inReplyToId: String?,
        pollOptions: [String]
    ) async -> MastodonStatus? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.postStatus(
            session: session,
            content: content,
            spoilerText: spoilerText,
            visibility: visibility,
            inReplyToId: inReplyToId,
            pollOptions: pollOptions
        )
    }

    @concurrent
    private static func performActionBackground(session: SessionCredentials, statusID: String, action: String) async -> MastodonStatus? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.performStatusAction(session: session, statusID: statusID, action: action)
    }

    @concurrent
    private static func votePollBackground(session: SessionCredentials, pollID: String, choice: Int) async -> Bool {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.votePoll(session: session, pollID: pollID, choices: [choice])
    }

    // MARK: Feed Loading & Pagination

    /// Active ``TimelineKind`` corresponding to the selected sidebar destination.
    public var currentTimelineKind: TimelineKind {
        switch destination ?? .local {
        case .home: session.isSignedIn ? .home : .local
        case .local: .local
        case .federated: .federated
        case .trending: .trending
        case .bookmarks: .bookmarks
        default: .local
        }
    }

    /// Loads fresh live posts from the connected Mastodon server for the current feed or hashtag.
    public func loadCurrentFeed() async {
        let kind = currentTimelineKind
        let activeTag = activeHashtag
        let currentSession = session

        if kind == .bookmarks && !currentSession.isSignedIn {
            statuses = localBookmarks
            statusMessage = ""
            return
        }

        isLoadingFeed = true
        statusMessage = ""

        var effectiveKind = kind
        var fetched = await Self.fetchTimelineBackground(
            session: currentSession,
            kind: effectiveKind,
            hashtag: activeTag,
            maxID: nil
        )

        // Some instances (like mastodon.social) require auth for `/api/v1/timelines/public`;
        // automatically fall back to live `/api/v1/trends/statuses` so the user always sees real posts.
        if (fetched == nil || fetched?.isEmpty == true) && activeTag == nil && !currentSession.isSignedIn && effectiveKind != .trending {
            effectiveKind = .trending
            fetched = await Self.fetchTimelineBackground(
                session: currentSession,
                kind: .trending,
                hashtag: nil,
                maxID: nil
            )
        }

        isLoadingFeed = false
        if let fetched, !fetched.isEmpty {
            statuses = fetched
            statusMessage = ""
            prefetchVisibleMedia(for: fetched)
        } else {
            statusMessage = "Unable to reach \(currentSession.instance). Check your connection or try another server."
        }
    }

    /// Loads the next older page using Mastodon `max_id` pagination.
    public func loadMorePosts() async {
        guard !isLoadingMore, let oldestID = statuses.last?.id else { return }
        let kind = currentTimelineKind
        if kind == .bookmarks && !session.isSignedIn { return }

        isLoadingMore = true
        let older = await Self.fetchTimelineBackground(
            session: session,
            kind: kind,
            hashtag: activeHashtag,
            maxID: oldestID
        )
        isLoadingMore = false
        if let older, !older.isEmpty {
            var merged = statuses
            for st in older where !merged.contains(where: { $0.id == st.id }) {
                merged.append(st)
            }
            statuses = merged
            prefetchVisibleMedia(for: older)
        }
    }

    /// Loads live trending hashtags and trending news links from the connected instance.
    public func loadExploreData() async {
        let (tags, links) = await Self.fetchExploreBackground(session: session)
        if !tags.isEmpty { trendingTags = tags }
        if !links.isEmpty {
            trendingLinks = links
            for card in links.prefix(6) where !card.imageURL.isEmpty {
                requestRemotePhoto(url: card.imageURL)
            }
        }
    }

    /// Loads live authenticated notifications when signed in.
    public func loadNotifications() async {
        guard session.isSignedIn else { return }
        let items = await Self.fetchNotificationsBackground(session: session)
        notifications = items
        for n in items.prefix(10) where !n.account.avatarURL.isEmpty {
            requestRemotePhoto(url: n.account.avatarURL)
        }
    }

    /// Executes a live server search (`/api/v2/search`).
    public func runLiveSearch() async {
        let q = searchQuery
        guard !q.isEmpty else {
            searchResults = SearchResults()
            return
        }
        isSearching = true
        let results = await Self.searchBackground(session: session, query: q)
        isSearching = false
        searchResults = results
        for a in results.accounts.prefix(8) where !a.avatarURL.isEmpty { requestRemotePhoto(url: a.avatarURL) }
        prefetchVisibleMedia(for: results.statuses)
    }

    // MARK: Navigation Actions

    /// Triggers an asynchronous feed refresh.
    public func refreshFeed() { enqueue(.loadFeed) }

    /// Triggers pagination of older posts.
    public func triggerLoadMore() { enqueue(.loadMore) }

    /// Triggers a live server search.
    public func triggerSearch() { enqueue(.search) }

    /// Triggers an authenticated notifications refresh.
    public func triggerRefreshNotifications() { enqueue(.loadNotifications) }

    /// Triggers server switching or Bearer-token verification.
    public func triggerConnect(instance: String, accessToken: String) {
        enqueue(.connect(instance: instance, token: accessToken))
    }

    /// Triggers one-click RFC 8252 OAuth 2.0 browser sign-in on `instance`.
    public func triggerOAuthSignIn(instance: String) {
        enqueue(.oauthSignIn(instance: instance))
    }

    /// Switches sidebar destination and loads its live feed if needed.
    public func selectDestination(_ next: MasthainDestination) {
        destination = next
        activeHashtag = nil
        detailStack = []
        switch next {
        case .home, .local, .federated, .trending, .bookmarks:
            enqueue(.loadFeed)
        case .explore:
            enqueue(.loadExplore)
        case .notifications:
            enqueue(.loadNotifications)
        case .profile:
            if let acct = signedInAccount { enqueue(.loadProfile(accountID: acct.id)) }
        }
    }

    /// Opens a live hashtag timeline (`/api/v1/timelines/tag/:tag`).
    public func openHashtag(_ tag: String) {
        let clean = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        activeHashtag = clean
        destination = .local
        detailStack = []
        enqueue(.loadFeed)
    }

    /// Clears the active hashtag filter and reloads the current timeline.
    public func clearHashtag() {
        activeHashtag = nil
        enqueue(.loadFeed)
    }

    /// Pushes a live Thread View and fetches its real ancestors and replies from the server.
    public func openThread(_ status: MastodonStatus) {
        detailStack.append(.thread(status))
        threadContext = StatusContext()
        threadLoading = true
        enqueue(.loadThread(statusID: status.id))
    }

    /// Pushes a live Account Profile View and fetches the user's real posts from the server.
    public func openAccount(_ account: MastodonAccount) {
        detailStack.append(.account(account))
        if !account.avatarURL.isEmpty { requestRemotePhoto(url: account.avatarURL) }
        if !account.headerURL.isEmpty { requestRemotePhoto(url: account.headerURL) }
        enqueue(.loadProfile(accountID: account.id))
    }

    private func loadProfileStatuses(for accountID: String) async {
        profileStatuses = []
        profileLoading = true
        let posts = await Self.fetchAccountStatusesBackground(session: session, accountID: accountID)
        profileStatuses = posts
        profileLoading = false
        prefetchVisibleMedia(for: posts)
    }

    /// Pops the top route from the detail navigation stack.
    public func popDetail() {
        if !detailStack.isEmpty { detailStack.removeLast() }
    }

    // MARK: Instance Switching & Token Sign-In

    /// Connects to a public Mastodon server (browse mode) or verifies an access token (signed-in mode).
    public func connect(instance rawInstance: String, accessToken rawToken: String) async {
        let normalized = SessionCredentials.normalizeInstance(rawInstance)
        let trimmedToken = rawToken.split(separator: " ").joined()
        let nextSession = SessionCredentials(instance: normalized, accessToken: trimmedToken)

        if nextSession.isSignedIn {
            isVerifyingAuth = true
            authFeedback = "Verifying credentials on \(normalized)..."
            let verified = await Self.verifyCredentialsBackground(session: nextSession)
            isVerifyingAuth = false
            if let verified {
                session = nextSession
                signedInAccount = verified
                authFeedback = ""
                showAccountSheet = false
                destination = .home
                activeHashtag = nil
                detailStack = []
                if !verified.avatarURL.isEmpty { requestRemotePhoto(url: verified.avatarURL) }
                if !verified.headerURL.isEmpty { requestRemotePhoto(url: verified.headerURL) }
                await loadCurrentFeed()
                await loadExploreData()
                await loadNotifications()
            } else {
                authFeedback = "Could not verify token on \(normalized). Check server domain and token scopes."
            }
        } else {
            session = nextSession
            signedInAccount = nil
            notifications = []
            authFeedback = ""
            showAccountSheet = false
            activeHashtag = nil
            detailStack = []
            if destination == .home { destination = .local }
            await loadCurrentFeed()
            await loadExploreData()
        }
    }

    /// Signs in directly via RFC 8252 OAuth 2.0 loopback browser authorization over pure Embedded Swift TLS 1.3.
    public func signInWithOAuth(instance rawInstance: String) async {
        let normalized = SessionCredentials.normalizeInstance(rawInstance)
        isVerifyingAuth = true
        authFeedback = "Opening \(normalized) in your browser — authorize Masthain to finish signing in…"

        let result = await Self.performOAuthLoginBackground(instance: normalized)
        guard let newSession = result.session else {
            isVerifyingAuth = false
            switch result.error {
            case .oauthRegistrationFailed:
                authFeedback = "Could not register OAuth app on \(normalized). Check the server domain."
            case .oauthBrowserLaunchFailed:
                authFeedback = "Could not launch browser or loopback listener for \(normalized)."
            case .oauthCancelledOrTimedOut:
                authFeedback = "Browser sign-in timed out or was cancelled. Try again."
            case .oauthTokenExchangeFailed:
                authFeedback = "Server rejected the OAuth token exchange on \(normalized)."
            default:
                authFeedback = "Sign-in failed on \(normalized)."
            }
            return
        }

        authFeedback = "Verifying account on \(normalized)…"
        let verified = await Self.verifyCredentialsBackground(session: newSession)
        isVerifyingAuth = false
        if let verified {
            session = newSession
            signedInAccount = verified
            authFeedback = ""
            showAccountSheet = false
            destination = .home
            activeHashtag = nil
            detailStack = []
            if !verified.avatarURL.isEmpty { requestRemotePhoto(url: verified.avatarURL) }
            if !verified.headerURL.isEmpty { requestRemotePhoto(url: verified.headerURL) }
            await loadCurrentFeed()
            await loadExploreData()
            await loadNotifications()
        } else {
            authFeedback = "Authorized on \(normalized), but verifying account credentials failed."
        }
    }

    /// Signs out of the current Mastodon access token while staying connected to the server publicly.
    public func signOut() {
        session = SessionCredentials(instance: session.instance, accessToken: "")
        signedInAccount = nil
        notifications = []
        if destination == .home { destination = .local }
        enqueue(.loadFeed)
    }

    // MARK: Progressive Media & BlurHash Photo Loading

    /// Returns the real downloaded `Photo` for `url` if ready, kicking off an async background download otherwise.
    public func remotePhoto(for url: String) -> Photo? {
        _ = mediaVersion
        guard !url.isEmpty else { return nil }
        if let hit = remotePhotos[url] { return hit }
        requestRemotePhoto(url: url)
        return nil
    }

    /// Returns a fast SIMD-decoded BlurHash placeholder `Photo` while the real image downloads.
    public func blurHashPhoto(for hash: String, width: Int = 32, height: Int = 24) -> Photo? {
        blurHashCache.photo(for: hash, width: width, height: height)
    }

    private func requestRemotePhoto(url: String) {
        guard !url.isEmpty,
              remotePhotos[url] == nil,
              !inflightPhotoURLs.contains(url),
              !failedPhotoURLs.contains(url),
              url.hasPrefix("https://") || url.hasPrefix("http://")
        else { return }

        inflightPhotoURLs.insert(url)
        pendingPhotoURLs.append(url)
        mediaQueueSeq &+= 1
    }

    private func prefetchVisibleMedia(for batch: [MastodonStatus]) {
        var addedBH = false
        for st in batch.prefix(12) {
            if !st.account.avatarURL.isEmpty { requestRemotePhoto(url: st.account.avatarURL) }
            for att in st.attachments.prefix(2) {
                if !att.blurHash.isEmpty {
                    let item = BlurHashBatchItem(hash: att.blurHash.string, width: 32, height: 24)
                    if !blurHashCache.contains(cacheKey: item.cacheKey) {
                        pendingBlurHashes.append(item)
                        addedBH = true
                    }
                }
                if !att.displayImageURL.isEmpty {
                    requestRemotePhoto(url: att.displayImageURL)
                }
            }
            if let card = st.card, !card.imageURL.isEmpty {
                requestRemotePhoto(url: card.imageURL)
            }
        }
        if addedBH { mediaQueueSeq &+= 1 }
    }

    // MARK: Interactive Post Actions (Live API + Optimistic UI)

    /// Toggles favourite state on a status, syncing with the server when signed in.
    public func toggleFavourite(_ statusID: String) {
        var newState = false
        mutateStatus(id: statusID) { st in
            st.favourited.toggle()
            st.favouritesCount = max(0, st.favouritesCount + (st.favourited ? 1 : -1))
            newState = st.favourited
        }
        if session.isSignedIn {
            enqueue(.statusAction(statusID: statusID, action: newState ? "favourite" : "unfavourite"))
        }
    }

    /// Toggles boost (reblog) state on a status, syncing with the server when signed in.
    public func toggleReblog(_ statusID: String) {
        var newState = false
        mutateStatus(id: statusID) { st in
            st.reblogged.toggle()
            st.reblogsCount = max(0, st.reblogsCount + (st.reblogged ? 1 : -1))
            newState = st.reblogged
        }
        if session.isSignedIn {
            enqueue(.statusAction(statusID: statusID, action: newState ? "reblog" : "unreblog"))
        }
    }

    /// Toggles bookmark state on a status, syncing with the server when signed in.
    public func toggleBookmark(_ statusID: String) {
        var bookmarkedNow = false
        var snapshot: MastodonStatus? = nil
        mutateStatus(id: statusID) { st in
            st.bookmarked.toggle()
            bookmarkedNow = st.bookmarked
            snapshot = st
        }
        if let snapshot {
            if bookmarkedNow {
                if !localBookmarks.contains(where: { $0.id == snapshot.id }) {
                    localBookmarks.insert(snapshot, at: 0)
                }
            } else {
                localBookmarks.removeAll { $0.id == snapshot.id }
            }
        }
        if session.isSignedIn {
            enqueue(.statusAction(statusID: statusID, action: bookmarkedNow ? "bookmark" : "unbookmark"))
        }
    }

    /// Votes for `optionIndex` on an interactive poll.
    public func votePoll(statusID: String, optionIndex: Int) {
        var pollID: String? = nil
        mutateStatus(id: statusID) { st in
            guard var poll = st.poll, !poll.voted, !poll.expired,
                  optionIndex >= 0, optionIndex < poll.options.count else { return }
            poll.voted = true
            poll.ownVotes = [optionIndex]
            poll.votesCount &+= 1
            poll.options[optionIndex].votesCount &+= 1
            st.poll = poll
            pollID = poll.id
        }
        if session.isSignedIn, let pollID {
            enqueue(.votePoll(pollID: pollID, choice: optionIndex))
        }
    }

    /// Publishes a new post or reply (remotely when signed in, or locally when browsing as guest).
    public func publishPost(
        text: String,
        spoilerText: String,
        visibility: StatusVisibility,
        pollOptions: [String]
    ) {
        guard !text.isEmpty else { return }
        let replyTarget = composeReplyTarget
        let validPoll = pollOptions.filter { !$0.isEmpty }
        showComposeSheet = false
        composeReplyTarget = nil

        if session.isSignedIn {
            enqueue(.postStatus(
                text: text,
                spoiler: spoilerText,
                visibility: visibility,
                replyTo: replyTarget?.id,
                poll: validPoll
            ))
        } else {
            let guest = MastodonAccount(
                id: "guest",
                username: "you",
                acct: "you@\(session.instance)",
                displayName: "You (Local Draft)"
            )
            let poll: MastodonPoll? = validPoll.count >= 2 ? MastodonPoll(
                id: "draft-poll-\(statuses.count)",
                options: validPoll.map { PollOption(title: $0, votesCount: 0) },
                expiresLabel: "24h"
            ) : nil
            let draft = MastodonStatus(
                id: "draft-\(statuses.count + 1)",
                relativeTime: "now",
                account: guest,
                contentHTML: "<p>\(text)</p>",
                spoilerText: spoilerText,
                visibility: visibility,
                inReplyToId: replyTarget?.id,
                poll: poll,
                instanceDomain: session.instance
            )
            statuses.insert(draft, at: 0)
        }
    }

    private func mutateStatus(id: String, _ edit: (inout MastodonStatus) -> Void) {
        if let idx = statuses.firstIndex(where: { $0.id == id }) {
            var copy = statuses
            edit(&copy[idx])
            statuses = copy
        }
        if let idx = profileStatuses.firstIndex(where: { $0.id == id }) {
            var copy = profileStatuses
            edit(&copy[idx])
            profileStatuses = copy
        }
    }

    // MARK: Spoilers, Sensitive Media & Keyword Filters

    public func isCWExpanded(_ statusID: String) -> Bool { expandedCWIDs.contains(statusID) }
    public func toggleCW(_ statusID: String) {
        if let i = expandedCWIDs.firstIndex(of: statusID) { expandedCWIDs.remove(at: i) }
        else { expandedCWIDs.append(statusID) }
    }

    public func isMediaRevealed(_ statusID: String) -> Bool { revealedMediaIDs.contains(statusID) }
    public func toggleMediaReveal(_ statusID: String) {
        if let i = revealedMediaIDs.firstIndex(of: statusID) { revealedMediaIDs.remove(at: i) }
        else { revealedMediaIDs.append(statusID) }
    }

    public func isFilteredRevealed(_ statusID: String) -> Bool { revealedFilteredIDs.contains(statusID) }
    public func revealFiltered(_ statusID: String) {
        if !revealedFilteredIDs.contains(statusID) { revealedFilteredIDs.append(statusID) }
    }

    public var filterRules: [FilterRule] { _ = filterVersion; return filterEngine.rules }
    public var hideBoosts: Bool {
        get { _ = filterVersion; return filterEngine.hideBoosts }
        set { filterEngine.hideBoosts = newValue; filterVersion = filterEngine.generation }
    }
    public var hideReplies: Bool {
        get { _ = filterVersion; return filterEngine.hideReplies }
        set { filterEngine.hideReplies = newValue; filterVersion = filterEngine.generation }
    }

    public func addFilterRule(title: String, keyword: String, action: FilterAction) {
        guard !keyword.isEmpty else { return }
        filterEngine.addRule(title: title.isEmpty ? keyword : title, keyword: keyword, action: action)
        filterVersion = filterEngine.generation
    }

    public func toggleFilterRule(id: Int) {
        filterEngine.toggleRule(id: id)
        filterVersion = filterEngine.generation
    }

    public func removeFilterRule(id: Int) {
        filterEngine.removeRule(id: id)
        filterVersion = filterEngine.generation
    }

    public func filterDecision(for status: borrowing MastodonStatus) -> FilterDecision {
        _ = filterVersion
        return filterEngine.evaluate(status)
    }

    /// Statuses filtered by the active keyword/boost/reply rules.
    public var visibleStatuses: [MastodonStatus] {
        _ = filterVersion
        return statuses.filter { st in
            if case .hide = filterEngine.evaluate(st) { return false }
            return true
        }
    }

    /// Routes an inline link tap inside a post (`#hashtag` opens live hashtag timeline, mentions trigger search).
    public func handleLinkTap(_ href: String) {
        let bytes = href.utf8Span.span
        let tagsPrefix = "/tags/".utf8Span.span
        if containsASCIICaseInsensitive(bytes, tagsPrefix) {
            if let lastSlash = href.lastIndex(of: "/") {
                let tag = String(href[href.index(after: lastSlash)...])
                if !tag.isEmpty { openHashtag(tag); return }
            }
        }
        if containsASCIICaseInsensitive(bytes, "/@".utf8Span.span) {
            if let atIdx = href.lastIndex(of: "@") {
                let handle = String(href[atIdx...])
                searchQuery = handle
                destination = .explore
                detailStack = []
                enqueue(.search)
                return
            }
        }
    }
}
