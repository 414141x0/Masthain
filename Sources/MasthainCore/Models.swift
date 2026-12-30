// Models.swift — Clean Mastodon REST v1/v2 domain models and ISO-8601 relative time formatter.

import TLS

// MARK: - StatusVisibility

/// Privacy scope of a Mastodon status.
public enum StatusVisibility: UInt8, CaseIterable, Hashable, Sendable {
    case `public` = 0
    case unlisted = 1
    case `private` = 2
    case direct = 3

    /// Human-readable display label.
    public var label: String {
        switch self {
        case .public: "Public"
        case .unlisted: "Unlisted"
        case .private: "Followers Only"
        case .direct: "Mentioned Only"
        }
    }

    /// Mastodon REST API wire string.
    public var apiName: String {
        switch self {
        case .public: "public"
        case .unlisted: "unlisted"
        case .private: "private"
        case .direct: "direct"
        }
    }

    /// Parses a wire visibility string directly from a borrowed `Span<UInt8>`.
    public static func fromAPI(_ span: borrowing Span<UInt8>) -> StatusVisibility {
        if spanEqualsASCII(span, "unlisted") { return .unlisted }
        if spanEqualsASCII(span, "private") { return .private }
        if spanEqualsASCII(span, "direct") { return .direct }
        return .public
    }
}

// MARK: - TimelineKind

/// Feed endpoints supported by ``Masthain``.
public enum TimelineKind: Int, CaseIterable, Hashable, Sendable {
    case home = 0
    case local = 1
    case federated = 2
    case trending = 3
    case bookmarks = 4

    /// Display title shown in sidebars and timeline pickers.
    public var title: String {
        switch self {
        case .home: "Home"
        case .local: "Local"
        case .federated: "Federated"
        case .trending: "Trending"
        case .bookmarks: "Bookmarks"
        }
    }

    /// `true` when this timeline requires an authenticated Mastodon Bearer token.
    public var requiresAuth: Bool {
        self == .home || self == .bookmarks
    }
}

// MARK: - SessionCredentials

/// Connection and optional OAuth/access-token credentials for a Mastodon instance.
public struct SessionCredentials: Equatable, Hashable, Sendable {
    /// Normalized Mastodon server domain (for example, `"iosdev.space"` or `"mastodon.social"`).
    public var instance: String

    /// Optional personal access token (`Authorization: Bearer <token>`). Empty when browsing publicly.
    public var accessToken: String

    /// `true` when an access token is present.
    public var isSignedIn: Bool { !accessToken.isEmpty }

    public init(instance: String = "iosdev.space", accessToken: String = "") {
        self.instance = Self.normalizeInstance(instance)
        self.accessToken = accessToken
    }

    /// Strips `https://`, `http://`, leading `@`, and trailing path slashes from a user-entered domain.
    public static func normalizeInstance(_ raw: String) -> String {
        let bytes = raw.utf8Span.span
        var start = 0
        var end = bytes.count
        while start < end && (bytes[start] == 0x20 || bytes[start] == 0x09 || bytes[start] == 0x0A || bytes[start] == 0x40) {
            start &+= 1
        }
        while end > start && (bytes[end &- 1] == 0x20 || bytes[end &- 1] == 0x09 || bytes[end &- 1] == 0x0A || bytes[end &- 1] == 0x2F) {
            end &-= 1
        }
        let trimmed = bytes.extracting(start..<end)
        let s = stringFromSpan(trimmed)
        let lowerBytes = [UInt8](capacity: trimmed.count) { out in
            for i in 0..<trimmed.count {
                let b = trimmed[i]
                out.append((b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b)
            }
        }
        let lower = String(decoding: lowerBytes, as: UTF8.self)
        let ls = lower.utf8Span.span
        var offset = 0
        if ls.count >= 8 && spanEqualsASCII(ls.extracting(0..<8), "https://") {
            offset = 8
        } else if ls.count >= 7 && spanEqualsASCII(ls.extracting(0..<7), "http://") {
            offset = 7
        }
        var slash = ls.count
        for i in offset..<ls.count where ls[i] == 0x2F {
            slash = i
            break
        }
        let host = stringFromSpan(ls.extracting(offset..<slash))
        return host.isEmpty ? (s.isEmpty ? "iosdev.space" : s) : host
    }
}

// MARK: - Profile & Account

/// A custom profile metadata row, optionally rel="me"-verified by the server.
public struct ProfileField: Equatable, Hashable, Sendable {
    public let name: String
    public let value: String
    public let isVerified: Bool

