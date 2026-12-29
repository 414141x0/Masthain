// FeedAndThreadView.swift — Live Mastodon timeline feed, thread conversation view, and author profile view.

import Loom
import LoomViews
import MasthainCore
import VectorSymbols

/// Scrollable Mastodon timeline column with centered reading measure, refresh, and pagination.
struct TimelineFeedView: View {
    let store: MasthainStore

    var body: some View {
        let posts = store.visibleStatuses
        let title = store.activeHashtag.map { "#\($0)" } ?? (store.destination?.title ?? "Local")

        VStack(alignment: .leading, spacing: 0) {
            // Top bar
            HStack(spacing: 10) {
                Text(title)
                    .font(.title)
                    .fontWeight(700)

                if store.activeHashtag != nil {
                    Button("Clear") { store.clearHashtag() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }

                Spacer()

                Button(store.session.instance, symbol: .globe) {
                    store.showAccountSheet = true
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(Color(0x8E8E93))

                Button("Refresh", symbol: .refresh) {
                    store.refreshFeed()
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.command("r"))
                .disabled(store.isLoadingFeed)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView("Timeline") {
                VStack(alignment: .leading, spacing: 12) {
                    if store.isLoadingFeed && posts.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading live posts from \(store.session.instance)…")
                                .font(.body)
                                .secondary()
                        }
                        .padding(24)
                    } else if !store.statusMessage.isEmpty && posts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(store.statusMessage).font(.body).secondary()
                            HStack(spacing: 10) {
                                Button("Try Again") { store.refreshFeed() }
                                    .buttonStyle(.prominent)
                                Button("Switch Server") { store.showAccountSheet = true }
                            }
                        }
                        .padding(20)
                        .glass(radius: 14)
                    } else if posts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.destination == .bookmarks ? "No bookmarks yet" : "Nothing here yet")
                                .font(.heading)
                            Text(store.destination == .bookmarks
                                 ? "Bookmark any post in your timeline to save it here."
                                 : "Switch servers or refresh to fetch live Fediverse posts.")
                                .font(.caption)
                                .secondary()
                        }
                        .padding(20)
                        .glass(radius: 14)
                    } else {
                        ForEach(posts) { st in
                            StatusCardView(status: st, store: store)
                        }

                        if store.destination != .bookmarks || store.session.isSignedIn {
                            HStack {
                                Spacer()
                                Button(store.isLoadingMore ? "Loading…" : "Load Older Posts") {
                                    store.triggerLoadMore()
                                }
                                .disabled(store.isLoadingMore)
                                Spacer()
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .topLeading)
                .padding(20)
            }
        }
    }
}

/// Live conversation thread view fetching ancestors and replies from `/api/v1/statuses/:id/context`.
struct ThreadDetailView: View {
    let focalStatus: MastodonStatus
    let store: MasthainStore
    @State private var quickReply: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button("Back", symbol: .chevronBack) { store.popDetail() }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.command("["))
                Text("Thread").font(.heading)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView("Thread") {
                VStack(alignment: .leading, spacing: 12) {
                    if !store.threadContext.ancestors.isEmpty {
                        Text("Replying to")
                            .font(.caption)
                            .secondary()
                        ForEach(store.threadContext.ancestors) { anc in
                            StatusCardView(status: anc, store: store)
                        }
                    }

                    StatusCardView(status: focalStatus, store: store, isDetailView: true)

                    // Inline quick reply
                    HStack(spacing: 8) {
                        TextField("Reply to \(focalStatus.account.handle)…", text: $quickReply)
                        Button("Reply") {
                            let body = quickReply
                            guard !body.isEmpty else { return }
                            quickReply = ""
                            store.composeReplyTarget = focalStatus
                            store.publishPost(
                                text: "\(focalStatus.account.handle) \(body)",
                                spoilerText: "",
                                visibility: .public,
                                pollOptions: []
                            )
                        }
                        .buttonStyle(.prominent)
                        .disabled(quickReply.isEmpty)
                    }
                    .padding(10)
                    .glass(radius: 12)

                    if store.threadLoading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading replies…").font(.caption).secondary()
                        }
                        .padding(12)
                    } else if !store.threadContext.descendants.isEmpty {
                        Text("Replies (\(store.threadContext.descendants.count))")
                            .font(.caption)
                            .secondary()
                            .padding(.top, 4)
                        ForEach(store.threadContext.descendants) { reply in
                            StatusCardView(status: reply, store: store)
                        }
                    } else {
                        Text("No replies yet.")
                            .font(.caption)
                            .secondary()
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: 680, alignment: .topLeading)
                .padding(20)
            }
        }
    }
}

