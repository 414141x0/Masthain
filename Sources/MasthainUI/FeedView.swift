// Timelines, conversations and people.

import Loom
import LoomMedia
import LoomViews
import MasthainCore
import VectorSymbols
import _Concurrency

/// A list of posts, from the newest to the oldest that somebody has asked for.
struct PostsView: View {
    let feed: Feed, empty: String, store: MasthainStore

    var body: some View {
        let now = store.feed(feed), posts = now.value.statuses.filter { store.filter.decide($0) != .hide }
        VStack(alignment: .leading, spacing: store.displayDensity == .compact ? 8 : 12) {
            if !now.problem.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(now.problem)
                    HStack(spacing: 10) {
                        Button("Try Again") { Task { await store.load(feed) } }.buttonStyle(.prominent)
                        Button("Other Server") { store.showAccountSheet = true }
                    }
                }
                .padding(20)
                .glass(radius: 14)
            } else if posts.isEmpty {
                if now.isLoading { ProgressView().padding(24) } else { Text(empty).secondary().padding(20) }
            }
            ForEach(posts) { StatusCardView(status: $0, store: store) }
            if !now.value.next.isEmpty {
                HStack {
                    Spacer()
                    Button(now.isLoading ? "Loading…" : "Show Older Posts") { Task { await store.load(feed, older: true) } }.disabled(now.isLoading)
                    Spacer()
                }
                .padding(.vertical, 10)
            }
        }
    }
}

/// One of the timelines, or a hashtag.
struct TimelineFeedView: View {
    let store: MasthainStore
    @Environment({ $0.isNarrow }) private var isNarrow

    var body: some View {
        let feed = store.currentFeed
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let tag = store.activeHashtag {
                    Text("#\(tag)").font(.title).fontWeight(700)
                    Button("Clear", symbol: .cross) { store.clearHashtag() }.titles(false).buttonStyle(.borderless)
                } else if isNarrow {
                    Menu(store.destination.title) {
                        ForEach(MasthainDestination.allCases.filter { ($0.timeline.map { store.session.isSignedIn || !$0.requiresAuth }) ?? false }, id: { $0 }) { d in
                            Button(d.title, symbol: d.symbol) { store.go(to: d) }
                        }
                    }
                } else { Text(store.destination.title).font(.title).fontWeight(700) }
                Spacer()
                Button(store.session.instance, symbol: .globe) { store.showAccountSheet = true }.buttonStyle(.borderless).font(.caption)
                if isNarrow { Button("Appearance", symbol: .gear) { store.showSettingsSheet = true }.titles(false).buttonStyle(.borderless) }
                Button("Refresh", symbol: .refresh) { Task { await store.load(feed) } }
                    .titles(false).buttonStyle(.borderless).keyboardShortcut(.command("r")).disabled(store.feed(feed).isLoading)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()
            ScrollView("Timeline") {
                PostsView(feed: feed, empty: store.destination == .bookmarks ? "Posts that you bookmark are here." : "Nothing here yet.", store: store)
                    .frame(maxWidth: 700, alignment: .topLeading)
                    .padding(20)
            }
        }
    }
}

/// A post with what it answers and what answers it.
struct ThreadDetailView: View {
    let status: MastodonStatus, store: MasthainStore
    @State private var quickReply = ""

    var body: AnyView {
        let thread = store.thread(status)
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button("Back", symbol: .chevronBack) { store.popDetail() }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.command("["))
                Text("Thread").font(.heading)
                Spacer()
                if !status.url.isEmpty {
                    Button("Open in Browser", symbol: .arrowOut) {
                        store.openInBrowser(status.url)
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                    .help("Open Post in Browser")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView("Thread") {
                VStack(alignment: .leading, spacing: 0) {
                    if !thread.value.ancestors.isEmpty {
                        Text("Conversation")
                            .font(.caption)
                            .fontWeight(650)
                            .secondary()
                            .padding(.bottom, 8)

                        ForEach(thread.value.ancestors) { anc in
                            StatusCardView(status: anc, store: store)
                            threadConnectorRail
                        }
                    }

                    // Emphasized focal post
                    StatusCardView(status: status, store: store, isDetailView: true)
                        .border(store.accentColor.opacity(0.32), width: 1.5, radius: 14)

                    // Inline quick reply bar
                    HStack(spacing: 8) {
                        TextField("Reply to \(status.account.handle)…", text: $quickReply)
                            .onSubmit { sendQuickReply() }
                        Button("Expand", symbol: .compose) {
                            store.reply(to: status)
                        }
                        .titles(false)
                        .buttonStyle(.borderless)
                        .help("Open Full Composer")
                        Button("Reply") { sendQuickReply() }
                            .buttonStyle(.prominent)
                            .disabled(quickReply.isEmpty)
                    }
                    .padding(10)
                    .glass(radius: 12)
                    .padding(.top, 12)

                    if thread.isLoading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading replies…").font(.caption).secondary()
                        }
                        .padding(14)
                    } else if !thread.value.descendants.isEmpty {
                        Text("Replies (\(thread.value.descendants.count))")
                            .font(.caption)
                            .fontWeight(650)
                            .secondary()
                            .padding(.top, 14)
                            .padding(.bottom, 8)

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(thread.value.descendants) { reply in
                                StatusCardView(status: reply, store: store)
                            }
                        }
                    } else {
                        Text(thread.problem.isEmpty ? "No replies yet." : thread.problem)
                            .font(.caption)
                            .secondary()
                            .padding(.top, 14)
                    }
                }
                .frame(maxWidth: 700, alignment: .topLeading)
                .padding(20)
            }
        })
    }

    private var threadConnectorRail: some View {
        HStack {
            Rectangle()
                .fill(store.accentColor.opacity(0.35))
                .frame(width: 2.5, height: 18)
                .padding(.leading, 33)
            Spacer()
        }
    }

    private func sendQuickReply() {
        if quickReply.isEmpty || store.isPosting { return }
        var d = PostDraft.answer(to: status, from: store.signedInAccount)
        d.text += quickReply
        Task { if await store.post(d) { quickReply = "" } else if store.session.isSignedIn { store.toast(store.postProblem, .warning) } }
    }
}

