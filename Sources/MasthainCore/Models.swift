// What a Mastodon server tells: posts, people, and what belongs to them.

public import JSON
import Loom
import TLS

/// Who gets to see a post.
public enum StatusVisibility: String, CaseIterable, Hashable, Sendable {
    case `public`, unlisted, `private`, direct

    /// How it is called in the interface.
    public var label: String {
        switch self {
        case .public: "Public"
        case .unlisted: "Unlisted"
        case .private: "Followers Only"
        case .direct: "Mentioned Only"
        }
    }
}

/// The timelines there are.
public enum TimelineKind: Int, CaseIterable, Hashable, Sendable {
    case home, local, federated, trending, bookmarks

    /// Whether only somebody who is signed in has one.
    public var requiresAuth: Bool { self == .home || self == .bookmarks }
}

/// A server, and who is signed in there.
public struct SessionCredentials: Equatable, Hashable, Sendable {
    /// The name of the server, such as "mastodon.social".
    public let instance: String
    /// What proves who is asking. Empty for guests. It is only ever sent to ``instance``.
    public let accessToken: String

    public var isSignedIn: Bool { !accessToken.isEmpty }

    /// - Parameter instance: What somebody has typed. Only the name of the server is taken from it.
    public init(instance: String = "iosdev.space", accessToken: String = "") {
        self.instance = Self.normalizeInstance(instance)
        self.accessToken = accessToken
    }

    /// The name of a server in what somebody has typed: "https://Mastodon.Social/@me", "@me@mastodon.social" and "mastodon.social" are all the same one.
    public static func normalizeInstance(_ typed: String) -> String {
        var name = typed.lowercased().split { $0.isWhitespace }.joined()[...]
        for scheme in ["https://", "http://"] where name.hasPrefix(scheme) { name = name.dropFirst(scheme.count) }
        name = name.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        if let at = name.lastIndex(of: "@") { name = name[name.index(after: at)...] }
        return name.isEmpty ? "iosdev.space" : String(name)
    }
}

// MARK: - People

/// What somebody says about themselves, such as a web site.
public struct ProfileField: Equatable, Hashable, Sendable {
    public var name = "", value = ""
    /// Whether the site links back, and so belongs to them.
    public var isVerified = false
}

public struct MastodonAccount: Equatable, Hashable, Identifiable, Sendable {
    public private(set) var id = ""
    public var username = "", acct = "", displayName = "", noteHTML = "", url = "", avatarURL = "", headerURL = "", createdAt = ""
    public var followersCount = 0, followingCount = 0, statusesCount = 0
    public var isBot = false, isLocked = false
    public var fields: [ProfileField] = []

    public init(id: String, username: String = "", acct: String = "") { self.id = id; self.username = username; self.acct = acct }

    /// The name they gave themselves, or the one they have on their server.
    public var effectiveName: String { displayName.isEmpty ? username : displayName }
    /// "@name" for somebody on the same server, and "@name@server" for others.
    public var handle: String { "@\(acct)" }
    /// "Joined Mar 2024".
    public var formattedJoinedDate: String { RelativeTime.month(createdAt).map { "Joined \($0)" } ?? "" }
    /// A colour of their own, for as long as their picture isn't there.
    public var avatarColorHex: UInt32 {
        let colors: InlineArray<8, UInt32> = [0x5E5CE6, 0x0A84FF, 0x30D158, 0xFF9F0A, 0xFF375F, 0xBF5AF2, 0x64D2FF, 0xAC8E68]
        return colors[Int(acct.utf8.reduce(2166136261 as UInt32) { ($0 ^ UInt32($1)) &* 16777619 } & 7)]
    }

    /// `nil` if there is no account here.
    public init?(_ json: inout JSONReader) {
        var moving = ("", "")
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "username": json.read(&username)
            case "acct": json.read(&acct)
            case "display_name": json.read(&displayName)
            case "note": json.read(&noteHTML)
            case "url": json.read(&url)
            case "created_at": json.read(&createdAt)
            case "avatar": json.read(&moving.0)
            case "avatar_static": json.read(&avatarURL)
            case "header": json.read(&moving.1)
            case "header_static": json.read(&headerURL)
            case "followers_count": json.read(&followersCount)
            case "following_count": json.read(&followingCount)
            case "statuses_count": json.read(&statusesCount)
            case "bot": json.read(&isBot)
            case "locked": json.read(&isLocked)
            case "fields":
                fields = json.compactMap {
                    var f = ProfileField()
                    $0.object { key, json in
                        switch key {
                        case "name": json.read(&f.name)
                        case "value": json.read(&f.value)
                        case "verified_at": f.isVerified = json.string() != nil
                        default: break
                        }
                    }
                    f.value = HTMLToRichText.convert(f.value).string
                    return f.name.isEmpty ? nil : f
                }
            default: break
            }
        }
        if id.isEmpty { return nil }
        if acct.isEmpty { acct = username }
        if avatarURL.isEmpty { avatarURL = moving.0 }
        if headerURL.isEmpty { headerURL = moving.1 }
    }
}