    public init(name: String, value: String, isVerified: Bool = false) {
        self.name = name
        self.value = value
        self.isVerified = isVerified
    }
}

/// A Mastodon user account returned by `/api/v1/accounts` or embedded in a status.
public struct MastodonAccount: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let username: String
    public let acct: String
    public var displayName: String
    public let noteHTML: String
    public let url: String
    public let avatarURL: String
    public let animatedAvatarURL: String
    public let headerURL: String
    public let createdAt: SmallUTF8<32>
    public let avatarBlurHash: SmallUTF8<48>
    public let headerBlurHash: SmallUTF8<48>
    public let avatarColorHex: UInt32
    public let followersCount: Int
    public let followingCount: Int
    public let statusesCount: Int
    public let isBot: Bool
    public let isLocked: Bool
    public let fields: [ProfileField]

    /// Display name falling back to ``username`` when blank.
    public var effectiveName: String {
        displayName.isEmpty ? username : displayName
    }

    /// Formatted `@handle` string.
    public var handle: String {
        acct.hasPrefix("@") ? acct : "@\(acct)"
    }

    /// Human-readable join month & year (for example, `"Joined Mar 2024"`), or empty if unavailable.
    public var formattedJoinedDate: String {
        RelativeTime.formatMonthYear(iso8601: createdAt.span)
    }

    public init(
        id: String,
        username: String,
        acct: String,
        displayName: String = "",
        noteHTML: String = "",
        url: String = "",
        avatarURL: String = "",
        animatedAvatarURL: String = "",
        headerURL: String = "",
        createdAt: SmallUTF8<32> = SmallUTF8<32>(),
        avatarBlurHash: SmallUTF8<48> = SmallUTF8<48>("L6PZfSi_.AyE_3t7t7R**0o#DgR4"),
        headerBlurHash: SmallUTF8<48> = SmallUTF8<48>("LKO2?U%2Tw=w]~RBVZRi};RPxuwH"),
        avatarColorHex: UInt32 = 0x5E5CE6,
        followersCount: Int = 0,
        followingCount: Int = 0,
        statusesCount: Int = 0,
        isBot: Bool = false,
        isLocked: Bool = false,
        fields: [ProfileField] = []
    ) {
        self.id = id
        self.username = username
        self.acct = acct
        self.displayName = displayName
        self.noteHTML = noteHTML
        self.url = url
        self.avatarURL = avatarURL
        self.animatedAvatarURL = animatedAvatarURL.isEmpty ? avatarURL : animatedAvatarURL
        self.headerURL = headerURL
        self.createdAt = createdAt
        self.avatarBlurHash = avatarBlurHash
        self.headerBlurHash = headerBlurHash
        self.avatarColorHex = avatarColorHex
        self.followersCount = followersCount
        self.followingCount = followingCount
        self.statusesCount = statusesCount
        self.isBot = isBot
        self.isLocked = isLocked
        self.fields = fields
    }
}

/// Server relationship state between the signed-in user and another ``MastodonAccount``.
public struct AccountRelationship: Equatable, Hashable, Sendable {
    public let id: String
    public var following: Bool
    public var followedBy: Bool
    public var muting: Bool
    public var blocking: Bool
    public var requested: Bool

    public init(
        id: String,
        following: Bool = false,
        followedBy: Bool = false,
        muting: Bool = false,
        blocking: Bool = false,
        requested: Bool = false
    ) {
        self.id = id
        self.following = following
        self.followedBy = followedBy
        self.muting = muting
        self.blocking = blocking
        self.requested = requested
    }
}