/// Somebody, and what they post.
struct AccountProfileView: View {
    let account: MastodonAccount
    let store: MasthainStore
    var showBackButton: Bool = true
    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        let isDark = colorScheme == .dark
        let relationship = store.relationships[account.id]
        let tabBinding = Binding<ProfileTab>(
            get: { store.profileTab },
            set: { store.selectProfileTab($0, for: account.id) }
        )

        return AnyView(VStack(alignment: .leading, spacing: 0) {
            if showBackButton {
                profileTopBar
                Divider()
            }

            ScrollView("Profile") {
                VStack(alignment: .leading, spacing: 14) {
                    profileHeaderCard(isDark: isDark, relationship: relationship)
                    Picker("Profile Feed", selection: tabBinding, options: ProfileTab.allCases)
                    profileTabContent
                }
                .frame(maxWidth: 700, alignment: .topLeading)
                .padding(20)
            }
        })
    }

    private var profileTopBar: AnyView {
        AnyView(HStack(spacing: 10) {
            Button("Back", symbol: .chevronBack) { store.popDetail() }
                .buttonStyle(.borderless)
                .keyboardShortcut(.command("["))
            Text(account.effectiveName).font(.heading)
            Spacer()
            Menu("More", symbol: .more) {
                Button("Copy Handle", symbol: .copy) {
                    store.copy(account.handle, "Copied \(account.handle)")
                }
                if !account.url.isEmpty {
                    Button("Copy Profile Link", symbol: .link) {
                        store.copy(account.url, "Copied profile link")
                    }
                    Button("Open in Browser", symbol: .arrowOut) {
                        store.openInBrowser(account.url)
                    }
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12))
    }

    private func profileHeaderCard(isDark: Bool, relationship: AccountRelationship?) -> AnyView {
        let bio = HTMLToRichText.convert(account.noteHTML, isDark: isDark)
        let headerPhoto = store.media.photo(account.headerURL)?.photo?.frames.first
                let isOwnProfile = store.signedInAccount?.id == account.id

        return AnyView(VStack(alignment: .leading, spacing: 12) {
            profileBanner(isDark: isDark, headerPhoto: headerPhoto, isOwnProfile: isOwnProfile, relationship: relationship)
            profileIdentity(relationship: relationship)
            if !bio.string.isEmpty {
                Text(bio)
                    .font(.body)
                    .textSelection()
                    .onOpenLink { store.openLink($0) }
            }
            HStack(spacing: 22) {
                statItem("\(account.statusesCount)", "Posts")
                statItem("\(account.followingCount)", "Following")
                statItem("\(account.followersCount)", "Followers")
            }
            if !account.fields.isEmpty {
                profileFieldsCard(isDark: isDark)
            }
        }
        .padding(16)
        .glass(radius: 16))
    }

    private func profileBanner(
        isDark: Bool,
        headerPhoto: Photo?,
        isOwnProfile: Bool,
        relationship: AccountRelationship?
    ) -> AnyView {
        AnyView(ZStack(alignment: .bottomLeading) {
            if let header = headerPhoto {
                Image(header, label: "Profile header")
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 160)
                    .cornerRadius(12)
                    .onTapGesture { store.openLightbox(account.headerURL, title: "The header of \(account.effectiveName)") }
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(account.avatarColorHex).opacity(0.42))
                    .frame(height: 160)
            }

            HStack(alignment: .bottom) {
                AvatarView(
                    account: account,
                    store: store,
                    size: 76,
                    borderColor: isDark ? Color(0x1C1C1E) : Color.white
                )
                .onTapGesture {
                    if !account.avatarURL.isEmpty {
                        store.openLightbox(account.avatarURL, title: account.effectiveName)
                    }
                }
                Spacer()
                if !isOwnProfile {
                    let isFollowing = relationship?.following ?? false
                    let isRequested = relationship?.requested ?? false
                    Button(isFollowing ? "Following" : (isRequested ? "Requested" : "Follow")) {
                        store.toggleFollow(account)
                    }
                    .buttonStyle(isFollowing ? .plain : .prominent)
                }
            }
            .padding(12)
        })
    }

    private func profileIdentity(relationship: AccountRelationship?) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(account.effectiveName)
                    .font(.title)
                    .fontWeight(700)
                if account.isBot {
                    Text("BOT")
                        .font(.caption)
                        .fontWeight(700)
                        .foregroundStyle(store.accentColor)
                }
                if account.isLocked {
                    Image(.lock).symbolStyle(.symbol(13)).foregroundStyle(Color(0x8E8E93))
                }
                if relationship?.followedBy == true {
                    Text("Follows you")
                        .font(.caption)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(store.accentColor.opacity(0.18), radius: 6)
                }
            }
            HStack(spacing: 10) {
                Text(account.handle).font(.caption).secondary()
                if !account.formattedJoinedDate.isEmpty {
                    Text("· \(account.formattedJoinedDate)").font(.caption).secondary()
                }
            }
        })
    }

    private func profileFieldsCard(isDark: Bool) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 6) {
            ForEach(account.fields, id: { $0.name }) { field in
                HStack(spacing: 8) {
                    Text(field.name)
                        .font(.caption)
                        .fontWeight(600)
                        .secondary()
                        .frame(width: 104, alignment: .leading)
                    Text(field.value)
                        .font(.caption)
                        .lineLimit(1)
                        .textSelection()
                    Spacer()
                    if field.isVerified {
                        Image(.checkCircle)
                            .symbolStyle(.symbol(13))
                            .foregroundStyle(Color(0x30D158))
                            .help("Verified link")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    field.isVerified
                        ? Color(0x30D158).opacity(isDark ? 0.14 : 0.10)
                        : Color.clear,
                    radius: 8
                )
            }
        }
        .padding(6)
        .border(Color(0x8E8E93).opacity(0.22), width: 1, radius: 10))
    }

    @ViewBuilder private var profileTabContent: some View {
        if store.profileTab == .media {
            let now = store.feed(.account(account.id, .media))
            if now.value.statuses.isEmpty { Text(now.isLoading ? "Loading…" : now.problem.isEmpty ? "No pictures or films yet." : now.problem).secondary().padding(14) }
            AccountMediaGridView(statuses: now.value.statuses, store: store)
        } else { PostsView(feed: .account(account.id, store.profileTab), empty: "No posts that you can see.", store: store) }
    }

    private func statItem(_ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(value).font(.body).fontWeight(650).monospacedDigit()
            Text(label).font(.caption).secondary()
        }
    }
}

