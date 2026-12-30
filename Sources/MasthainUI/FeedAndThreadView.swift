// FeedAndThreadView.swift — Live Mastodon timeline feed, thread conversation view with visual
// connector rails, and account profile view with Follow button and 3-column media grid.

import Loom
import LoomViews
import MasthainCore
import VectorSymbols

/// Scrollable Mastodon timeline column with centered reading measure, density/theme access, refresh, and pagination.
struct TimelineFeedView: View {
    let store: MasthainStore

    var body: AnyView {
        let posts = store.visibleStatuses
        let title = store.activeHashtag.map { "#\($0)" } ?? (store.destination?.title ?? "Local")
        let cardSpacing: Float = store.displayDensity == .compact ? 8 : 12

        return AnyView(VStack(alignment: .leading, spacing: 0) {
            // Top bar
            HStack(spacing: 10) {
                Text(title)
                    .font(.title)
                    .fontWeight(700)

                if store.activeHashtag != nil {
                    Button("Clear", symbol: .cross) { store.clearHashtag() }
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

                Button("Appearance", symbol: .gear) {
                    store.showSettingsSheet = true
                }
                .titles(false)
                .buttonStyle(.borderless)
                .help("Appearance & Media Settings")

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
                VStack(alignment: .leading, spacing: cardSpacing) {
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
                            .padding(.vertical, 10)
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .topLeading)
                .padding(20)
            }
        })
    }
}

/// Live conversation thread view with visual vertical connector rails linking ancestors, focal post, and replies.
struct ThreadDetailView: View {
    let focalStatus: MastodonStatus
    let store: MasthainStore
    @State private var quickReply: String = ""