// MARK: - Media, Polls, Cards

/// Kind of media attachment on a Mastodon status.
public enum MediaKind: UInt8, Hashable, Sendable {
    case image = 0
    case gifv = 1
    case video = 2
    case audio = 3
    case unknown = 4

    /// Short badge label for non-still media.
    public var badge: String {
        switch self {
        case .image: "IMG"
        case .gifv: "GIF"
        case .video: "VIDEO"
        case .audio: "AUDIO"
        case .unknown: "MEDIA"
        }
    }

    /// Parses a wire attachment type string from a borrowed `Span<UInt8>`.
    public static func fromAPI(_ span: borrowing Span<UInt8>) -> MediaKind {
        if spanEqualsASCII(span, "image") { return .image }
        if spanEqualsASCII(span, "gifv") { return .gifv }
        if spanEqualsASCII(span, "video") { return .video }
        if spanEqualsASCII(span, "audio") { return .audio }
        return .unknown
    }
}

/// An image, GIF, video, or audio attachment on a ``MastodonStatus``.
public struct MastodonAttachment: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let kind: MediaKind
    public let url: String
    public let previewURL: String
    public let remoteURL: String
    public let altText: String
    public let blurHash: SmallUTF8<48>
    public let width: Int
    public let height: Int
    public let duration: Double
    public let focusX: Float
    public let focusY: Float

    /// Best still image URL for inline feed display (`previewURL` preferred over full `url`).
    public var displayImageURL: String {
        previewURL.isEmpty ? url : previewURL
    }

    /// Best full-resolution URL for lightbox inspection or download.
    public var fullResolutionURL: String {
        if !url.isEmpty { return url }
        if !remoteURL.isEmpty { return remoteURL }
        return previewURL
    }

    /// Best streamable/downloadable media URL for video, GIFV, or audio playback.
    public var playableURL: String {
        if !url.isEmpty { return url }
        return remoteURL
    }

    /// `true` when this attachment carries a playable video stream (`.video` or `.gifv`).
    public var isPlayableVideo: Bool {
        kind == .video || kind == .gifv
    }

    /// `true` when this attachment is an audio clip.
    public var isAudio: Bool {
        kind == .audio
    }

    /// Natural width-to-height ratio clamped to sensible presentation bounds.
    public var aspectRatio: Float {
        guard width > 0, height > 0 else { return 1.5 }
        return min(max(Float(width) / Float(height), 0.45), 3.0)
    }

    /// Resolution string (for example, `"1920×1080"`), or empty if unknown.
    public var resolutionLabel: String {
        guard width > 0, height > 0 else { return "" }
        return "\(width)×\(height)"
    }

    /// Formatted playback duration (`"0:14"`, `"1:08"`), or empty if unknown.
    public var formattedDuration: String {
        guard duration > 0.25 else { return "" }
        let total = Int(duration.rounded())
        let h = total / 3600
        let m = (total / 60) % 60
        let s = total % 60
        let ss = s < 10 ? "0\(s)" : "\(s)"
        if h > 0 {
            let mm = m < 10 ? "0\(m)" : "\(m)"
            return "\(h):\(mm):\(ss)"
        }
        return "\(m):\(ss)"
    }

    /// Safe suggested download filename derived directly from ``fullResolutionURL`` without Foundation.
    public var suggestedFilename: String {
        let urlStr = fullResolutionURL
        let src = urlStr.utf8Span.span
        var end = src.count
        for i in 0..<src.count where src[i] == 0x3F || src[i] == 0x23 {
            end = i
            break
        }
        var dot = -1
        var slash = -1
        var idx = end &- 1
        while idx >= 0 {
            let b = src[idx]
            if b == 0x2F { slash = idx; break }
            if b == 0x2E && dot < 0 { dot = idx }
            idx &-= 1
        }
        var ext = ""
        if dot > slash && dot &+ 1 < end && (end &- dot) <= 6 {
            ext = stringFromSpan(src.extracting((dot &+ 1)..<end))
        }
        if ext.isEmpty {
            ext = switch kind {
            case .image: "jpg"
            case .gifv, .video: "mp4"
            case .audio: "mp3"
            case .unknown: "bin"
            }
        }
        return "Masthain-\(id).\(ext)"
    }

    public init(
        id: String,
        kind: MediaKind = .image,
        url: String = "",
        previewURL: String = "",
        remoteURL: String = "",
        altText: String = "",
        blurHash: SmallUTF8<48> = SmallUTF8<48>(),
        width: Int = 1200,
        height: Int = 800,
        duration: Double = 0,
        focusX: Float = 0,
        focusY: Float = 0
    ) {
        self.id = id
        self.kind = kind
        self.url = url
        self.previewURL = previewURL
        self.remoteURL = remoteURL
        self.altText = altText
        self.blurHash = blurHash
        self.width = width
        self.height = height
        self.duration = duration
        self.focusX = focusX
        self.focusY = focusY
    }
}

