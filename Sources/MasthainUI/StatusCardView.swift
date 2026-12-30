// A post, and what is in it.

import LocaleKit
import Loom
import LoomMedia
import LoomSystem
import LoomViews
import MasthainCore
import VectorSymbols

/// Somebody's picture, or their first letter for as long as it isn't there.
struct AvatarView: View {
    let account: MastodonAccount
    let store: MasthainStore
    let size: Float
    var borderColor: Color? = nil

    var body: some View {
        let asset = store.media.photo(account.avatarURL)?.photo
        ZStack {
            if let asset {
                MovingImage(asset, label: account.effectiveName, fills: true)
                    .frame(width: size, height: size)
                    .cornerRadius(size / 2)
            } else {
                Circle()
                    .fill(Color(account.avatarColorHex))
                    .frame(width: size, height: size)
                Text(String(account.effectiveName.prefix(1)))
                    .font(size >= 52 ? .heading : .caption)
                    .fontWeight(700)
                    .foregroundStyle(Color.white)
            }
            if let borderColor {
                Circle()
                    .stroke(borderColor, lineWidth: 2.5)
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// A post, with everything that can be done with it.
struct StatusCardView: View {
    let status: MastodonStatus, store: MasthainStore, isDetailView: Bool

    init(status: MastodonStatus, store: MasthainStore, isDetailView: Bool = false) { self.status = store.latest(status); self.store = store; self.isDetailView = isDetailView }

    @Environment({ $0.colorScheme }) private var colorScheme
    @Environment({ $0.isNarrow }) private var isNarrow

    var body: AnyView {
        let decision = store.filter.decide(status)
        if case .warn(let title) = decision, !store.isOpen(.filtered, status) {
            return AnyView(HStack(spacing: 10) {
                Image(.eyeOff).symbolStyle(.symbol(14)).foregroundStyle(Color(0x8E8E93))
                Text("Filtered: \(title)").font(.caption).secondary()
                Spacer()
                Button("Show") { store.toggle(.filtered, status) }
                    .buttonStyle(.borderless)
            }
            .padding(12)
            .glass(radius: 12))
        } else if isNarrow && !isDetailView {
            return AnyView(cardContent
                .swipeActions {
                    Button("Reply", symbol: .chat) { store.reply(to: status) }
                        .titles(false)
                        .buttonStyle(.prominent)
                    Button("Boost", symbol: .sync) { store.toggle(.reblog, status) }
                        .titles(false)
                    Button("Favourite", symbol: status.favourited ? .heartFilled : .heart) {
                        store.toggle(.favourite, status)
                    }
                    .titles(false)
                })
        } else {
            return AnyView(cardContent)
        }
    }

    private var cardContent: AnyView {
        let isDark = colorScheme == .dark
        let rich = HTMLToRichText.convert(status.contentHTML, isDark: isDark)
        let cwOpen = !status.hasSpoiler || store.isOpen(.text, status)
        let pad = isDetailView ? Float(18) : store.displayDensity.cardPadding
        let avatarSize: Float = isDetailView ? 46 : (store.displayDensity == .compact ? 34 : 40)

        return AnyView(VStack(alignment: .leading, spacing: store.displayDensity == .compact ? 7 : 10) {
            boostOrReplyBanner(avatarSize: avatarSize)

            HStack(alignment: .top, spacing: 12) {
                Button(status.account.effectiveName, action: { store.openAccount(status.account) }) { AvatarView(account: status.account, store: store, size: avatarSize) }
                    .buttonStyle(.bare)

                VStack(alignment: .leading, spacing: 6) {
                    authorHeaderRow
                    if status.hasSpoiler {
                        spoilerBanner(isDark: isDark, cwOpen: cwOpen)
                    }
                    if cwOpen {
                        postBodySection(rich: rich)
                    }
                    if isDetailView {
                        detailMetadataSection
                    }
                    actionBarSection(plainText: rich.string)
                }
            }
        }
        .padding(pad)
        .glass(radius: 14)
        .contextMenu {
            statusMenuItems(plainText: rich.string)
        })
    }

    private func boostOrReplyBanner(avatarSize: Float) -> AnyView {
        if let booster = status.rebloggedBy {
            return AnyView(Button(action: { store.openAccount(booster) }) {
                HStack(spacing: 6) {
                    Image(.sync).symbolStyle(.symbol(12)).foregroundStyle(Color(0x30D158))
                    Text("\(booster.effectiveName) boosted")
                        .font(.caption)
                        .fontWeight(550)
                        .secondary()
                }
            }
            .buttonStyle(.bare)
            .padding(.leading, avatarSize + 12))
        } else if !isDetailView && status.inReplyToId != nil {
            return AnyView(Button(action: { store.openThread(status) }) {
                HStack(spacing: 5) {
                    Image(.chat).symbolStyle(.symbol(11)).foregroundStyle(store.accentColor)
                    Text("Part of a thread")
                        .font(.caption)
                        .secondary()
                }
            }
            .buttonStyle(.bare)
            .padding(.leading, avatarSize + 12))
        }
        return AnyView(EmptyView())
    }

    private var authorHeaderRow: AnyView {
        AnyView(HStack(alignment: .center, spacing: 6) {
            Button(action: { store.openAccount(status.account) }) {
                HStack(spacing: 5) {
                    Text(status.account.effectiveName)
                        .font(isDetailView ? .heading : .body)
                        .fontWeight(650)
                        .lineLimit(1)
                    if status.account.isBot {
                        Text("BOT")
                            .font(.caption)
                            .fontWeight(700)
                            .foregroundStyle(store.accentColor)
                    }
                }
            }
            .buttonStyle(.bare)

            Text(status.account.handle)
                .font(.caption)
                .secondary()
                .lineLimit(1)

            Spacer()

            if let visSymbol = visibilitySymbol(status.visibility) {
                Image(visSymbol)
                    .symbolStyle(.symbol(11))
                    .foregroundStyle(Color(0x8E8E93))
                    .help(status.visibility.label)
            }

            if !status.relativeTime.isEmpty {
                Text(status.relativeTime)
                    .font(.caption)
                    .secondary()
                    .monospacedDigit()
            }
        })
    }

    private func spoilerBanner(isDark: Bool, cwOpen: Bool) -> AnyView {
        AnyView(HStack(spacing: 8) {
            Image(.warning)
                .symbolStyle(.symbol(13))
                .foregroundStyle(Color(0xFF9F0A))
            Text(status.spoilerText)
                .font(.caption)
                .fontWeight(600)
            Spacer()
            Button(cwOpen ? "Hide" : "Show Post") {
                store.toggle(.text, status)
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .background(isDark ? Color(0x2C2416) : Color(0xFEF6E7), radius: 10))
    }

    private func postBodySection(rich: RichText) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 8) {
            if !rich.string.isEmpty {
                Text(rich)
                    .font(isDetailView ? TextLook(16) : .body)
                    .textSelection()
                    .onOpenLink { store.openLink($0) }
            }
            if !status.attachments.isEmpty {
                SmartMediaGalleryView(status: status, store: store)
            }
            if let poll = status.poll {
                PollCardView(status: status, poll: poll, store: store)
            }
            if let card = status.card, status.attachments.isEmpty {
                LinkPreviewCardView(card: card, store: store)
            }
        })
    }

    private var detailMetadataSection: AnyView {
        AnyView(VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let t = status.seconds {
                    Text(Zone.current.moment(at: t), format: .medium.time(.short))
                        .font(.caption)
                        .secondary()
                }
                Text("· \(status.visibility.label)")
                    .font(.caption)
                    .secondary()
                if !status.language.isEmpty {
                    Text("· \(status.language)")
                        .font(.caption)
                        .secondary()
                }
            }
            .padding(.top, 4)

            Divider()

            HStack(spacing: 18) {
                metricChip(count: status.repliesCount, label: status.repliesCount == 1 ? "Reply" : "Replies")
                metricChip(count: status.reblogsCount, label: status.reblogsCount == 1 ? "Boost" : "Boosts")
                metricChip(count: status.favouritesCount, label: status.favouritesCount == 1 ? "Favourite" : "Favourites")
                Spacer()
            }

            Divider()
        })
    }

    private func actionBarSection(plainText: String) -> AnyView {
        AnyView(HStack(spacing: 20) {
            actionButton(
                symbol: .chat,
                count: status.repliesCount,
                active: false,
                activeColor: Color(0x0A84FF),
                helpText: "Reply"
            ) {
                store.reply(to: status)
            }

            actionButton(
                symbol: .sync,
                count: status.reblogsCount,
                active: status.reblogged,
                activeColor: Color(0x30D158),
                helpText: status.reblogged ? "Undo Boost" : "Boost"
            ) {
                store.toggle(.reblog, status)
            }
            .reaction(.bounce, on: status.reblogged)

            actionButton(
                symbol: status.favourited ? .heartFilled : .heart,
                count: status.favouritesCount,
                active: status.favourited,
                activeColor: Color(0xFF9F0A),
                helpText: status.favourited ? "Remove Favourite" : "Favourite"
            ) {
                store.toggle(.favourite, status)
            }
            .reaction(.bounce, on: status.favourited)

            Button(status.bookmarked ? "Remove Bookmark" : "Bookmark", action: { store.toggle(.bookmark, status) }) {
                Image(.bookmark)
                    .symbolStyle(.symbol(14).color(status.bookmarked ? store.accentColor : nil))
            }
            .buttonStyle(.bare)
            .help(status.bookmarked ? "Remove Bookmark" : "Bookmark")
            .reaction(.bounce, on: status.bookmarked)

            Spacer()

            if !isDetailView {
                Button("Thread") { store.openThread(status) }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(Color(0x8E8E93))
            }

            Menu("More", symbol: .more) {
                statusMenuItems(plainText: plainText)
            }
            .buttonStyle(.borderless)
            .symbolStyle(.symbol(14).color(Color(0x8E8E93)))
        }
        .padding(.top, 2))
    }

    private func statusMenuItems(plainText: String) -> AnyView {
        AnyView(Group {
            if !isDetailView {
                Button("Open Thread", symbol: .chat) { store.openThread(status) }
            }
            Button("View \(status.account.effectiveName)", symbol: .person) {
                store.openAccount(status.account)
            }
            Button("Quote Post", symbol: .compose) { store.share(status.url) }
            Divider()
            if !status.url.isEmpty {
                Button("Copy Link", symbol: .link) {
                    store.copy(status.url, "Copied post link")
                }
                Button("Open in Browser", symbol: .arrowOut) {
                    store.openInBrowser(status.url)
                }
            }
            if !plainText.isEmpty {
                Button("Copy Text", symbol: .copy) {
                    store.copy(plainText, "Copied post text")
                }
            }
            Divider()
            Button(status.bookmarked ? "Remove Bookmark" : "Bookmark", symbol: .bookmark) {
                store.toggle(.bookmark, status)
            }
            Button("Filter Posts from \(status.account.handle)", symbol: .filter) {
                store.filter.add(.account(status.account.acct), .warn)
            }
        })
    }

    private func visibilitySymbol(_ visibility: StatusVisibility) -> Symbol? {
        switch visibility {
        case .public: nil
        case .unlisted: .unlock
        case .private: .lock
        case .direct: .mail
        }
    }

    private func metricChip(count: Int, label: String) -> some View {
        HStack(spacing: 4) {
            Text("\(count)")
                .rolling()
                .font(.body)
                .fontWeight(650)
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .secondary()
        }
    }

    private func actionButton(
        symbol: Symbol,
        count: Int,
        active: Bool,
        activeColor: Color,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(helpText, action: action) {
            HStack(spacing: 5) {
                Image(symbol)
                    .symbolStyle(.symbol(14).color(active ? activeColor : nil))
                if count > 0 {
                    Text("\(count)")
                        .rolling()
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(active ? activeColor : Color(0x8E8E93))
                }
            }
        }
        .buttonStyle(.bare)
        .help(helpText)
    }
}

/// A question with some answers.
struct PollCardView: View {
    let status: MastodonStatus, poll: MastodonPoll, store: MasthainStore
    @State private var chosen: Set<Int> = []