/// The pictures and films that somebody has posted.
struct AccountMediaGridView: View {
    let statuses: [MastodonStatus], store: MasthainStore

    var body: some View {
        Grid(columnWidth: 190, spacing: 6) { ForEach(statuses.filter { !$0.attachments.isEmpty }) { tile($0, $0.attachments[0]) } }
    }

    private func tile(_ s: MastodonStatus, _ first: MastodonAttachment) -> some View {
        let isHidden = store.hidesMedia(s), label = first.altText.isEmpty ? "Picture" : first.altText
        return Button(label, action: { if isHidden { store.toggle(.media, s) } else { store.openLightbox(s.attachments) } }) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if !isHidden, let image = store.media.photo(first.displayImageURL)?.photo { MovingImage(image, label: label) }
                    else if let blur = store.blurs[first.blurHash] { Image(blur, label: label).scaledToFill() }
                    else { Color(0x2C2C2E).opacity(0.35) }
                }
                .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 190)
                .cornerRadius(10)
                HStack(spacing: 4) {
                    if isHidden { Image(.eyeOff).symbolStyle(.symbol(11).color(Color.white)) }
                    if first.kind == .gifv { Text("GIF") } else if first.kind == .video { Text(first.formattedDuration.isEmpty ? "Video" : first.formattedDuration) }
                    if s.attachments.count > 1 { Text("\(s.attachments.count)") }
                }
                .font(.caption)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black.opacity(isHidden || first.isPlayableVideo || s.attachments.count > 1 ? 0.68 : 0), radius: 6)
                .padding(6)
            }
        }
        .buttonStyle(.bare)
        .contextMenu {
            Button("Open Post", symbol: .chat) { store.openThread(s) }
            Button("Save to Downloads", symbol: .download) { Task { await store.save(first) } }
        }
    }
}