/// A single option within a ``MastodonPoll``.
public struct PollOption: Equatable, Hashable, Sendable {
    public let title: String
    public var votesCount: Int

    public init(title: String, votesCount: Int) {
        self.title = title
        self.votesCount = votesCount
    }
}

/// An interactive Mastodon poll attached to a status.
public struct MastodonPoll: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let multiple: Bool
    public let expired: Bool
    public var voted: Bool
    public var ownVotes: [Int]
    public var votesCount: Int
    public var options: [PollOption]
    public let expiresLabel: String

    public init(
        id: String,
        multiple: Bool = false,
        expired: Bool = false,
        voted: Bool = false,
        ownVotes: [Int] = [],
        votesCount: Int = 0,
        options: [PollOption],
        expiresLabel: String = ""
    ) {
        self.id = id
        self.multiple = multiple
        self.expired = expired
        self.voted = voted
        self.ownVotes = ownVotes
        self.votesCount = votesCount
        self.options = options
        self.expiresLabel = expiresLabel
    }
}

/// An OpenGraph preview card embedded in a status or trending links feed.
public struct MastodonCard: Equatable, Hashable, Sendable {
    public let url: String
    public let title: String
    public let description: String
    public let providerName: String
    public let imageURL: String
    public let blurHash: SmallUTF8<48>

    public init(
        url: String,
        title: String,
        description: String = "",
        providerName: String = "",
        imageURL: String = "",
        blurHash: SmallUTF8<48> = SmallUTF8<48>()
    ) {
        self.url = url
        self.title = title
        self.description = description
        self.providerName = providerName
        self.imageURL = imageURL
        self.blurHash = blurHash
    }
}

// MARK: - MastodonStatus