/// Live Mastodon account profile view with header banner, bio, verified fields, and recent posts.
struct AccountProfileView: View {
    let account: MastodonAccount
    let store: MasthainStore
    var showBackButton: Bool = true
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let bio = HTMLToRichText.convert(account.noteHTML, isDark: isDark)
        let headerPhoto = store.remotePhoto(for: account.headerURL)
        let headerFallback = store.blurHashPhoto(for: account.headerBlurHash.string, width: 48, height: 18)

        VStack(alignment: .leading, spacing: 0) {
            if showBackButton {
                HStack(spacing: 10) {
                    Button("Back", symbol: .chevronBack) { store.popDetail() }
                        .buttonStyle(.borderless)
                        .keyboardShortcut(.command("["))
                    Text(account.effectiveName).font(.heading)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                Divider()
            }

            ScrollView("Profile") {
                VStack(alignment: .leading, spacing: 14) {
                    // Header Card
                    VStack(alignment: .leading, spacing: 12) {
                        ZStack(alignment: .bottomLeading) {
                            if let header = headerPhoto ?? headerFallback {
                                Image(header, label: "Profile header")
                                    .scaledToFill()
                                    .frame(maxWidth: .infinity, minHeight: 130, maxHeight: 130)
                                    .cornerRadius(12)
                            } else {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color(account.avatarColorHex).opacity(0.45))
                                    .frame(height: 130)
                            }
                            AvatarView(account: account, store: store, size: 68)
                                .padding(12)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(account.effectiveName)
                                .font(.title)
                                .fontWeight(700)
                            Text(account.handle)
                                .font(.caption)
                                .secondary()
                        }

                        if !bio.string.isEmpty {
                            Text(bio)
                                .font(.body)
                                .textSelection()
                                .onOpenLink { store.handleLinkTap($0) }
                        }

                        HStack(spacing: 20) {
                            statItem("\(account.statusesCount)", "Posts")
                            statItem("\(account.followingCount)", "Following")
                            statItem("\(account.followersCount)", "Followers")
                        }

                        if !account.fields.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(account.fields, id: \.name) { field in
                                    HStack(spacing: 8) {
                                        Text(field.name)
                                            .font(.caption)
                                            .secondary()
                                            .frame(width: 96, alignment: .leading)
                                        Text(field.value)
                                            .font(.caption)
                                            .lineLimit(1)
                                        if field.isVerified {
                                            Image(.checkCircle)
                                                .symbolStyle(.symbol(12))
                                                .foregroundStyle(Color(0x30D158))
                                        }
                                        Spacer()
                                    }
                                }
                            }
                            .padding(10)
                            .border(Color(0x8E8E93).opacity(0.22), width: 1, radius: 10)
                        }
                    }
                    .padding(16)
                    .glass(radius: 16)

                    // Author Posts
                    Text("Recent Posts")
                        .font(.heading)
                        .padding(.top, 4)

                    if store.profileLoading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading posts…").font(.caption).secondary()
                        }
                        .padding(12)
                    } else if store.profileStatuses.isEmpty {
                        Text("No public posts found.")
                            .font(.caption)
                            .secondary()
                            .padding(12)
                    } else {
                        ForEach(store.profileStatuses) { st in
                            StatusCardView(status: st, store: store)
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .topLeading)
                .padding(20)
            }
        }
    }

    private func statItem(_ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(value).font(.body).fontWeight(650).monospacedDigit()
            Text(label).font(.caption).secondary()
        }
    }
}