    var body: AnyView {
        let showResults = poll.voted || poll.expired
        let total = max(poll.votesCount, 1)

        return AnyView(VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<poll.options.count) { idx in
                let opt = poll.options[idx]
                let pct = Double(opt.votesCount) / Double(total)
                let isMine = poll.ownVotes.contains(idx)

                if showResults {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(isMine ? "✓ \(opt.title)" : opt.title)
                                .font(.caption)
                                .fontWeight(isMine ? 650 : 450)
                            Spacer()
                            Text("\(Int((pct * 100.0).rounded()))%")
                                .font(.caption)
                                .monospacedDigit()
                                .secondary()
                        }
                        ProgressView(value: pct)
                    }
                } else if poll.multiple {
                    Toggle(opt.title, isOn: Binding(get: { chosen.contains(idx) }, set: { if $0 { chosen.insert(idx) } else { chosen.remove(idx) } }))
                } else {
                    Button(opt.title) { store.vote([idx], on: status) }
                }
            }

            if poll.multiple && !showResults { Button("Vote") { store.vote(chosen.sorted(), on: status) }.buttonStyle(.prominent).disabled(chosen.isEmpty) }
            HStack(spacing: 8) {
                Text("\(poll.votesCount) votes").font(.caption).secondary().monospacedDigit()
                if poll.expired { Text("· Closed").font(.caption).secondary() }
                if poll.voted {
                    Text("· Voted").font(.caption).foregroundStyle(store.accentColor)
                }
            }
        }
        .padding(12)
        .border(Color(0x8E8E93).opacity(0.28), width: 1, radius: 12))
    }
}

