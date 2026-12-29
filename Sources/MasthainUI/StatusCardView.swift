// StatusCardView.swift — Editorial Mastodon status card with progressive BlurHash -> real Photo rendering,
// interactive polls, link previews, collapsible spoilers, and context menus.

import Loom
import LoomViews
import MasthainCore
import VectorSymbols

/// Circular author avatar that renders the real downloaded `Photo` as soon as it arrives,
/// falling back instantaneously to a crisp monogram circle.
struct AvatarView: View {
    let account: MastodonAccount
    let store: MasthainStore
    let size: Float

    var body: some View {
        let photo = store.remotePhoto(for: account.avatarURL)
        ZStack {
            if let photo {
                Image(photo, label: account.effectiveName)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .cornerRadius(size / 2)
            } else {
                Circle()
                    .fill(Color(account.avatarColorHex))
                    .frame(width: size, height: size)
                Text(String(account.effectiveName.prefix(1)))
                    .font(.caption)
                    .fontWeight(700)
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Editorial Mastodon status card supporting real avatars/media, spoilers, polls, cards, and actions.
struct StatusCardView: View {
    let status: MastodonStatus
    let store: MasthainStore
    var isDetailView: Bool = false

    @Environment({ $0.colorScheme }) private var colorScheme

    var body: some View {
        let decision = store.filterDecision(for: status)
        if case .warn(let title) = decision, !store.isFilteredRevealed(status.id) {
            HStack(spacing: 10) {
                Image(.eyeOff).symbolStyle(.symbol(14)).foregroundStyle(Color(0x8E8E93))
                Text("Filtered: \(title)").font(.caption).secondary()
                Spacer()
                Button("Show") { store.revealFiltered(status.id) }
                    .buttonStyle(.borderless)
            }
            .padding(12)
            .glass(radius: 12)
        } else {
            cardContent
        }
    }

    private var cardContent: some View {
        let isDark = colorScheme == .dark
        let rich = HTMLToRichText.convert(status.contentHTML, isDark: isDark)
        let cwOpen = !status.hasSpoiler || store.isCWExpanded(status.id)

        return VStack(alignment: .leading, spacing: 10) {
            // Boost attribution banner
            if let booster = status.rebloggedBy {
                Button(action: { store.openAccount(booster) }) {
                    HStack(spacing: 6) {
                        Image(.sync).symbolStyle(.symbol(12)).foregroundStyle(Color(0x30D158))
                        Text("\(booster.effectiveName) boosted")
                            .font(.caption)
                            .secondary()
                    }
                }
                .buttonStyle(.bare)
                .padding(.leading, 44)
            }

            // Author row (avatar + name + @handle + timestamp)
            HStack(alignment: .top, spacing: 12) {
                Button(status.account.effectiveName) { store.openAccount(status.account) }
                    .buttonStyle(.bare)
                    .overlay { AvatarView(account: status.account, store: store, size: 40) }
                    .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Button(action: { store.openAccount(status.account) }) {
                            HStack(spacing: 5) {
                                Text(status.account.effectiveName)
                                    .font(.body)
                                    .fontWeight(650)
                                    .lineLimit(1)
                                if status.account.isBot {
                                    Text("BOT")
                                        .font(.caption)
                                        .foregroundStyle(Color(0x5E5CE6))
                                }
                            }
                        }
                        .buttonStyle(.bare)

                        Text(status.account.handle)
                            .font(.caption)
                            .secondary()
                            .lineLimit(1)

                        Spacer()

                        if !status.relativeTime.isEmpty {
                            Text(status.relativeTime)
                                .font(.caption)
                                .secondary()
                                .monospacedDigit()
                        }
                    }

                    // Collapsible Content Warning
                    if status.hasSpoiler {
                        HStack(spacing: 8) {
                            Image(.warning)
                                .symbolStyle(.symbol(13))
                                .foregroundStyle(Color(0xFF9F0A))
                            Text(status.spoilerText)
                                .font(.caption)
                                .fontWeight(600)
                            Spacer()
                            Button(cwOpen ? "Hide" : "Show Post") {
                                store.toggleCW(status.id)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(10)
                        .background(isDark ? Color(0x2C2416) : Color(0xFEF6E7), radius: 10)
                    }

                    // Body, Media, Poll, Card
                    if cwOpen {
                        if !rich.string.isEmpty {
                            Text(rich)
                                .font(.body)
                                .textSelection()
                                .onOpenLink { store.handleLinkTap($0) }
                        }

                        if !status.attachments.isEmpty {
                            MediaGridView(status: status, store: store)
                        }

                        if let poll = status.poll {
                            PollCardView(statusID: status.id, poll: poll, store: store)
                        }

                        if let card = status.card, status.attachments.isEmpty {
                            LinkPreviewCardView(card: card, store: store)
                        }
                    }

                    // Subtle Action Bar
                    HStack(spacing: 22) {
                        actionButton(
                            symbol: .chat,
                            count: status.repliesCount,
                            active: false,
                            activeColor: Color(0x0A84FF),
                            helpText: "Reply"
                        ) {
                            store.composeReplyTarget = status
                            store.showComposeSheet = true
                        }

                        actionButton(
                            symbol: .sync,
                            count: status.reblogsCount,
                            active: status.reblogged,
                            activeColor: Color(0x30D158),
                            helpText: "Boost"
                        ) {
                            store.toggleReblog(status.id)
                        }
                        .reaction(.bounce, on: status.reblogged)

                        actionButton(
                            symbol: status.favourited ? .heartFilled : .heart,
                            count: status.favouritesCount,
                            active: status.favourited,
                            activeColor: Color(0xFF9F0A),
                            helpText: "Favourite"
                        ) {
                            store.toggleFavourite(status.id)
                        }
                        .reaction(.bounce, on: status.favourited)

                        Button(action: { store.toggleBookmark(status.id) }) {
                            Image(.bookmark)
                                .symbolStyle(.symbol(14).color(status.bookmarked ? Color(0x5E5CE6) : nil))
                        }
                        .buttonStyle(.bare)
                        .help("Bookmark")
                        .reaction(.bounce, on: status.bookmarked)

                        Spacer()

                        if !isDetailView {
                            Button("Thread") { store.openThread(status) }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(Color(0x8E8E93))
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(14)
        .glass(radius: 14)
        .contextMenu {
            if !isDetailView {
                Button("Open Thread", symbol: .chat) { store.openThread(status) }
            }
            Button("View \(status.account.effectiveName)", symbol: .person) { store.openAccount(status.account) }
            Button(status.bookmarked ? "Remove Bookmark" : "Bookmark", symbol: .bookmark) {
                store.toggleBookmark(status.id)
            }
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
        Button(action: action) {
            HStack(spacing: 5) {
                Image(symbol)
                    .symbolStyle(.symbol(14).color(active ? activeColor : nil))
                if count > 0 {
                    Text("\(count)")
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

/// Progressive media gallery: renders instant SIMD BlurHash placeholders and upgrades smoothly to real decoded Photos.
struct MediaGridView: View {
    let status: MastodonStatus
    let store: MasthainStore

    var body: some View {
        let hidden = status.sensitive && !store.isMediaRevealed(status.id)
        let items = status.attachments

        return VStack(alignment: .leading, spacing: 8) {
            if hidden {
                let firstBH = items.first?.blurHash.string ?? ""
                ZStack {
                    if let blur = store.blurHashPhoto(for: firstBH, width: 40, height: 24) {
                        Image(blur, label: "Sensitive media")
                            .scaledToFill()
                            .frame(height: 180)
                            .cornerRadius(12)
                    } else {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(0x2C2C2E))
                            .frame(height: 180)
                    }
                    VStack(spacing: 8) {
                        Image(.eyeOff).symbolStyle(.symbol(20)).foregroundStyle(Color.white)
                        Text("Sensitive Media").font(.caption).fontWeight(600).foregroundStyle(Color.white)
                        Button("Show Media") { store.toggleMediaReveal(status.id) }
                    }
                    .padding(14)
                    .glass(radius: 12)
                }
                .frame(height: 180)
            } else {
                if items.count == 1, let first = items.first {
                    mediaTile(first, height: 260)
                } else {
                    HStack(spacing: 8) {
                        ForEach(items.prefix(2)) { att in
                            mediaTile(att, height: 180)
                        }
                    }
                    if items.count > 2 {
                        HStack(spacing: 8) {
                            ForEach(items.dropFirst(2).prefix(2)) { att in
                                mediaTile(att, height: 150)
                            }
                        }
                    }
                }
            }
        }
    }

    private func mediaTile(_ att: MastodonAttachment, height: Float) -> some View {
        let realPhoto = store.remotePhoto(for: att.displayImageURL)
        let placeholder = store.blurHashPhoto(for: att.blurHash.string, width: 40, height: 28)

        return ZStack(alignment: .bottomLeading) {
            if let realPhoto {
                Image(realPhoto, label: att.altText.isEmpty ? "Image attachment" : att.altText)
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                    .cornerRadius(12)
            } else if let placeholder {
                Image(placeholder, label: "Loading image")
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                    .cornerRadius(12)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(0x2C2C2E).opacity(0.35))
                    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            }

            HStack(spacing: 6) {
                if att.kind != .image {
                    Text(att.kind.badge)
                        .font(.caption)
                        .fontWeight(700)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.65), radius: 6)
                }
                if !att.altText.isEmpty {
                    Button(action: { store.activeAltText = att.altText }) {
                        Text("ALT")
                            .font(.caption)
                            .fontWeight(700)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.65), radius: 6)
                    }
                    .buttonStyle(.bare)
                    .help(att.altText)
                }
            }
            .padding(8)
        }
        .frame(height: height)
    }
}

/// Interactive Mastodon poll with animated vote distribution bars.
struct PollCardView: View {
    let statusID: String
    let poll: MastodonPoll
    let store: MasthainStore

    var body: some View {
        let showResults = poll.voted || poll.expired
        let total = max(poll.votesCount, 1)

        return VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<poll.options.count) { idx in
                let opt = poll.options[idx]
                let pct = Double(opt.votesCount) / Double(total)
                let chosen = poll.ownVotes.contains(idx)

                if showResults {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(chosen ? "✓ \(opt.title)" : opt.title)
                                .font(.caption)
                                .fontWeight(chosen ? 650 : 450)
                            Spacer()
                            Text("\(Int((pct * 100.0).rounded()))%")
                                .font(.caption)
                                .monospacedDigit()
                                .secondary()
                        }
                        ProgressView(value: pct)
                    }
                } else {
                    Button(opt.title) {
                        store.votePoll(statusID: statusID, optionIndex: idx)
                    }
                }
            }

            HStack(spacing: 8) {
                Text("\(poll.votesCount) votes").font(.caption).secondary().monospacedDigit()
                if !poll.expiresLabel.isEmpty {
                    Text("· \(poll.expiresLabel)").font(.caption).secondary()
                }
                if poll.voted {
                    Text("· Voted").font(.caption).foregroundStyle(Color(0x5E5CE6))
                }
            }
        }
        .padding(12)
        .border(Color(0x8E8E93).opacity(0.28), width: 1, radius: 12)
    }
}

/// Clean OpenGraph link preview card with optional progressive thumbnail.
struct LinkPreviewCardView: View {
    let card: MastodonCard
    let store: MasthainStore

    var body: some View {
        let thumb = store.remotePhoto(for: card.imageURL)
        let blur = store.blurHashPhoto(for: card.blurHash.string, width: 32, height: 20)

        return HStack(spacing: 12) {
            if let img = thumb ?? blur {
                Image(img, label: card.title)
                    .scaledToFill()
                    .frame(width: 72, height: 72)
                    .cornerRadius(8)
            }
            VStack(alignment: .leading, spacing: 4) {
                if !card.providerName.isEmpty {
                    Text(card.providerName)
                        .font(.caption)
                        .secondary()
                        .lineLimit(1)
                }
                Text(card.title)
                    .font(.body)
                    .fontWeight(600)
                    .lineLimit(2)
                if !card.description.isEmpty {
                    Text(card.description)
                        .font(.caption)
                        .secondary()
                        .lineLimit(2)
                }
            }
            Spacer()
        }
        .padding(10)
        .border(Color(0x8E8E93).opacity(0.25), width: 1, radius: 12)
    }
}