/// How somebody who is signed in and another one stand to each other.
public struct AccountRelationship: Equatable, Hashable, Sendable {
    public private(set) var id = ""
    public var following = false, followedBy = false, muting = false, blocking = false, requested = false

    public init(id: String) { self.id = id }
    public init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "following": json.read(&following)
            case "followed_by": json.read(&followedBy)
            case "muting": json.read(&muting)
            case "blocking": json.read(&blocking)
            case "requested": json.read(&requested)
            default: break
            }
        }
        if id.isEmpty { return nil }
    }
}

// MARK: - What is in a post

public enum MediaKind: String, Hashable, Sendable {
    case image, gifv, video, audio, unknown
}

/// A picture, a film or a sound.
public struct MastodonAttachment: Equatable, Hashable, Identifiable, Sendable {
    public private(set) var id = ""
    public var kind = MediaKind.image, url = "", previewURL = "", remoteURL = "", altText = "", blurHash = ""
    /// 0 if the server doesn't say.
    public var width = 0, height = 0, duration = 0.0

    public init(id: String) { self.id = id }
    public init?(_ json: inout JSONReader) {
        var small = (0, 0)
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "type": kind = MediaKind(rawValue: json.string() ?? "") ?? .unknown
            case "url": json.read(&url)
            case "preview_url": json.read(&previewURL)
            case "remote_url": json.read(&remoteURL)
            case "description": json.read(&altText)
            case "blurhash": json.read(&blurHash)
            case "meta":
                json.object { key, json in
                    let isSmall = key == "small"
                    if key == "duration" { json.read(&duration) }
                    guard isSmall || key == "original" else { return }
                    json.object { key, json in
                        switch key {
                        case "width": if isSmall { json.read(&small.0) } else { json.read(&width) }
                        case "height": if isSmall { json.read(&small.1) } else { json.read(&height) }
                        case "duration": json.read(&duration)
                        default: break
                        }
                    }
                }
            default: break
            }
        }
        if id.isEmpty { return nil }
        if width <= 0 || height <= 0 { (width, height) = small }
    }

    /// The still picture for a timeline. Empty if a film has none.
    public var displayImageURL: String { !previewURL.isEmpty ? previewURL : kind == .image ? url : "" }
    /// The file itself.
    public var fullResolutionURL: String { !url.isEmpty ? url : !remoteURL.isEmpty ? remoteURL : previewURL }
    public var isPlayableVideo: Bool { kind == .video || kind == .gifv }
    public var isAudio: Bool { kind == .audio }
    /// Its width by its height, but nothing that would be only a stripe.
    public var aspectRatio: Float { width > 0 && height > 0 ? min(max(Float(width) / Float(height), 0.45), 3) : 1.5 }
    public var resolutionLabel: String { width > 0 && height > 0 ? "\(width)×\(height)" : "" }
    /// "0:14", or nothing if it isn't known.
    public var formattedDuration: String { duration > 0.25 ? RelativeTime.clock(duration) : "" }
    /// A name for it on the disk.
    public var suggestedFilename: String {
        let path = fullResolutionURL.prefix { $0 != "?" && $0 != "#" }, name = path[(path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex)...]
        var ending = name.lastIndex(of: ".").map { String(name[name.index(after: $0)...]) } ?? ""
        if ending.isEmpty || ending.utf8.count > 5 { ending = switch kind { case .image: "jpg"; case .gifv, .video: "mp4"; case .audio: "mp3"; case .unknown: "bin" } }
        return "Masthain-\(id).\(ending)"
    }
}

public struct PollOption: Equatable, Hashable, Sendable {
    public var title = "", votesCount = 0
}

public struct MastodonPoll: Equatable, Hashable, Identifiable, Sendable {
    public private(set) var id = ""
    public var multiple = false, expired = false, voted = false, ownVotes: [Int] = [], votesCount = 0, options: [PollOption] = []

