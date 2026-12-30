// MasthainStore.swift — Reactive @Shared Mastodon application store with live async networking,
// multi-core image/GIF/WebP decoding, LoomMedia video/audio playback, full-screen lightbox,
// account relationships, live themes, and floating glass toast feedback.

public import Loom
import LoomFlow
public import LoomMedia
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
/// multi-frame animated images, `LoomMedia` video/audio players, full-screen lightbox, and themes.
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
    @Shared public var trendingStatuses: [MastodonStatus] = []
    @Shared public var trendingTags: [TrendingTag] = []
    @Shared public var trendingLinks: [MastodonCard] = []
    @Shared public var notifications: [MastodonNotification] = []
    @Shared public var exploreTab: ExploreTab = .posts
    @Shared public var notificationFilter: NotificationFilter = .all

    // MARK: Thread & Author Profile Cache
    @Shared public var threadContext: StatusContext = StatusContext()
    @Shared public var threadLoading: Bool = false
    @Shared public var profileAccountID: String = ""
    @Shared public var profileTab: ProfileTab = .posts
    @Shared public var profileStatuses: [MastodonStatus] = []
    @Shared public var profileMediaStatuses: [MastodonStatus] = []
    @Shared public var profileLoading: Bool = false
    @Shared public var profileMediaLoading: Bool = false
    @Shared public var relationships: [String: AccountRelationship] = [:]

    // MARK: Live Search
    @Shared public var searchQuery: String = ""
    @Shared public var searchResults: SearchResults = SearchResults()
    @Shared public var isSearching: Bool = false

    // MARK: Loading, Feedback, Toasts & Sheets
    @Shared public var isLoadingFeed: Bool = false
    @Shared public var isLoadingMore: Bool = false
    @Shared public var statusMessage: String = ""
    @Shared public var showComposeSheet: Bool = false
    @Shared public var composeReplyTarget: MastodonStatus? = nil
    @Shared public var composePrefillText: String = ""
    @Shared public var showAccountSheet: Bool = false
    @Shared public var showFiltersSheet: Bool = false
    @Shared public var showSettingsSheet: Bool = false
    @Shared public var authFeedback: String = ""
    @Shared public var isVerifyingAuth: Bool = false
    @Shared public var toasts: [Toast] = []

    // MARK: Theme, Density & Media Playback Preferences
    @Shared public var themePreset: MasthainThemePreset = .indigo
    @Shared public var displayDensity: StatusDisplayDensity = .large
    @Shared public var mediaDisplayMode: MediaDisplayMode = .hideSensitive
    @Shared public var autoPlayGIFs: Bool = true
    @Shared public var autoPlayVideos: Bool = false
    @Shared public var muteVideosByDefault: Bool = true
    @Shared public var showAltBadges: Bool = true

    // MARK: Full-Screen Media Lightbox
    @Shared public var lightboxAttachments: [MastodonAttachment] = []
    @Shared public var lightboxIndex: Int = 0
    @Shared public var showLightbox: Bool = false
    @Shared public var lightboxShowAltDrawer: Bool = false

    // MARK: Filters & Media Reactivity Triggers
    @Shared public var filterVersion: Int = 1
    @Shared public var mediaVersion: Int = 0
    @Shared public var videoVersion: Int = 0
    @Shared public var workSeq: Int = 0
    @Shared public var mediaQueueSeq: Int = 0
    @Shared public var videoQueueSeq: Int = 0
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
        case loadProfileMedia(accountID: String)
        case toggleFollow(accountID: String, follow: Bool)
        case connect(instance: String, token: String)
        case oauthSignIn(instance: String)
        case postStatus(
            text: String,
            spoiler: String,
            visibility: StatusVisibility,
            replyTo: String?,
            poll: [String],
            sensitive: Bool,
            pollExpiresIn: Int,
            pollMultiple: Bool
        )
        case statusAction(statusID: String, action: String)
        case votePoll(pollID: String, choice: Int)
        case saveAttachment(MastodonAttachment)
    }

    private struct VideoLoadRequest: Sendable {
        let url: String
        let loops: Bool
        let autoPlay: Bool
        let muted: Bool
    }

    private var pendingWork: [PendingWork] = []
    private var pendingPhotoURLs: [String] = []
    private var pendingFullResURLs: [String] = []
    private var pendingBlurHashes: [BlurHashBatchItem] = []
    private var pendingVideoLoads: [VideoLoadRequest] = []

    private var blurHashCache = OwnedBlurHashCache()
    private var filterEngine = StatusFilterEngine()
    private var remoteAssets: [String: DecodedImageAsset] = [:]
    private var remoteAssetOrder: [String] = []
    private var rawMediaBytesCache: [String: [UInt8]] = [:]
    private var rawMediaBytesOrder: [String] = []
    private var inflightPhotoURLs: Set<String> = []
    private var failedPhotoURLs: Set<String> = []

    private var videoPlayers: [String: Player] = [:]
    private var videoPlayerOrder: [String] = []
    private var loadingVideoURLs: Set<String> = []
    private var failedVideoURLs: Set<String> = []

    private var loomServices: Services? = nil
    private var hasBootstrapped = false
    private let isHeadlessVerification: Bool

    /// Whether reactive `.task` background network/media queues should run (disabled in deterministic headless verification).
    public var runsBackgroundTasks: Bool { !isHeadlessVerification }

    /// Current live accent color derived from ``themePreset``.
    public var accentColor: Color {
        Color(themePreset.accentHex)
    }

    /// Binds platform clipboard and browser URL services from `Loom.UI`.
    public func bindServices(_ services: Services) {
        if loomServices == nil { loomServices = services }
    }

    /// Displays a floating glass toast message at the bottom of the window.
    public func showToast(_ text: String, symbol: Symbol? = nil) {
        var next = toasts
        next.append(Toast(text, symbol: symbol))
        if next.count > 5 { next.removeFirst(next.count - 5) }
        toasts = next
    }

    /// Copies `text` to the system clipboard via `Loom.Services` and presents toast confirmation.
    public func copyToClipboard(_ text: String, feedback: String = "Copied to clipboard") {
        guard !text.isEmpty else { return }
        loomServices?.copy(text)
        showToast(feedback, symbol: .copy)
    }

    /// Opens an external HTTP/HTTPS link using `Loom.Services` or pure POSIX fallback.
    public func openExternalURL(_ url: String) {
        guard url.hasPrefix("https://") || url.hasPrefix("http://") else { return }
        if let services = loomServices {
            services.open(url)
        } else {
            MastodonClient<LiveHTTPTransport>.openExternalBrowser(url: url)
        }
    }

    private func enqueue(_ item: PendingWork) {
        guard !isHeadlessVerification else { return }
        pendingWork.append(item)
        workSeq &+= 1
    }

    /// Processes all queued interactive network actions on Loom's structured task lane.
    public func processPendingWork() async {
        guard !isHeadlessVerification else { return }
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
            case .loadProfileMedia(let accountID):
                await loadProfileMediaStatuses(for: accountID)
            case .toggleFollow(let accountID, let follow):
                if let updated = await Self.setFollowingBackground(session: session, accountID: accountID, follow: follow) {
                    var map = relationships
                    map[accountID] = updated
                    relationships = map
                }
            case .connect(let instance, let token):
                await connect(instance: instance, accessToken: token)
            case .oauthSignIn(let instance):
                await signInWithOAuth(instance: instance)
            case .postStatus(let text, let spoiler, let visibility, let replyTo, let poll, let sensitive, let expiresIn, let multiple):
                if let created = await Self.postStatusBackground(
                    session: session,
                    content: text,
                    spoilerText: spoiler,
                    visibility: visibility,
                    inReplyToId: replyTo,
                    pollOptions: poll,
                    sensitive: sensitive,
                    pollExpiresIn: expiresIn,
                    pollMultiple: multiple
                ) {
                    statuses.insert(created, at: 0)
                    if let replyTo { mutateStatus(id: replyTo) { $0.repliesCount &+= 1 } }
                    showToast("Post published", symbol: .checkCircle)
                } else {
                    showToast("Failed to publish post", symbol: .warning)
                }
            case .statusAction(let statusID, let action):
                _ = await Self.performActionBackground(session: session, statusID: statusID, action: action)
            case .votePoll(let pollID, let choice):
                _ = await Self.votePollBackground(session: session, pollID: pollID, choice: choice)
            case .saveAttachment(let att):
                await performSaveAttachment(att)
            }
        }
    }

    /// Decodes queued BlurHash placeholders and downloads remote avatars/media concurrently across CPU cores
    /// via `swift-parallel`, supporting multi-frame GIF/WebP animations and full-resolution lightbox upgrades.
    public func processMediaQueue() async {
        guard !isHeadlessVerification else { return }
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

        // 2. Priority full-resolution lightbox image loads (up to 12 MB)
        while !pendingFullResURLs.isEmpty {
            let url = pendingFullResURLs.removeFirst()
            if remoteAssets[url] != nil {
                inflightPhotoURLs.remove(url)
                continue
            }
            let bytes = await Self.downloadFullImageBackground(url: url)
            inflightPhotoURLs.remove(url)
            if let bytes, let asset = await MediaImageDecoder.decode(bytes) {
                storeAsset(asset, for: url)
                storeRawBytes(bytes, for: url)
                mediaVersion &+= 1
            } else {
                failedPhotoURLs.insert(url)
                mediaVersion &+= 1
            }
        }

        // 3. Multi-core Parallel batch TLS 1.3 media download + off-main-thread decode (including animated GIF/WebP)
        while !pendingPhotoURLs.isEmpty {
            let batchCount = min(6, pendingPhotoURLs.count)
            var batch: [String] = []
            batch.reserveCapacity(batchCount)
            for _ in 0..<batchCount {
                let url = pendingPhotoURLs.removeFirst()
                if remoteAssets[url] == nil && !failedPhotoURLs.contains(url) {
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
                if let bytes = item.bytes, let asset = await MediaImageDecoder.decode(bytes) {
                    storeAsset(asset, for: item.url)
                    anyUpdated = true
                } else {
                    failedPhotoURLs.insert(item.url)
                    anyUpdated = true
                }
            }
            if anyUpdated { mediaVersion &+= 1 }
        }
    }

    /// Processes queued video, GIFV, and audio downloads and initializes `LoomMedia.Player` instances.
    public func processVideoQueue() async {
        guard !isHeadlessVerification else { return }
        while !pendingVideoLoads.isEmpty {
            let req = pendingVideoLoads.removeFirst()
            if let existing = videoPlayers[req.url] {
                loadingVideoURLs.remove(req.url)
                existing.setLoops(req.loops)
                existing.setMuted(req.muted)
                if req.autoPlay { existing.play() }
                videoVersion &+= 1
                continue
            }
            let bytes: [UInt8]?
            if let cached = rawMediaBytesCache[req.url] {
                bytes = cached
            } else {
                bytes = await Self.downloadVideoBackground(url: req.url)
            }
            loadingVideoURLs.remove(req.url)
            if let bytes, !bytes.isEmpty {
                storeRawBytes(bytes, for: req.url)
                let player = Player(bytes, loops: req.loops)
                player.setMuted(req.muted)
                if req.autoPlay { player.play() }
                storeVideoPlayer(player, for: req.url)
                failedVideoURLs.remove(req.url)
            } else {
                failedVideoURLs.insert(req.url)
            }
            videoVersion &+= 1
        }
    }

    private func storeAsset(_ asset: DecodedImageAsset, for url: String) {
        if remoteAssets[url] == nil {
            remoteAssetOrder.append(url)
            if remoteAssetOrder.count > 240 {
                let evictCount = 40
                for i in 0..<evictCount {
                    remoteAssets.removeValue(forKey: remoteAssetOrder[i])
                }
                remoteAssetOrder.removeFirst(evictCount)
            }
        }
        remoteAssets[url] = asset
        failedPhotoURLs.remove(url)
    }

    private func storeRawBytes(_ bytes: [UInt8], for url: String) {
        if rawMediaBytesCache[url] == nil {
            rawMediaBytesOrder.append(url)
            while rawMediaBytesOrder.count > 5 {
                let oldest = rawMediaBytesOrder.removeFirst()
                rawMediaBytesCache.removeValue(forKey: oldest)
            }
        }
        rawMediaBytesCache[url] = bytes
    }

    private func storeVideoPlayer(_ player: Player, for url: String) {
        if videoPlayers[url] == nil {
            videoPlayerOrder.append(url)
            while videoPlayerOrder.count > 6 {
                let oldest = videoPlayerOrder.removeFirst()
                if let oldPlayer = videoPlayers.removeValue(forKey: oldest) {
                    oldPlayer.pause()
                }
            }
        }
        videoPlayers[url] = player
    }

    /// Creates a store configured for live Mastodon connectivity.
    @export(interface)
    public init() {
        self.isHeadlessVerification = false
    }

    /// Creates a store pre-populated with statuses (used by deterministic headless UI verification).
    @export(interface)
    public init(initialStatuses: [MastodonStatus], trendingTags: [TrendingTag] = []) {
        self.isHeadlessVerification = true
        self.statuses = initialStatuses
        self.trendingTags = trendingTags
        self.hasBootstrapped = true
    }

    // MARK: Initial Live Bootstrap

    /// Connects live to the active Mastodon server on first appearance without blocking the UI thread.
    public func bootstrapIfNeeded() async {
        guard !isHeadlessVerification, !hasBootstrapped else { return }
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
    private static func fetchExploreBackground(
        session: SessionCredentials
    ) async -> ([MastodonStatus], [TrendingTag], [MastodonCard]) {
        let client = MastodonClient(transport: LiveHTTPTransport())
        let posts = (try? client.fetchTimeline(session: session, kind: .trending, limit: 15)) ?? []
        let tags = client.fetchTrendingTags(session: session, limit: 15)
        let links = client.fetchTrendingLinks(session: session, limit: 10)
        return (posts, tags, links)
    }

    @concurrent
    private static func fetchContextBackground(session: SessionCredentials, statusID: String) async -> StatusContext {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.fetchContext(session: session, statusID: statusID)
    }

    @concurrent
    private static func fetchAccountStatusesBackground(
        session: SessionCredentials,
        accountID: String,
        onlyMedia: Bool,
        excludeReplies: Bool
    ) async -> [MastodonStatus] {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.fetchAccountStatuses(
            session: session,
            accountID: accountID,
            limit: onlyMedia ? 30 : 20,
            onlyMedia: onlyMedia,
            excludeReplies: excludeReplies
        )
    }

    @concurrent
    private static func fetchRelationshipsBackground(
        session: SessionCredentials,
        accountIDs: [String]
    ) async -> [AccountRelationship] {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.fetchRelationships(session: session, accountIDs: accountIDs)
    }

    @concurrent
    private static func setFollowingBackground(
        session: SessionCredentials,
        accountID: String,
        follow: Bool
    ) async -> AccountRelationship? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.setFollowing(session: session, accountID: accountID, follow: follow)
    }

    @concurrent
    private static func searchBackground(session: SessionCredentials, query: String) async -> SearchResults {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.search(session: session, query: query, limit: 12)
    }

    @concurrent
    private static func fetchNotificationsBackground(session: SessionCredentials) async -> [MastodonNotification] {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.fetchNotifications(session: session, limit: 30)
    }

    @concurrent
    private static func verifyCredentialsBackground(session: SessionCredentials) async -> MastodonAccount? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.verifyCredentials(session: session)
    }

    @concurrent
    private static func downloadMediaBatchBackground(urls: [String]) async -> [(url: String, bytes: [UInt8]?)] {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return await client.downloadMediaBatchParallel(urls: urls, maxBytes: 4 * 1024 * 1024, maxWorkers: 6)
    }

    @concurrent
    private static func downloadFullImageBackground(url: String) async -> [UInt8]? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.downloadFullImageBytes(url: url, maxBytes: 12 * 1024 * 1024)
    }

    @concurrent
    private static func downloadVideoBackground(url: String) async -> [UInt8]? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.downloadVideoBytes(url: url, maxBytes: 28 * 1024 * 1024)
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
        pollOptions: [String],
        sensitive: Bool,
        pollExpiresIn: Int,
        pollMultiple: Bool
    ) async -> MastodonStatus? {
        let client = MastodonClient(transport: LiveHTTPTransport())
        return client.postStatus(
            session: session,
            content: content,
            spoilerText: spoilerText,
            visibility: visibility,
            inReplyToId: inReplyToId,
            pollOptions: pollOptions,
            sensitive: sensitive,
            pollExpiresIn: pollExpiresIn,
            pollMultiple: pollMultiple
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
        failedPhotoURLs.removeAll()
        pauseAllVideos()

        var effectiveKind = kind
        var fetched = await Self.fetchTimelineBackground(
            session: currentSession,
            kind: effectiveKind,
            hashtag: activeTag,
            maxID: nil
        )

        // Fallback to live trending statuses if a server restricts unauthenticated public timelines.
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

    /// Loads live trending posts, trending hashtags, and trending news links from the connected instance.
    public func loadExploreData() async {
        let (posts, tags, links) = await Self.fetchExploreBackground(session: session)
        if !posts.isEmpty {
            trendingStatuses = posts
            prefetchVisibleMedia(for: posts)
        }
        if !tags.isEmpty { trendingTags = tags }
        if !links.isEmpty {
            trendingLinks = links
            for card in links.prefix(8) where !card.imageURL.isEmpty {
                requestRemotePhoto(url: card.imageURL)
            }
        }
    }

    /// Loads live authenticated notifications when signed in.
    public func loadNotifications() async {
        guard session.isSignedIn else { return }
        let items = await Self.fetchNotificationsBackground(session: session)
        notifications = items
        for n in items.prefix(15) {
            if !n.account.avatarURL.isEmpty { requestRemotePhoto(url: n.account.avatarURL) }
            if let att = n.status?.attachments.first, !att.displayImageURL.isEmpty {
                requestRemotePhoto(url: att.displayImageURL)
            }
        }
    }

    /// Filtered notifications matching ``notificationFilter``.
    public var filteredNotifications: [MastodonNotification] {
        notifications.filter { notificationFilter.matches($0.kind) }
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
        for a in results.accounts.prefix(10) where !a.avatarURL.isEmpty { requestRemotePhoto(url: a.avatarURL) }
        prefetchVisibleMedia(for: results.statuses)
    }

    // MARK: Navigation Actions

    public func refreshFeed() { enqueue(.loadFeed) }
    public func triggerLoadMore() { enqueue(.loadMore) }
    public func triggerSearch() { enqueue(.search) }
    public func triggerRefreshNotifications() { enqueue(.loadNotifications) }
    public func triggerConnect(instance: String, accessToken: String) {
        enqueue(.connect(instance: instance, token: accessToken))
    }
    public func triggerOAuthSignIn(instance: String) {
        enqueue(.oauthSignIn(instance: instance))
    }

    /// Switches sidebar destination and loads its live feed if needed.
    public func selectDestination(_ next: MasthainDestination) {
        pauseAllVideos()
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
            if let acct = signedInAccount {
                profileAccountID = acct.id
                profileTab = .posts
                enqueue(.loadProfile(accountID: acct.id))
            }
        }
    }

    /// Opens a live hashtag timeline (`/api/v1/timelines/tag/:tag`).
    public func openHashtag(_ tag: String) {
        let clean = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        pauseAllVideos()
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
        pauseAllVideos()
        detailStack.append(.thread(status))
        threadContext = StatusContext()
        threadLoading = true
        enqueue(.loadThread(statusID: status.id))
    }

    /// Pushes a live Account Profile View and fetches the user's real posts and relationship state.
    public func openAccount(_ account: MastodonAccount) {
        pauseAllVideos()
        detailStack.append(.account(account))
        profileAccountID = account.id
        profileTab = .posts
        profileStatuses = []
        profileMediaStatuses = []
        if !account.avatarURL.isEmpty { requestRemotePhoto(url: account.avatarURL) }
        if !account.headerURL.isEmpty { requestRemotePhoto(url: account.headerURL) }
        enqueue(.loadProfile(accountID: account.id))
    }

    /// Switches the active tab (`Posts`, `Replies`, `Media`) on an Account Profile screen.
    public func selectProfileTab(_ tab: ProfileTab, for accountID: String) {
        profileTab = tab
        profileAccountID = accountID
        if tab == .media {
            if profileMediaStatuses.isEmpty {
                enqueue(.loadProfileMedia(accountID: accountID))
            }
        } else {
            enqueue(.loadProfile(accountID: accountID))
        }
    }

    private func loadProfileStatuses(for accountID: String) async {
        profileLoading = true
        let excludeReplies = (profileTab == .posts)
        let posts = await Self.fetchAccountStatusesBackground(
            session: session,
            accountID: accountID,
            onlyMedia: false,
            excludeReplies: excludeReplies
        )
        profileStatuses = posts
        profileLoading = false
        prefetchVisibleMedia(for: posts)

        if session.isSignedIn, relationships[accountID] == nil {
            let rels = await Self.fetchRelationshipsBackground(session: session, accountIDs: [accountID])
            if let rel = rels.first {
                var map = relationships
                map[accountID] = rel
                relationships = map
            }
        }
    }

    private func loadProfileMediaStatuses(for accountID: String) async {
        profileMediaLoading = true
        let mediaPosts = await Self.fetchAccountStatusesBackground(
            session: session,
            accountID: accountID,
            onlyMedia: true,
            excludeReplies: false
        )
        profileMediaStatuses = mediaPosts
        profileMediaLoading = false
        prefetchVisibleMedia(for: mediaPosts)
    }

    /// Follows or unfollows `account` when signed in.
    public func toggleFollow(_ account: MastodonAccount) {
        guard session.isSignedIn else {
            showAccountSheet = true
            showToast("Sign in to follow \(account.handle)", symbol: .person)
            return
        }
        let current = relationships[account.id]?.following ?? false
        let next = !current
        var map = relationships
        var rel = map[account.id] ?? AccountRelationship(id: account.id)
        rel.following = next
        map[account.id] = rel
        relationships = map
        showToast(next ? "Followed \(account.handle)" : "Unfollowed \(account.handle)", symbol: next ? .checkCircle : .person)
        enqueue(.toggleFollow(accountID: account.id, follow: next))
    }

    /// Pops the top route from the detail navigation stack.
    public func popDetail() {
        pauseAllVideos()
        if !detailStack.isEmpty { detailStack.removeLast() }
    }

    // MARK: Instance Switching & Token / OAuth Sign-In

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
                showToast("Signed in as \(verified.handle)", symbol: .checkCircle)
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
            relationships = [:]
            authFeedback = ""
            showAccountSheet = false
            activeHashtag = nil
            detailStack = []
            if destination == .home { destination = .local }
            showToast("Connected to \(normalized)", symbol: .globe)
            await loadCurrentFeed()
            await loadExploreData()
        }
    }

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
            showToast("Welcome, \(verified.effectiveName)", symbol: .checkCircle)
            await loadCurrentFeed()
            await loadExploreData()
            await loadNotifications()
        } else {
            authFeedback = "Authorized on \(normalized), but verifying account credentials failed."
        }
    }

    public func signOut() {
        session = SessionCredentials(instance: session.instance, accessToken: "")
        signedInAccount = nil
        notifications = []
        relationships = [:]
        if destination == .home { destination = .local }
        showToast("Signed out", symbol: .person)
        enqueue(.loadFeed)
    }

    // MARK: Progressive Still/Animated Image & Video/Audio Player Management

    /// Returns the decoded image asset (still or animated GIF/WebP) for `url`, queueing an async download if absent.
    public func remoteAsset(for url: String) -> DecodedImageAsset? {
        _ = mediaVersion
        guard !url.isEmpty else { return nil }
        if let hit = remoteAssets[url] { return hit }
        requestRemotePhoto(url: url)
        return nil
    }

    /// Returns the first frame `Photo` for `url`, queueing an async download if absent.
    public func remotePhoto(for url: String) -> Photo? {
        remoteAsset(for: url)?.firstFrame
    }

    /// Returns `true` when `url` failed to download or decode and can be retried.
    public func isPhotoFailed(_ url: String) -> Bool {
        _ = mediaVersion
        return failedPhotoURLs.contains(url)
    }

    /// Clears a failed image state and retries downloading `url`.
    public func retryRemotePhoto(url: String) {
        guard !url.isEmpty else { return }
        failedPhotoURLs.remove(url)
        inflightPhotoURLs.remove(url)
        requestRemotePhoto(url: url)
        mediaVersion &+= 1
    }

    /// Queues a high-priority full-resolution image download (up to 12 MB) for lightbox viewing.
    public func requestFullResolutionPhoto(url: String) {
        guard !isHeadlessVerification,
              !url.isEmpty,
              remoteAssets[url] == nil,
              !inflightPhotoURLs.contains(url),
              url.hasPrefix("https://") || url.hasPrefix("http://")
        else { return }
        failedPhotoURLs.remove(url)
        inflightPhotoURLs.insert(url)
        pendingFullResURLs.append(url)
        mediaQueueSeq &+= 1
    }

    /// Returns a fast SIMD-decoded BlurHash placeholder `Photo` while the real image downloads.
    public func blurHashPhoto(for hash: String, width: Int = 32, height: Int = 24) -> Photo? {
        blurHashCache.photo(for: hash, width: width, height: height)
    }

    /// Returns an active `LoomMedia.Player` for a video, GIFV, or audio URL if downloaded.
    public func videoPlayer(for url: String) -> Player? {
        _ = videoVersion
        return videoPlayers[url]
    }

    /// `true` while `url` is actively downloading over TLS 1.3.
    public func isVideoLoading(_ url: String) -> Bool {
        _ = videoVersion
        return loadingVideoURLs.contains(url)
    }

    /// `true` if downloading or decoding `url` failed.
    public func isVideoFailed(_ url: String) -> Bool {
        _ = videoVersion
        return failedVideoURLs.contains(url)
    }

    /// Downloads (if needed) and starts or prepares a `LoomMedia.Player` for a video, GIFV, or audio URL.
    public func requestVideoPlayer(url: String, loops: Bool, autoPlay: Bool, muted: Bool) {
        guard !isHeadlessVerification, !url.isEmpty, url.hasPrefix("https://") || url.hasPrefix("http://") else { return }
        if let existing = videoPlayers[url] {
            existing.setLoops(loops)
            existing.setMuted(muted)
            if autoPlay {
                if !muted { pauseAllVideos(exceptURL: url) }
                existing.play()
            }
            videoVersion &+= 1
            return
        }
        guard !loadingVideoURLs.contains(url) else { return }
        failedVideoURLs.remove(url)
        loadingVideoURLs.insert(url)
        pendingVideoLoads.append(VideoLoadRequest(url: url, loops: loops, autoPlay: autoPlay, muted: muted))
        videoVersion &+= 1
        videoQueueSeq &+= 1
    }

    /// Pauses all active `LoomMedia.Player` instances except `exceptURL`.
    public func pauseAllVideos(exceptURL: String? = nil) {
        for (url, player) in videoPlayers where url != exceptURL {
            if player.isPlaying { player.pause() }
        }
    }

    // MARK: Full-Screen Media Lightbox

    /// Opens the full-screen media lightbox carousel at `startIndex`, pausing inline playback and upgrading to full resolution.
    @export(interface)
    public func openLightbox(attachments: [MastodonAttachment], startIndex: Int = 0) {
        guard !attachments.isEmpty else { return }
        let clamped = min(max(startIndex, 0), attachments.count - 1)
        pauseAllVideos()
        lightboxAttachments = attachments
        lightboxIndex = clamped
        lightboxShowAltDrawer = false
        showLightbox = true
        prepareLightboxItem(at: clamped)
    }

    /// Opens a single remote image (such as a profile avatar or header banner) in the full-screen lightbox.
    public func openSingleImageLightbox(url: String, title: String) {
        guard !url.isEmpty else { return }
        let att = MastodonAttachment(id: url, kind: .image, url: url, previewURL: url, altText: title)
        openLightbox(attachments: [att], startIndex: 0)
    }

    /// Preloads full-resolution pixels or `LoomMedia.Player` for the active lightbox slide.
    public func prepareLightboxItem(at index: Int) {
        guard lightboxAttachments.indices.contains(index) else { return }
        let att = lightboxAttachments[index]
        if att.isPlayableVideo || att.isAudio {
            let playURL = att.playableURL
            pauseAllVideos(exceptURL: playURL)
            requestVideoPlayer(
                url: playURL,
                loops: att.kind == .gifv,
                autoPlay: true,
                muted: att.kind == .gifv
            )
        } else {
            let fullURL = att.fullResolutionURL
            if !fullURL.isEmpty { requestFullResolutionPhoto(url: fullURL) }
        }
    }

    /// Dismisses the full-screen media lightbox and pauses active lightbox playback.
    @export(interface)
    public func closeLightbox() {
        showLightbox = false
        lightboxShowAltDrawer = false
        pauseAllVideos()
    }

    /// Saves `attachment` to `~/Downloads` using `LoomSystem.Files` and posts confirmation toast.
    public func saveAttachmentToDownloads(_ attachment: MastodonAttachment) {
        showToast("Saving \(attachment.suggestedFilename)…", symbol: .download)
        enqueue(.saveAttachment(attachment))
    }

    private func performSaveAttachment(_ att: MastodonAttachment) async {
        let targetURL = att.fullResolutionURL
        guard !targetURL.isEmpty else {
            showToast("No downloadable media URL", symbol: .warning)
            return
        }
        let bytes: [UInt8]?
        if let cached = rawMediaBytesCache[targetURL] {
            bytes = cached
        } else if att.isPlayableVideo || att.isAudio {
            bytes = await Self.downloadVideoBackground(url: targetURL)
        } else {
            bytes = await Self.downloadFullImageBackground(url: targetURL)
        }
        guard let bytes, !bytes.isEmpty else {
            showToast("Could not download media", symbol: .warning)
            return
        }
        storeRawBytes(bytes, for: targetURL)
        if let path = MediaFileSaver.saveToDownloads(bytes: bytes, suggestedFilename: att.suggestedFilename) {
            let name = path.split(separator: "/").last.map(String.init) ?? att.suggestedFilename
            showToast("Saved \(name) to Downloads", symbol: .checkCircle)
        } else {
            showToast("Could not write file to Downloads", symbol: .warning)
        }
    }

    private func requestRemotePhoto(url: String) {
        guard !isHeadlessVerification,
              !url.isEmpty,
              remoteAssets[url] == nil,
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
        for st in batch.prefix(16) {
            if !st.account.avatarURL.isEmpty { requestRemotePhoto(url: st.account.avatarURL) }
            for att in st.attachments.prefix(4) {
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

    // MARK: Interactive Post Actions (Live API + Optimistic UI + Toast Feedback)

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
        showToast(bookmarkedNow ? "Added to Bookmarks" : "Removed Bookmark", symbol: .bookmark)
        if session.isSignedIn {
            enqueue(.statusAction(statusID: statusID, action: bookmarkedNow ? "bookmark" : "unbookmark"))
        }
    }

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
        showToast("Vote recorded", symbol: .checkCircle)
        if session.isSignedIn, let pollID {
            enqueue(.votePoll(pollID: pollID, choice: optionIndex))
        }
    }

    /// Opens the composer prefilled with a link to quote `status`.
    public func quoteStatus(_ status: MastodonStatus) {
        composeReplyTarget = nil
        let link = status.url.isEmpty ? status.account.handle : status.url
        composePrefillText = "\n\n\(link)"
        showComposeSheet = true
    }

    /// Opens the composer prefilled with a link from a preview card.
    public func quoteCard(_ card: MastodonCard) {
        composeReplyTarget = nil
        composePrefillText = "\(card.title)\n\(card.url)"
        showComposeSheet = true
    }

    /// Opens the composer targeting `status` as a reply.
    public func beginReply(to status: MastodonStatus) {
        composeReplyTarget = status
        composePrefillText = "\(status.account.handle) "
        showComposeSheet = true
    }

    /// Publishes a new post or reply (remotely when signed in, or locally when browsing as guest).
    public func publishPost(
        text: String,
        spoilerText: String,
        visibility: StatusVisibility,
        pollOptions: [String],
        sensitive: Bool = false,
        pollExpiresIn: Int = 86400,
        pollMultiple: Bool = false
    ) {
        guard !text.isEmpty else { return }
        let replyTarget = composeReplyTarget
        let validPoll = pollOptions.filter { !$0.isEmpty }
        showComposeSheet = false
        composeReplyTarget = nil
        composePrefillText = ""

        if session.isSignedIn {
            enqueue(.postStatus(
                text: text,
                spoiler: spoilerText,
                visibility: visibility,
                replyTo: replyTarget?.id,
                poll: validPoll,
                sensitive: sensitive,
                pollExpiresIn: pollExpiresIn,
                pollMultiple: pollMultiple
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
                multiple: pollMultiple,
                options: validPoll.map { PollOption(title: $0, votesCount: 0) },
                expiresLabel: "\(max(pollExpiresIn / 3600, 1))h"
            ) : nil
            let draft = MastodonStatus(
                id: "draft-\(statuses.count + 1)",
                relativeTime: "now",
                account: guest,
                contentHTML: "<p>\(text)</p>",
                spoilerText: spoilerText,
                visibility: visibility,
                sensitive: sensitive,
                inReplyToId: replyTarget?.id,
                poll: poll,
                instanceDomain: session.instance
            )
            statuses.insert(draft, at: 0)
            showToast("Saved local draft", symbol: .compose)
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
        if let idx = trendingStatuses.firstIndex(where: { $0.id == id }) {
            var copy = trendingStatuses
            edit(&copy[idx])
            trendingStatuses = copy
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

    /// Evaluates whether media attachments for `status` should currently be obscured behind the BlurHash guard.
    public func shouldHideMedia(for status: MastodonStatus) -> Bool {
        switch mediaDisplayMode {
        case .alwaysShow:
            return false
        case .hideSensitive:
            return status.sensitive && !isMediaRevealed(status.id)
        case .hideAll:
            return !isMediaRevealed(status.id)
        }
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
        showToast("Added filter \"\(keyword)\"", symbol: .filter)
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

    /// Routes an inline link tap inside a post (`#hashtag` opens live hashtag timeline, mentions trigger search, external URLs open in browser).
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
        openExternalURL(href)
    }
}
