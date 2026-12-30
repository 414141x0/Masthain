// ExploreAndNotificationsView.swift — Live Mastodon v2 Search with native SearchField,
// segmented Trending Posts / Hashtags / News tabs, and categorized Notifications.

import Loom
import LoomViews
import MasthainCore
import VectorSymbols

/// Explore screen providing live server search (`/api/v2/search`), trending posts, trending hashtags, and news.
struct ExploreScreenView: View {
    let store: MasthainStore

    var body: AnyView {
        let exploreTabBinding = Binding<ExploreTab>(
            get: { store.exploreTab },
            set: { store.exploreTab = $0 }
        )

        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Explore").font(.title).fontWeight(700)
                Spacer()
                Text(store.session.instance).font(.caption).secondary()
                Button("Refresh", symbol: .refresh) {
                    store.selectDestination(.explore)
                }
                .titles(false)
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView("Explore") {
                VStack(alignment: .leading, spacing: 16) {
                    // Native Glass Search Bar with Enter-to-Search & Animated Clear
                    HStack(spacing: 8) {
                        HStack(spacing: 7) {
                            Image(.search).symbolStyle(.symbol(15))
                            TextField("Search people, #hashtags, or posts…", text: store.$searchQuery)
                                .plain()
                                .onSubmit { store.triggerSearch() }
                                .autocorrectionDisabled()
                            if !store.searchQuery.isEmpty {
                                Button("Clear", symbol: .cross) {
                                    store.searchQuery = ""
                                    store.searchResults = SearchResults()
                                }
                                .titles(false)
                                .buttonStyle(.borderless)
                                .transition(.scale(0.6).combined(with: .opacity))
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .glass(.hollow, radius: .control)

                        Button(store.isSearching ? "Searching…" : "Search") {
                            store.triggerSearch()
                        }
                        .buttonStyle(.prominent)
                        .disabled(store.searchQuery.isEmpty || store.isSearching)
                    }

                    // Live Search Results (shown whenever search returned matches)
                    if !store.searchResults.isEmpty {
                        HStack {
                            Text("Search Results").font(.heading)
                            Spacer()
                            Button("Clear Results") {
                                store.searchQuery = ""
                                store.searchResults = SearchResults()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }

                        if !store.searchResults.accounts.isEmpty {
                            Text("People").font(.caption).fontWeight(650).secondary()
                            VStack(spacing: 8) {
                                ForEach(store.searchResults.accounts.prefix(6)) { acct in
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

                        if !store.searchResults.hashtags.isEmpty {
                            Text("Hashtags").font(.caption).fontWeight(650).secondary()
                            VStack(spacing: 6) {
                                ForEach(store.searchResults.hashtags.prefix(6)) { tag in
                                    hashtagRow(tag, rank: nil)
                                }
                            }
                        }

                        if !store.searchResults.statuses.isEmpty {
                            Text("Posts").font(.caption).fontWeight(650).secondary()
                            ForEach(store.searchResults.statuses.prefix(10)) { st in
                                StatusCardView(status: st, store: store)
                            }
                        }
                    } else {
                        // Segmented Explore Discovery Tabs
                        Picker("Explore Section", selection: exploreTabBinding, options: ExploreTab.allCases)

                        switch store.exploreTab {
                        case .posts:
                            if store.trendingStatuses.isEmpty {
                                Text("Loading trending posts from \(store.session.instance)…")
                                    .font(.caption)
                                    .secondary()
                                    .padding(12)
                            } else {
                                ForEach(store.trendingStatuses) { st in
                                    StatusCardView(status: st, store: store)
                                }
                            }

                        case .hashtags:
                            let visibleTags = store.searchQuery.isEmpty
                                ? store.trendingTags
                                : store.trendingTags.filter {
                                    FuzzyMatcherSIMD.match(pattern: store.searchQuery, text: $0.name).matched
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
                                    ForEach(store.trendingLinks, id: \.url) { card in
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

/// Notifications screen with segmented category filter Picker, clickable profiles, and inline media thumbnails.
struct NotificationsScreenView: View {
    let store: MasthainStore
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        let filterBinding = Binding<NotificationFilter>(
            get: { store.notificationFilter },
            set: { store.notificationFilter = $0 }
        )

        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Notifications").font(.title).fontWeight(700)
                Spacer()
                if store.session.isSignedIn {
                    Button("Refresh", symbol: .refresh) {
                        store.triggerRefreshNotifications()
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
                        Picker("Filter Notifications", selection: filterBinding, options: NotificationFilter.allCases)

                        let items = store.filteredNotifications
                        if items.isEmpty {
                            Text("No matching notifications.")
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
                                               let thumb = store.remotePhoto(for: firstAtt.displayImageURL)
                                                ?? store.blurHashPhoto(for: firstAtt.blurHash.string, width: 24, height: 24)
                                            {
                                                Image(thumb, label: "Attachment preview")
                                                    .scaledToFill()
                                                    .frame(width: 56, height: 56)
                                                    .cornerRadius(8)
                                                    .onTapGesture {
                                                        store.openLightbox(attachments: st.attachments, startIndex: 0)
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
        }
    }

    private func colorFor(_ kind: NotificationKind) -> Color {
        switch kind {
        case .mention: Color(0x0A84FF)
        case .reblog: Color(0x30D158)
        case .favourite: Color(0xFF9F0A)
        case .follow, .followRequest: store.accentColor
        case .poll: Color(0xBF5AF2)
        }
    }
}