    public init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "multiple": json.read(&multiple)
            case "expired": json.read(&expired)
            case "voted": json.read(&voted)
            case "votes_count": json.read(&votesCount)
            case "own_votes": ownVotes = json.compactMap { $0.integer() }
            case "options":
                options = json.compactMap {
                    var o = PollOption()
                    return $0.object { key, json in
                        switch key {
                        case "title": json.read(&o.title)
                        case "votes_count": json.read(&o.votesCount)
                        default: break
                        }
                    } ? o : nil
                }
            default: break
            }
        }
        if id.isEmpty || options.isEmpty { return nil }
    }
}

/// What a link leads to.
public struct MastodonCard: Equatable, Hashable, Sendable {
    public var url = "", title = "", description = "", providerName = "", imageURL = "", blurHash = ""

    public init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "url": json.read(&url)
            case "title": json.read(&title)
            case "description": json.read(&description)
            case "provider_name": json.read(&providerName)
            case "image": json.read(&imageURL)
            case "blurhash": json.read(&blurHash)
            default: break
            }
        }
        if title.isEmpty { return nil }
    }
}

// MARK: - Posts

public struct MastodonStatus: Equatable, Hashable, Identifiable, Sendable {
    public private(set) var id = ""
    public var account: MastodonAccount
    /// Who passed it on, if this is somebody else's post in their timeline.
    public var rebloggedBy: MastodonAccount?
    public var url = "", createdAt = "", contentHTML = "", spoilerText = "", language = ""
    public var visibility = StatusVisibility.public, sensitive = false, inReplyToId: String?
    public var repliesCount = 0, reblogsCount = 0, favouritesCount = 0
    public var reblogged = false, favourited = false, bookmarked = false
    public var attachments: [MastodonAttachment] = [], poll: MastodonPoll?, card: MastodonCard?
    /// The names of those it speaks to, as in ``MastodonAccount/acct``.
    public var mentions: [String] = []

    public init(id: String, account: MastodonAccount) { self.id = id; self.account = account }

    public init?(_ json: inout JSONReader) { self.init(&json, isInner: false) }
    private init?(_ json: inout JSONReader, isInner: Bool) {
        var author: MastodonAccount?, inner: MastodonStatus?
        account = MastodonAccount(id: "")
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "account": author = MastodonAccount(&json)
            case "url": json.read(&url)
            case "created_at": json.read(&createdAt)
            case "content": json.read(&contentHTML)
            case "spoiler_text": json.read(&spoilerText)
            case "language": json.read(&language)
            case "visibility": visibility = StatusVisibility(rawValue: json.string() ?? "") ?? .private
            case "sensitive": json.read(&sensitive)
            case "in_reply_to_id": inReplyToId = json.string()
            case "replies_count": json.read(&repliesCount)
            case "reblogs_count": json.read(&reblogsCount)
            case "favourites_count": json.read(&favouritesCount)
            case "reblogged": json.read(&reblogged)
            case "favourited": json.read(&favourited)
            case "bookmarked": json.read(&bookmarked)
            case "media_attachments": attachments = json.compactMap { MastodonAttachment(&$0) }
            case "poll": poll = MastodonPoll(&json)
            case "card": card = MastodonCard(&json)
            case "mentions": mentions = json.compactMap { var name = ""; $0.object { key, json in if key == "acct" { json.read(&name) } }; return name.isEmpty ? nil : name }
            // Nobody can pass on what is passed on already.
            case "reblog": if !isInner { inner = MastodonStatus(&json, isInner: true) }
            default: break
            }
        }
        guard !id.isEmpty, let author else { return nil }
        if let inner { self = inner; rebloggedBy = author } else { account = author }
        // What needs a warning is not shown without one.
        if !spoilerText.isEmpty { sensitive = true }
    }

    /// Puts a mark on it or takes one away, and counts that.
    public mutating func set(_ mark: StatusMark, _ isOn: Bool) {
        let step = isOn ? 1 : -1
        switch mark {
        case .favourite: if favourited != isOn { favourited = isOn; favouritesCount = max(0, favouritesCount + step) }
        case .reblog: if reblogged != isOn { reblogged = isOn; reblogsCount = max(0, reblogsCount + step) }
        case .bookmark: bookmarked = isOn
        }
    }
    public func has(_ mark: StatusMark) -> Bool {
        switch mark { case .favourite: favourited; case .reblog: reblogged; case .bookmark: bookmarked }
    }
    /// Takes over what has changed on the server, and keeps where it was seen.
    public mutating func update(from new: MastodonStatus) {
        let booster = rebloggedBy
        if new.id == id { self = new; rebloggedBy = booster }
    }

    public var hasSpoiler: Bool { !spoilerText.isEmpty }
    /// "4m", "2h" or "3d", as of now.
    public var relativeTime: String { RelativeTime.format(createdAt) }
    /// When it was posted, in seconds since the beginning of 1970.
    public var seconds: Double? { RelativeTime.seconds(createdAt).map { Double($0) } }
}