/// A Mastodon post (status), optionally representing a boosted post via ``rebloggedBy``.
public struct MastodonStatus: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let url: String
    public let createdAt: SmallUTF8<32>
    public let relativeTime: String
    public var account: MastodonAccount
    public let rebloggedBy: MastodonAccount?
    public let contentHTML: String
    public let spoilerText: String
    public let visibility: StatusVisibility
    public var sensitive: Bool
    public let inReplyToId: String?
    public var repliesCount: Int
    public var reblogsCount: Int
    public var favouritesCount: Int
    public var reblogged: Bool
    public var favourited: Bool
    public var bookmarked: Bool
    public let attachments: [MastodonAttachment]
    public var poll: MastodonPoll?
    public let card: MastodonCard?
    public let tags: [String]
    public let instanceDomain: String
    public var language: SmallUTF8<8>

    /// `true` when this post has a non-empty content warning / spoiler text.
    public var hasSpoiler: Bool { !spoilerText.isEmpty }

    /// Full formatted UTC timestamp for thread detail inspection.
    public var formattedFullTimestamp: String {
        RelativeTime.formatFull(iso8601: createdAt.span)
    }

    public init(
        id: String,
        url: String = "",
        createdAt: SmallUTF8<32> = SmallUTF8<32>(),
        relativeTime: String = "",
        account: MastodonAccount,
        rebloggedBy: MastodonAccount? = nil,
        contentHTML: String,
        spoilerText: String = "",
        visibility: StatusVisibility = .public,
        sensitive: Bool = false,
        inReplyToId: String? = nil,
        repliesCount: Int = 0,
        reblogsCount: Int = 0,
        favouritesCount: Int = 0,
        reblogged: Bool = false,
        favourited: Bool = false,
        bookmarked: Bool = false,
        attachments: [MastodonAttachment] = [],
        poll: MastodonPoll? = nil,
        card: MastodonCard? = nil,
        tags: [String] = [],
        instanceDomain: String = "iosdev.space",
        language: SmallUTF8<8> = SmallUTF8<8>("en")
    ) {
        self.id = id
        self.url = url
        self.createdAt = createdAt
        self.relativeTime = relativeTime.isEmpty ? RelativeTime.format(iso8601: createdAt.span) : relativeTime
        self.account = account
        self.rebloggedBy = rebloggedBy
        self.contentHTML = contentHTML
        self.spoilerText = spoilerText
        self.visibility = visibility
        self.sensitive = sensitive
        self.inReplyToId = inReplyToId
        self.repliesCount = repliesCount
        self.reblogsCount = reblogsCount
        self.favouritesCount = favouritesCount
        self.reblogged = reblogged
        self.favourited = favourited
        self.bookmarked = bookmarked
        self.attachments = attachments
        self.poll = poll
        self.card = card
        self.tags = tags
        self.instanceDomain = instanceDomain
        self.language = language
    }
}

// MARK: - Context, Notifications, Explore, Search

/// Ancestor and descendant replies returned by `/api/v1/statuses/:id/context`.
public struct StatusContext: Equatable, Sendable {
    public let ancestors: [MastodonStatus]
    public let descendants: [MastodonStatus]

    public init(ancestors: [MastodonStatus] = [], descendants: [MastodonStatus] = []) {
        self.ancestors = ancestors
        self.descendants = descendants
    }
}

/// Notification event categories supported by Mastodon `/api/v1/notifications`.
public enum NotificationKind: UInt8, CaseIterable, Hashable, Sendable {
    case mention = 0
    case reblog = 1
    case favourite = 2
    case follow = 3
    case followRequest = 4
    case poll = 5

    /// Parses a Mastodon wire notification type directly from `Span<UInt8>`.
    public static func fromAPI(_ span: borrowing Span<UInt8>) -> NotificationKind {
        if spanEqualsASCII(span, "reblog") { return .reblog }
        if spanEqualsASCII(span, "favourite") { return .favourite }
        if spanEqualsASCII(span, "follow") { return .follow }
        if spanEqualsASCII(span, "follow_request") { return .followRequest }
        if spanEqualsASCII(span, "poll") { return .poll }
        return .mention
    }

    /// Verb phrase describing the notification action.
    public var verb: String {
        switch self {
        case .mention: "mentioned you"
        case .reblog: "boosted your post"
        case .favourite: "favourited your post"
        case .follow: "followed you"
        case .followRequest: "requested to follow you"
        case .poll: "poll has ended"
        }
    }
}

/// A Mastodon notification returned by `/api/v1/notifications`.
public struct MastodonNotification: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let kind: NotificationKind
    public let account: MastodonAccount
    public let status: MastodonStatus?
    public let relativeTime: String

    public init(
        id: String,
        kind: NotificationKind,
        account: MastodonAccount,
        status: MastodonStatus? = nil,
        relativeTime: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.account = account
        self.status = status
        self.relativeTime = relativeTime
    }
}

/// A trending hashtag returned by `/api/v1/trends/tags`.
public struct TrendingTag: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let url: String
    public let totalUses: Int
    public let totalAccounts: Int

    public init(name: String, url: String = "", totalUses: Int, totalAccounts: Int) {
        self.name = name
        self.url = url
        self.totalUses = totalUses
        self.totalAccounts = totalAccounts
    }
}

/// Combined live search results returned by `/api/v2/search`.
public struct SearchResults: Equatable, Sendable {
    public let accounts: [MastodonAccount]
    public let statuses: [MastodonStatus]
    public let hashtags: [TrendingTag]

