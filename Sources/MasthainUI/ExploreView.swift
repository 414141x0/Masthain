// Finding people, posts and hashtags, and what others have done.

import Loom
import LoomMedia
import LoomViews
import MasthainCore
import VectorSymbols
import _Concurrency

/// Searches, and shows what many talk about.
struct ExploreScreenView: View {
    let store: MasthainStore

    var body: AnyView {
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Explore").font(.title).fontWeight(700)
                Spacer()
                Text(store.session.instance).font(.caption).secondary()
                Button("Refresh", symbol: .refresh) {
                    Task { await store.load(.timeline(.trending)); await store.loadExplore() }
                }
                .titles(false)
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView("Explore") {
                VStack(alignment: .leading, spacing: 16) {
                                        HStack(spacing: 8) {
                        HStack(spacing: 7) {
                            Image(.search).symbolStyle(.symbol(15))
                            TextField("Search people, #hashtags, or posts…", text: store.$searchQuery)
                                .plain()
                                .onSubmit { Task { await store.search() } }
                                .autocorrectionDisabled()
                            if !store.searchQuery.isEmpty {
                                Button("Clear", symbol: .cross) {
                                    store.clearSearch()
                                }
                                .titles(false)
                                .buttonStyle(.borderless)
                                .transition(.scale(0.6).combined(with: .opacity))
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .glass(.hollow, radius: .control)

                        Button("Search") {
                            Task { await store.search() }
                        }
                        .buttonStyle(.prominent)
                        .disabled(store.searchQuery.isEmpty)
                    }

                                        if let results = store.searchResults {
                        let found = results.value
                        HStack {
                            Text("Search Results").font(.heading)
                            Spacer()
                            Button("Clear Results") {
                                store.clearSearch()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }

                        if results.isLoading { ProgressView() } else if found.isEmpty { Text(results.problem.isEmpty ? "Nothing found." : results.problem).secondary() }
                        if !found.accounts.isEmpty {
                            Text("People").font(.caption).fontWeight(650).secondary()
                            VStack(spacing: 8) {
                                ForEach(found.accounts.prefix(6)) { acct in
                                    Button(action: { store.openAccount(acct) }) {
                                        HStack(spacing: 10) {
                                            AvatarView(account: acct, store: store, size: 38)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(acct.effectiveName).font(.body).fontWeight(600)
                                                Text(acct.handle).font(.caption).secondary()
                                            }
                                            Spacer()
                                            Text("\(acct.followersCount) followers")
                                                .font(.caption)
                                                .secondary()
                                                .monospacedDigit()
                                        }
                                        .padding(10)
                                        .glass(radius: 12)
                                    }
                                    .buttonStyle(.bare)
                                }
                            }
                        }

                        if !found.hashtags.isEmpty {
                            Text("Hashtags").font(.caption).fontWeight(650).secondary()
                            VStack(spacing: 6) {
                                ForEach(found.hashtags.prefix(6)) { tag in
                                    hashtagRow(tag, rank: nil)
                                }
                            }
                        }

                        if !found.statuses.isEmpty {
                            Text("Posts").font(.caption).fontWeight(650).secondary()
                            ForEach(found.statuses.prefix(10)) { st in
                                StatusCardView(status: st, store: store)
                            }
                        }
                    } else {
                                                Picker("Explore Section", selection: store.$exploreTab, options: ExploreTab.allCases)

                        switch store.exploreTab {
                        case .posts:
                            PostsView(feed: .timeline(.trending), empty: "Nothing is trending here now.", store: store)

                        case .hashtags:
                            let visibleTags = store.searchQuery.isEmpty
                                ? store.trendingTags
                                : store.trendingTags.filter {
                                    containsASCIICaseInsensitive($0.name.utf8Span.span, store.searchQuery.utf8Span.span)
                                }
                            if visibleTags.isEmpty {
                                Text("No trending hashtags right now.")
                                    .font(.caption)
                                    .secondary()
                                    .padding(12)
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(0..<visibleTags.count) { idx in
                                        hashtagRow(visibleTags[idx], rank: idx + 1)
                                    }
                                }
                            }

                        case .news:
                            if store.trendingLinks.isEmpty {
                                Text("No trending news links right now.")
                                    .font(.caption)
                                    .secondary()
                                    .padding(12)
                            } else {
                                VStack(spacing: 12) {
                                    ForEach(store.trendingLinks, id: { $0.url }) { card in
                                        LinkPreviewCardView(card: card, store: store)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .topLeading)
                .padding(20)
            }
        })
    }

    private func hashtagRow(_ tag: TrendingTag, rank: Int?) -> some View {
        Button(action: { store.openHashtag(tag.name) }) {
            HStack(spacing: 12) {
                if let rank {
                    Text("\(rank)")
                        .font(.caption)
                        .fontWeight(700)
                        .monospacedDigit()
                        .foregroundStyle(store.accentColor)
                        .frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("#\(tag.name)")
                        .font(.body)
                        .fontWeight(650)
                    Text("\(tag.totalUses) posts · \(tag.totalAccounts) people talking")
                        .font(.caption)
                        .secondary()
                        .monospacedDigit()
                }
                Spacer()
                Image(.chevronForward).symbolStyle(.symbol(12)).foregroundStyle(Color(0x8E8E93))
            }
            .padding(12)
            .glass(radius: 12)
        }
        .buttonStyle(.bare)
    }
}

/// What others have done with somebody's posts.
struct NotificationsScreenView: View {
    let store: MasthainStore
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Notifications").font(.title).fontWeight(700)
                Spacer()
                if store.session.isSignedIn {
                    Button("Refresh", symbol: .refresh) {
                        Task { await store.loadNotifications() }
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView("Notifications") {
                VStack(alignment: .leading, spacing: 12) {
                    if !store.session.isSignedIn {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Sign in to view notifications")
                                .font(.heading)
                            Text("Sign in to your Mastodon server to receive mentions, replies, boosts, favourites, and follow requests.")
                                .font(.body)
                                .secondary()
                            Button("Sign In to Mastodon") { store.showAccountSheet = true }
                                .buttonStyle(.prominent)
                        }
                        .padding(20)
                        .glass(radius: 14)
                    } else {
                        Picker("Filter Notifications", selection: store.$notificationFilter, options: NotificationFilter.allCases)

                        let items = store.filteredNotifications
                        if items.isEmpty {
                            Text(store.notifications.isLoading ? "Loading…" : store.notifications.problem.isEmpty ? "Nothing here yet." : store.notifications.problem)
                                .font(.body)
                                .secondary()
                                .padding(20)
                        } else {
                            let isDark = colorScheme == .dark
                            ForEach(items) { item in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 10) {
                                        Image(symbolFor(item.kind))
                                            .symbolStyle(.symbol(15).color(colorFor(item.kind)))
                                        Button(action: { store.openAccount(item.account) }) {
                                            HStack(spacing: 8) {
                                                AvatarView(account: item.account, store: store, size: 32)
                                                Text("\(item.account.effectiveName) \(item.kind.verb)")
                                                    .font(.body)
                                                    .fontWeight(550)
                                            }
                                        }
                                        .buttonStyle(.bare)
                                        Spacer()
                                        if !item.relativeTime.isEmpty {
                                            Text(item.relativeTime).font(.caption).secondary().monospacedDigit()
                                        }
                                    }

                                    if let st = item.status {
                                        HStack(alignment: .top, spacing: 10) {
                                            VStack(alignment: .leading, spacing: 6) {
                                                let excerpt = HTMLToRichText.convert(st.contentHTML, isDark: isDark).string
                                                if !excerpt.isEmpty {
                                                    Text(excerpt)
                                                        .font(.caption)
                                                        .secondary()
                                                        .lineLimit(3)
                                                }
                                                Button("View Thread", symbol: .chat) { store.openThread(st) }
                                                    .buttonStyle(.borderless)
                                                    .font(.caption)
                                            }
                                            Spacer()
                                            if let firstAtt = st.attachments.first,
                                               let thumb = store.media.photo(firstAtt.displayImageURL)?.photo?.frames.first
                                                ?? store.blurs[firstAtt.blurHash]
                                            {
                                                Image(thumb, label: "Attachment preview")
                                                    .scaledToFill()
                                                    .frame(width: 56, height: 56)
                                                    .cornerRadius(8)
                                                    .onTapGesture {
                                                        store.openLightbox(st.attachments)
                                                    }
                                            }
                                        }
                                        .padding(.leading, 25)
                                    }
                                }
                                .padding(14)
                                .glass(radius: 14)
                            }
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .topLeading)
                .padding(20)
            }
        })
    }

    private func symbolFor(_ kind: NotificationKind) -> Symbol {
        switch kind {
        case .mention: .chat
        case .reblog: .sync
        case .favourite: .heartFilled
        case .follow, .followRequest: .person
        case .poll: .chart
        case .status, .update, .quote: .compose
        }
    }

    private func colorFor(_ kind: NotificationKind) -> Color {
        switch kind {
        case .mention: Color(0x0A84FF)
        case .reblog: Color(0x30D158)
        case .favourite: Color(0xFF9F0A)
        case .follow, .followRequest: store.accentColor
        case .poll: Color(0xBF5AF2)
        case .status, .update, .quote: Color(0x8E8E93)
        }
    }
}