/// What somebody can do with a post of others.
public enum StatusMark: String, Sendable { case favourite, reblog, bookmark }

/// What a post answers, and what answers it.
public struct StatusContext: Equatable, Sendable {
    public var ancestors: [MastodonStatus] = [], descendants: [MastodonStatus] = []

    public init() {}
    public init(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "ancestors": ancestors = json.compactMap { MastodonStatus(&$0) }
            case "descendants": descendants = json.compactMap { MastodonStatus(&$0) }
            default: break
            }
        }
    }
}

public enum NotificationKind: String, CaseIterable, Hashable, Sendable {
    case mention, reblog, favourite, follow, poll, status, update, quote
    case followRequest = "follow_request"

    /// What follows the name of who did it.
    public var verb: String {
        switch self {
        case .mention: "mentioned you"
        case .reblog: "boosted your post"
        case .favourite: "favourited your post"
        case .follow: "followed you"
        case .followRequest: "requested to follow you"
        case .poll: "ran a poll that has ended"
        case .status: "posted"
        case .update: "edited a post"
        case .quote: "quoted your post"
        }
    }
}

public struct MastodonNotification: Equatable, Hashable, Identifiable, Sendable {
    public private(set) var id = ""
    public var kind: NotificationKind, account: MastodonAccount, status: MastodonStatus?, createdAt = ""
    public var relativeTime: String { RelativeTime.format(createdAt) }

    /// `nil` also for kinds that this app knows nothing about, such as those for moderators.
    public init?(_ json: inout JSONReader) {
        var type: NotificationKind?, who: MastodonAccount?
        kind = .mention; account = MastodonAccount(id: "")
        json.object { key, json in
            switch key {
            case "id": json.read(&id)
            case "type": type = json.string().flatMap(NotificationKind.init)
            case "created_at": json.read(&createdAt)
            case "account": who = MastodonAccount(&json)
            case "status": status = MastodonStatus(&json)
            default: break
            }
        }
        guard !id.isEmpty, let type, let who else { return nil }
        kind = type; account = who
    }
}

/// A hashtag that many use now.
public struct TrendingTag: Equatable, Hashable, Identifiable, Sendable {
    public var id: String { name }
    public var name = "", url = "", totalUses = 0, totalAccounts = 0

    public init(name: String, totalUses: Int = 0, totalAccounts: Int = 0) { self.name = name; self.totalUses = totalUses; self.totalAccounts = totalAccounts }
    public init?(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "name": json.read(&name)
            case "url": json.read(&url)
            case "history":
                json.array {
                    $0.object { key, json in
                        switch key {
                        case "uses": totalUses &+= json.integer() ?? 0
                        case "accounts": totalAccounts &+= json.integer() ?? 0
                        default: break
                        }
                    }
                }
            default: break
            }
        }
        if name.isEmpty { return nil }
    }
}

public struct SearchResults: Equatable, Sendable {
    public var accounts: [MastodonAccount] = [], statuses: [MastodonStatus] = [], hashtags: [TrendingTag] = []
    public var isEmpty: Bool { accounts.isEmpty && statuses.isEmpty && hashtags.isEmpty }

    public init() {}
    public init(_ json: inout JSONReader) {
        json.object { key, json in
            switch key {
            case "accounts": accounts = json.compactMap { MastodonAccount(&$0) }
            case "statuses": statuses = json.compactMap { MastodonStatus(&$0) }
            case "hashtags": hashtags = json.compactMap { TrendingTag(&$0) }
            default: break
            }
        }
    }
}

// MARK: - Writing

/// A post that isn't one yet.
public struct PostDraft: Equatable, Sendable {
    public var text = "", spoilerText = "", visibility = StatusVisibility.public, isSensitive = false
    public var replyTo: MastodonStatus?
    /// Fewer than two are no poll.
    public var pollOptions: [String] = [], pollSeconds = 86_400, isPollMultiple = false
    /// Is sent along, so that a server that got it twice posts it once.
    public private(set) var key = String(UInt64.random(in: 0...UInt64.max), radix: 36)

