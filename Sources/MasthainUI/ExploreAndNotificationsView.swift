// ExploreAndNotificationsView.swift — Live Mastodon v2 Search, Trending Hashtags & News, and Notifications.

import Loom
import LoomViews
import MasthainCore
import VectorSymbols

/// Explore screen providing live server search (`/api/v2/search`), trending hashtags, and trending news.
struct ExploreScreenView: View {
    let store: MasthainStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Explore").font(.title).fontWeight(700)
                Spacer()
                Text(store.session.instance).font(.caption).secondary()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView("Explore") {
                VStack(alignment: .leading, spacing: 18) {
                    // Live Search Bar
                    HStack(spacing: 8) {
                        Image(.search).symbolStyle(.symbol(14)).foregroundStyle(Color(0x8E8E93))
                        TextField("Search people, #hashtags, or posts…", text: store.$searchQuery)
                            .onSubmit { store.triggerSearch() }
                        if !store.searchQuery.isEmpty {
                            Button("Clear") {
                                store.searchQuery = ""
                                store.searchResults = SearchResults()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                        Button(store.isSearching ? "Searching…" : "Search") {
                            store.triggerSearch()
                        }
                        .buttonStyle(.prominent)
                        .disabled(store.searchQuery.isEmpty || store.isSearching)
                    }
                    .padding(10)
                    .glass(radius: 12)

                    // Live Search Results
                    if !store.searchResults.isEmpty {
                        if !store.searchResults.accounts.isEmpty {
                            Text("People").font(.heading)
                            VStack(spacing: 8) {
                                ForEach(store.searchResults.accounts.prefix(5)) { acct in
                                    Button(action: { store.openAccount(acct) }) {
                                        HStack(spacing: 10) {
                                            AvatarView(account: acct, store: store, size: 36)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(acct.effectiveName).font(.body).fontWeight(600)
                                                Text(acct.handle).font(.caption).secondary()
                                            }
                                            Spacer()
                                            Text("\(acct.followersCount) followers").font(.caption).secondary().monospacedDigit()
                                        }
                                        .padding(10)
                                        .glass(radius: 12)
                                    }
                                    .buttonStyle(.bare)
                                }
                            }
                        }

                        if !store.searchResults.hashtags.isEmpty {
                            Text("Hashtags").font(.heading)
                            VStack(spacing: 6) {
                                ForEach(store.searchResults.hashtags.prefix(5)) { tag in
                                    hashtagRow(tag)
                                }
                            }
                        }

                        if !store.searchResults.statuses.isEmpty {
                            Text("Posts").font(.heading)
                            ForEach(store.searchResults.statuses.prefix(8)) { st in
                                StatusCardView(status: st, store: store)
                            }
                        }
                    }

                    // Trending Hashtags (Live from /api/v1/trends/tags)
                    if !store.trendingTags.isEmpty {
                        let visibleTags = store.searchQuery.isEmpty
                            ? store.trendingTags
                            : store.trendingTags.filter {
                                FuzzyMatcherSIMD.match(pattern: store.searchQuery, text: $0.name).matched
                            }
                        if !visibleTags.isEmpty {
                            Text("Trending Hashtags").font(.heading)
                            VStack(spacing: 8) {
                                ForEach(visibleTags) { tag in
                                    hashtagRow(tag)
                                }
                            }
                        }
                    }

                    // Trending News / Links (Live from /api/v1/trends/links)
                    if !store.trendingLinks.isEmpty {
                        Text("Trending News").font(.heading)
                        VStack(spacing: 10) {
                            ForEach(store.trendingLinks, id: \.url) { card in
                                LinkPreviewCardView(card: card, store: store)
                            }
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .topLeading)
                .padding(20)
            }
        }
    }

    private func hashtagRow(_ tag: TrendingTag) -> some View {
        Button(action: { store.openHashtag(tag.name) }) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("#\(tag.name)")
                        .font(.body)
                        .fontWeight(650)
                    Text("\(tag.totalUses) posts · \(tag.totalAccounts) people")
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

/// Notifications screen showing real authenticated notifications or a clean sign-in prompt.
struct NotificationsScreenView: View {
    let store: MasthainStore
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                            Text("Connect your Mastodon access token to receive mentions, replies, boosts, favourites, and follow requests.")
                                .font(.body)
                                .secondary()
                            Button("Sign In to Mastodon") { store.showAccountSheet = true }
                                .buttonStyle(.prominent)
                        }
                        .padding(20)
                        .glass(radius: 14)
                    } else if store.notifications.isEmpty {
                        Text("You're all caught up.")
                            .font(.body)
                            .secondary()
                            .padding(20)
                    } else {
                        let isDark = colorScheme == .dark
                        ForEach(store.notifications) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Image(symbolFor(item.kind))
                                        .symbolStyle(.symbol(15).color(colorFor(item.kind)))
                                    AvatarView(account: item.account, store: store, size: 30)
                                    Text("\(item.account.effectiveName) \(item.kind.verb)")
                                        .font(.body)
                                        .fontWeight(550)
                                    Spacer()
                                    if !item.relativeTime.isEmpty {
                                        Text(item.relativeTime).font(.caption).secondary().monospacedDigit()
                                    }
                                }
                                if let st = item.status {
                                    let excerpt = HTMLToRichText.convert(st.contentHTML, isDark: isDark).string
                                    if !excerpt.isEmpty {
                                        Text(excerpt)
                                            .font(.caption)
                                            .secondary()
                                            .lineLimit(3)
                                    }
                                    Button("View Thread") { store.openThread(st) }
                                        .buttonStyle(.borderless)
                                        .font(.caption)
                                }
                            }
                            .padding(14)
                            .glass(radius: 14)
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .topLeading)
                .padding(20)
            }
        }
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
        case .follow, .followRequest: Color(0x5E5CE6)
        case .poll: Color(0xBF5AF2)
        }
    }
}