    public var isEmpty: Bool {
        accounts.isEmpty && statuses.isEmpty && hashtags.isEmpty
    }

    public init(
        accounts: [MastodonAccount] = [],
        statuses: [MastodonStatus] = [],
        hashtags: [TrendingTag] = []
    ) {
        self.accounts = accounts
        self.statuses = statuses
        self.hashtags = hashtags
    }
}

// MARK: - Zero-Allocation ISO-8601 Relative Time Formatter

/// Parses UTC ISO-8601 timestamps (`YYYY-MM-DDTHH:MM:SSZ`) directly from `Span<UInt8>`
/// and formats human-friendly relative ages (`now`, `4m`, `2h`, `3d`) using POSIX `time(NULL)`.
public enum RelativeTime {
    @inline(always)
    private static func parseDigits(_ s: borrowing Span<UInt8>, _ offset: Int, _ len: Int) -> Int? {
        guard offset &+ len <= s.count else { return nil }
        var v = 0
        for i in 0..<len {
            let b = s[offset &+ i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            v = v &* 10 &+ Int(b &- 0x30)
        }
        return v
    }

    /// Converts a civil UTC date to days since 1970-01-01 (branchless Gregorian calendar algorithm).
    @inline(always)
    private static func daysFromCivil(year y0: Int, month m: Int, day d: Int) -> Int64 {
        let y = Int64(m <= 2 ? y0 &- 1 : y0)
        let era = (y >= 0 ? y : y &- 399) / 400
        let yoe = y &- era &* 400
        let doy = (153 &* Int64(m > 2 ? m &- 3 : m &+ 9) &+ 2) / 5 &+ Int64(d) &- 1
        let doe = yoe &* 365 &+ yoe / 4 &- yoe / 100 &+ doy
        return era &* 146097 &+ doe &- 719468
    }

    /// Formats an ISO-8601 UTC timestamp span relative to the current POSIX wall clock.
    public static func format(iso8601 span: borrowing Span<UInt8>) -> String {
        guard span.count >= 19,
              let year = parseDigits(span, 0, 4),
              let month = parseDigits(span, 5, 2),
              let day = parseDigits(span, 8, 2),
              let hour = parseDigits(span, 11, 2),
              let minute = parseDigits(span, 14, 2),
              let second = parseDigits(span, 17, 2)
        else {
            return ""
        }
        let days = daysFromCivil(year: year, month: month, day: day)
        let epoch = days &* 86400 &+ Int64(hour &* 3600 &+ minute &* 60 &+ second)
        let now = HTTPSClient.wallTimeSeconds()
        let delta = now &- epoch
        if delta < 45 { return "now" }
        if delta < 3600 { return "\(delta / 60)m" }
        if delta < 86400 { return "\(delta / 3600)h" }
        if delta < 86400 * 30 { return "\(delta / 86400)d" }
        return "\(delta / (86400 * 30))mo"
    }

    private static func monthName(_ m: Int) -> String {
        switch m {
        case 1: "Jan"
        case 2: "Feb"
        case 3: "Mar"
        case 4: "Apr"
        case 5: "May"
        case 6: "Jun"
        case 7: "Jul"
        case 8: "Aug"
        case 9: "Sep"
        case 10: "Oct"
        case 11: "Nov"
        case 12: "Dec"
        default: ""
        }
    }

    /// Formats an ISO-8601 date as `"Joined Mar 2024"`.
    public static func formatMonthYear(iso8601 span: borrowing Span<UInt8>) -> String {
        guard span.count >= 7,
              let year = parseDigits(span, 0, 4),
              let month = parseDigits(span, 5, 2),
              month >= 1 && month <= 12
        else { return "" }
        return "Joined \(monthName(month)) \(year)"
    }

    /// Formats an ISO-8601 UTC timestamp as `"Dec 29, 2026 · 14:32 UTC"`.
    public static func formatFull(iso8601 span: borrowing Span<UInt8>) -> String {
        guard span.count >= 16,
              let year = parseDigits(span, 0, 4),
              let month = parseDigits(span, 5, 2),
              let day = parseDigits(span, 8, 2),
              let hour = parseDigits(span, 11, 2),
              let minute = parseDigits(span, 14, 2),
              month >= 1 && month <= 12
        else { return "" }
        let hh = hour < 10 ? "0\(hour)" : "\(hour)"
        let mm = minute < 10 ? "0\(minute)" : "\(minute)"
        return "\(monthName(month)) \(day), \(year) · \(hh):\(mm) UTC"
    }
}

// MARK: - Display, Media & Theme Preferences

/// How Masthain handles sensitive and general media attachments in feeds.
public enum MediaDisplayMode: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case hideSensitive = 0
    case alwaysShow = 1
    case hideAll = 2