    var body: AnyView {
        AnyView(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button("Back", symbol: .chevronBack) { store.popDetail() }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.command("["))
                Text("Thread").font(.heading)
                Spacer()
                if !focalStatus.url.isEmpty {
                    Button("Open in Browser", symbol: .arrowOut) {
                        store.openExternalURL(focalStatus.url)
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
                    if !store.threadContext.ancestors.isEmpty {
                        Text("Conversation")
                            .font(.caption)
                            .fontWeight(650)
                            .secondary()
                            .padding(.bottom, 8)

                        ForEach(store.threadContext.ancestors) { anc in
                            StatusCardView(status: anc, store: store)
                            threadConnectorRail
                        }
                    }

                    // Emphasized focal post
                    StatusCardView(status: focalStatus, store: store, isDetailView: true)
                        .border(store.accentColor.opacity(0.32), width: 1.5, radius: 14)

                    // Inline quick reply bar
                    HStack(spacing: 8) {
                        TextField("Reply to \(focalStatus.account.handle)…", text: $quickReply)
                            .onSubmit { sendQuickReply() }
                        Button("Expand", symbol: .compose) {
                            store.beginReply(to: focalStatus)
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

                    if store.threadLoading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading replies…").font(.caption).secondary()
                        }
                        .padding(14)
                    } else if !store.threadContext.descendants.isEmpty {
                        Text("Replies (\(store.threadContext.descendants.count))")
                            .font(.caption)
                            .fontWeight(650)
                            .secondary()
                            .padding(.top, 14)
                            .padding(.bottom, 8)

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(store.threadContext.descendants) { reply in
                                StatusCardView(status: reply, store: store)
                            }
                        }
                    } else {
                        Text("No replies yet.")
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
}

/// Live Mastodon account profile view with zoomable header/avatar, Follow button, verified metadata fields,
/// and segmented Posts / Replies / 3-column Media Grid tabs.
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
                    store.copyToClipboard(account.handle, feedback: "Copied \(account.handle)")
                }
                if !account.url.isEmpty {
                    Button("Copy Profile Link", symbol: .link) {
                        store.copyToClipboard(account.url, feedback: "Copied profile link")
                    }
                    Button("Open in Browser", symbol: .arrowOut) {
                        store.openExternalURL(account.url)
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
        let headerPhoto = store.remotePhoto(for: account.headerURL)
        let headerFallback = store.blurHashPhoto(for: account.headerBlurHash.string, width: 48, height: 18)
        let isOwnProfile = store.signedInAccount?.id == account.id

        return AnyView(VStack(alignment: .leading, spacing: 12) {
            profileBanner(isDark: isDark, headerPhoto: headerPhoto, headerFallback: headerFallback, isOwnProfile: isOwnProfile, relationship: relationship)
            profileIdentity(relationship: relationship)
            if !bio.string.isEmpty {
                Text(bio)
                    .font(.body)
                    .textSelection()
                    .onOpenLink { store.handleLinkTap($0) }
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
        headerFallback: Photo?,
        isOwnProfile: Bool,
        relationship: AccountRelationship?
    ) -> AnyView {
        AnyView(ZStack(alignment: .bottomLeading) {
            if let header = headerPhoto ?? headerFallback {
                Image(header, label: "Profile header")
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 160)
                    .cornerRadius(12)
                    .onTapGesture {
                        if !account.headerURL.isEmpty {
                            store.openSingleImageLightbox(url: account.headerURL, title: "\(account.effectiveName) header")
                        }
                    }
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
                        store.openSingleImageLightbox(url: account.avatarURL, title: account.effectiveName)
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
            ForEach(account.fields, id: \.name) { field in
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

    private var profileTabContent: AnyView {
        if store.profileTab == .media {
            if store.profileMediaLoading {
                return AnyView(HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading media gallery…").font(.caption).secondary()
                }
                .padding(14))
            } else if store.profileMediaStatuses.isEmpty {
                return AnyView(Text("No media posts yet.")
                    .font(.caption)
                    .secondary()
                    .padding(14))
            } else {
                return AnyView(AccountMediaGridView(statuses: store.profileMediaStatuses, store: store))
            }
        } else {
            if store.profileLoading {
                return AnyView(HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading posts…").font(.caption).secondary()
                }
                .padding(14))
            } else if store.profileStatuses.isEmpty {
                return AnyView(Text("No public posts found.")
                    .font(.caption)
                    .secondary()
                    .padding(14))
            } else {
                return AnyView(VStack(alignment: .leading, spacing: 12) {
                    ForEach(store.profileStatuses) { st in
                        StatusCardView(status: st, store: store)
                    }
                })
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

/// Three-column square media grid for Account Profile Media tab, tapping opens the full-screen Lightbox.
struct AccountMediaGridView: View {
    let statuses: [MastodonStatus]
    let store: MasthainStore

    var body: AnyView {
        let withMedia = statuses.filter { !$0.attachments.isEmpty }
        return AnyView(Grid(columnWidth: 190, spacing: 6) {
            ForEach(withMedia) { st in
                if let first = st.attachments.first {
                    let asset = store.remoteAsset(for: first.displayImageURL)
                    let blur = store.blurHashPhoto(for: first.blurHash.string, width: 32, height: 32)
                    let hidden = store.shouldHideMedia(for: st)

                    ZStack(alignment: .topTrailing) {
                        if hidden, let blur {
                            Image(blur, label: "Sensitive media")
                                .scaledToFill()
                                .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 190)
                                .cornerRadius(10)
                        } else if let asset {
                            DecodedAssetImageView(
                                asset: asset,
                                label: first.altText.isEmpty ? "Media post" : first.altText,
                                scaledToFill: true
                            )
                            .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 190)
                            .cornerRadius(10)
                        } else if let blur {
                            Image(blur, label: "Loading media")
                                .scaledToFill()
                                .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 190)
                                .cornerRadius(10)
                        } else {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color(0x2C2C2E).opacity(0.35))
                                .frame(height: 190)
                        }

                        // Badges
                        HStack(spacing: 4) {
                            if hidden {
                                Image(.eyeOff)
                                    .symbolStyle(.symbol(11).color(Color.white))
                                    .padding(5)
                                    .background(Color.black.opacity(0.68), radius: 6)
                            }
                            if first.kind == .video || first.kind == .gifv {
                                Text(first.kind == .gifv ? "GIF" : (first.formattedDuration.isEmpty ? "VIDEO" : first.formattedDuration))
                                    .font(.caption)
                                    .fontWeight(700)
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.68), radius: 6)
                            } else if st.attachments.count > 1 {
                                Text("\(st.attachments.count)")
                                    .font(.caption)
                                    .fontWeight(700)
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.68), radius: 6)
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: 190)
                    .border(Color(0x8E8E93).opacity(0.20), width: 1, radius: 10)
                    .onTapGesture {
                        store.openLightbox(attachments: st.attachments, startIndex: 0)
                    }
                    .contextMenu {
                        Button("Open Full Screen", symbol: .expand) {
                            store.openLightbox(attachments: st.attachments, startIndex: 0)
                        }
                        Button("View Parent Post", symbol: .chat) {
                            store.openThread(st)
                        }
                        Button("Save to Downloads", symbol: .download) {
                            store.saveAttachmentToDownloads(first)
                        }
                    }
                }
            }
        })
    }
}