/// What a link leads to.
struct LinkPreviewCardView: View {
    let card: MastodonCard
    let store: MasthainStore

    var body: AnyView {
        let thumb = store.media.photo(card.imageURL)?.photo?.frames.first
        let blur = store.blurs[card.blurHash]
        let hasVisual = !card.imageURL.isEmpty || !card.blurHash.isEmpty
        let heroHeight: Float = store.displayDensity == .compact ? 130 : 185

        return AnyView(VStack(alignment: .leading, spacing: 0) {
            if hasVisual, let img = thumb ?? blur {
                Image(img, label: card.title)
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: heroHeight, maxHeight: heroHeight)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(.link).symbolStyle(.symbol(11)).foregroundStyle(store.accentColor)
                    Text(card.providerName.isEmpty ? hostFromURL(card.url) : card.providerName)
                        .font(.caption)
                        .fontWeight(600)
                        .secondary()
                        .lineLimit(1)
                    Spacer()
                    Image(.arrowOut).symbolStyle(.symbol(11)).foregroundStyle(Color(0x8E8E93))
                }
                Text(card.title)
                    .font(.body)
                    .fontWeight(650)
                    .lineLimit(2)
                if !card.description.isEmpty {
                    Text(card.description)
                        .font(.caption)
                        .secondary()
                        .lineLimit(2)
                }
            }
            .padding(12)
        }
        .cornerRadius(12)
        .border(Color(0x8E8E93).opacity(0.26), width: 1, radius: 12)
        .onTapGesture {
            if !card.url.isEmpty { store.openInBrowser(card.url) }
        }
        .contextMenu {
            if !card.url.isEmpty {
                Button("Open in Browser", symbol: .arrowOut) { store.openInBrowser(card.url) }
                Button("Copy Link", symbol: .link) {
                    store.copy(card.url, "Copied article link")
                }
                Button("Share in New Post", symbol: .compose) { store.share(card.url, title: card.title) }
            }
        })
    }

    private func hostFromURL(_ url: String) -> String {
        let parts = url.split(separator: "/", maxSplits: 2)
        return parts.count > 1 ? String(parts[1]) : "Link"
    }
}