    public var description: String {
        switch self {
        case .hideSensitive: "Hide Sensitive"
        case .alwaysShow: "Always Show"
        case .hideAll: "Hide All"
        }
    }
}

/// Visual spacing and media height density for timeline cards.
public enum StatusDisplayDensity: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case large = 0
    case medium = 1
    case compact = 2

    public var description: String {
        switch self {
        case .large: "Large"
        case .medium: "Medium"
        case .compact: "Compact"
        }
    }

    public var cardPadding: Float {
        switch self {
        case .large: 16
        case .medium: 14
        case .compact: 10
        }
    }

    public var singleMediaMaxHeight: Float {
        switch self {
        case .large: 440
        case .medium: 320
        case .compact: 200
        }
    }

    public var singleMediaMinHeight: Float {
        switch self {
        case .large: 180
        case .medium: 150
        case .compact: 110
        }
    }

    public var multiMediaHeight: Float {
        switch self {
        case .large: 210
        case .medium: 175
        case .compact: 125
        }
    }
}

/// Curated accent color themes applied live across Loom glass, links, and controls.
public enum MasthainThemePreset: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case indigo = 0
    case iceBlue = 1
    case emerald = 2
    case amber = 3
    case rose = 4
    case violet = 5
    case graphite = 6

    public var description: String {
        switch self {
        case .indigo: "Indigo"
        case .iceBlue: "Ice Blue"
        case .emerald: "Emerald"
        case .amber: "Amber"
        case .rose: "Rose"
        case .violet: "Violet"
        case .graphite: "Graphite"
        }
    }

    public var accentHex: UInt32 {
        switch self {
        case .indigo: 0x5E5CE6
        case .iceBlue: 0x0A84FF
        case .emerald: 0x28CD68
        case .amber: 0xFF9F0A
        case .rose: 0xFF375F
        case .violet: 0xAF52DE
        case .graphite: 0x636366
        }
    }
}

/// Segmented profile tabs matching Posts, Replies, and Media grid.
public enum ProfileTab: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case posts = 0
    case replies = 1
    case media = 2

    public var description: String {
        switch self {
        case .posts: "Posts"
        case .replies: "Replies"
        case .media: "Media"
        }
    }
}

/// Segmented filter tabs for the Notifications screen.
public enum NotificationFilter: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case all = 0
    case mentions = 1
    case reblogs = 2
    case favourites = 3
    case follows = 4

    public var description: String {
        switch self {
        case .all: "All"
        case .mentions: "Mentions"
        case .reblogs: "Boosts"
        case .favourites: "Favourites"
        case .follows: "Follows"
        }
    }

    public func matches(_ kind: NotificationKind) -> Bool {
        switch self {
        case .all: true
        case .mentions: kind == .mention
        case .reblogs: kind == .reblog
        case .favourites: kind == .favourite
        case .follows: kind == .follow || kind == .followRequest
        }
    }
}

/// Segmented tabs for the Explore discovery screen.
public enum ExploreTab: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case posts = 0
    case hashtags = 1
    case news = 2

    public var description: String {
        switch self {
        case .posts: "Trending Posts"
        case .hashtags: "Hashtags"
        case .news: "News"
        }
    }
}