    public init(text: String = "") { self.text = text }
    /// An answer, which begins with the names of all who have a part in it.
    public static func answer(to status: MastodonStatus, from me: MastodonAccount? = nil) -> PostDraft {
        var d = PostDraft(), names: [String] = []
        for name in [status.account.acct] + status.mentions where name != me?.acct && !names.contains(name) { names.append(name) }
        d.replyTo = status
        d.text = names.map { "@\($0) " }.joined()
        // Who answers something that only a few can see doesn't mean to tell everybody.
        d.visibility = status.visibility
        d.spoilerText = status.spoilerText
        return d
    }

    /// How long the server finds it: a link counts as 23, whatever its length, and of a name in the Fediverse only what is before the server.
    public var length: Int {
        (text + spoilerText).split(omittingEmptySubsequences: false) { $0.isWhitespace }.reduce((text + spoilerText).filter { $0.isWhitespace }.count) { n, word in
            if word.hasPrefix("https://") || word.hasPrefix("http://") { return n + 23 }
            if word.hasPrefix("@"), let server = word.dropFirst().firstIndex(of: "@") { return n + word[..<server].count }
            return n + word.count
        }
    }
    /// As the server wants it.
    public var json: [UInt8] {
        var json = JSONWriter()
        json.object {
            $0.field("status", text)
            $0.field("visibility", visibility.rawValue)
            if isSensitive { $0.field("sensitive", true) }
            if !spoilerText.isEmpty { $0.field("spoiler_text", spoilerText) }
            $0.field("in_reply_to_id", replyTo?.id)
            let options = pollOptions.filter { !$0.isEmpty }
            if options.count >= 2 {
                $0.field("poll") {
                    $0.object {
                        $0.field("options", options)
                        $0.field("expires_in", max(pollSeconds, 300))
                        $0.field("multiple", isPollMultiple)
                    }
                }
            }
        }
        return json.bytes
    }
}

// MARK: - Times

/// Makes "4m" and "Dec 29, 2026" of times such as "2026-12-29T14:32:00Z".
public enum RelativeTime {
    private static func numbers(_ time: String) -> InlineArray<6, Int>? {
        let bytes = time.utf8Span.span
        guard bytes.count >= 19 else { return nil }
        var all = InlineArray<6, Int>(repeating: 0)
        let starts: InlineArray<6, Int> = [0, 5, 8, 11, 14, 17]
        for k in 0..<6 {
            for i in starts[k]..<starts[k] &+ (k == 0 ? 4 : 2) {
                guard bytes[i] &- 0x30 < 10 else { return nil }
                all[k] = all[k] &* 10 &+ Int(bytes[i] &- 0x30)
            }
        }
        return 1...12 ~= all[1] ? all : nil
    }
    /// The days since 1970, by counting years from March, so that a leap day is the last one.
    private static func days(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month < 3 ? year - 1 : year, m = (month + 9) % 12
        return 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 719_469
    }
    private static func name(_ month: Int) -> String {
        let names: InlineArray<12, String> = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return names[month - 1]
    }

    /// How long ago a time is: "now", "4m", "2h", "3d", or the day if that is over a month ago.
    public static func format(_ time: String, now: Int? = nil) -> String {
        guard let t = numbers(time) else { return "" }
        let ago = (now ?? Int(HTTPSClient.wallTimeSeconds())) - seconds(t)
        return switch ago {
        case ..<45: "now"
        case ..<3600: "\(max(ago / 60, 1))m"
        case ..<86_400: "\(ago / 3600)h"
        case ..<(30 * 86_400): "\(ago / 86_400)d"
        default: "\(name(t[1])) \(t[2])" + (ago < 300 * 86_400 ? "" : ", \(t[0])")
        }
    }
    static func month(_ time: String) -> String? { numbers(time).map { "\(name($0[1])) \($0[0])" } }
    private static func seconds(_ t: InlineArray<6, Int>) -> Int { days(t[0], t[1], t[2]) * 86_400 + t[3] * 3600 + t[4] * 60 + t[5] }
    static func seconds(_ time: String) -> Int? { numbers(time).map { seconds($0) } }

    /// "0:14" or "1:02:03".
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1e9 else { return "0:00" }
        let s = Int(seconds.rounded())
        return s < 3600 ? "\(s / 60):\(two(s % 60))" : "\(s / 3600):\(two(s / 60 % 60)):\(two(s % 60))"
    }
    private static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}
// MARK: - Display, Media & Theme Preferences

/// Which pictures and films are seen at once.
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

/// How much room a post has.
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

/// The colours that the interface can have.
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

/// What is seen of somebody.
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

/// Which notifications are seen.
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

/// What there is to find.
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
