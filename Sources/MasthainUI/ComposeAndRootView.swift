// ComposeAndRootView.swift — Compose sheet, Server & Token Sign-In sheet, Filters sheet,
// and adaptive macOS/iPad NavigationSplitView + iPhone TabView root.

import Loom
public import LoomViews
public import MasthainCore
import VectorSymbols

// MARK: - Compose Sheet

struct ComposeSheetView: View {
    let store: MasthainStore
    @State private var postText: String = ""
    @State private var useCW: Bool = false
    @State private var spoilerText: String = ""
    @State private var visibility: StatusVisibility = .public
    @State private var showPoll: Bool = false
    @State private var pollOption1: String = ""
    @State private var pollOption2: String = ""

    var body: some View {
        let count = HTMLToRichText.scalarCount(postText)
        let remaining = 500 - count
        let overLimit = remaining < 0

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Cancel") {
                    store.composeReplyTarget = nil
                    store.showComposeSheet = false
                }
                .buttonStyle(.borderless)
                Spacer()
                Text(store.composeReplyTarget == nil ? "New Post" : "Reply")
                    .font(.heading)
                Spacer()
                Button(store.session.isSignedIn ? "Publish" : "Post Draft") {
                    let opts = showPoll ? [pollOption1, pollOption2] : []
                    store.publishPost(
                        text: postText,
                        spoilerText: useCW ? spoilerText : "",
                        visibility: visibility,
                        pollOptions: opts
                    )
                }
                .buttonStyle(.prominent)
                .disabled(postText.isEmpty || overLimit)
            }

            if let target = store.composeReplyTarget {
                Text("Replying to \(target.account.handle)")
                    .font(.caption)
                    .secondary()
            }

            if !store.session.isSignedIn {
                Text("Browsing \(store.session.instance) as guest — sign in with your account to publish live.")
                    .font(.caption)
                    .secondary()
            }

            if useCW {
                TextField("Content warning…", text: $spoilerText)
            }

            TextField("What's on your mind?", text: $postText, isMultiline: true)
                .frame(minHeight: 120)

            if showPoll {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Poll Options").font(.caption).secondary()
                    TextField("Option 1", text: $pollOption1)
                    TextField("Option 2", text: $pollOption2)
                }
                .padding(10)
                .border(Color(0x8E8E93).opacity(0.25), width: 1, radius: 10)
            }

            HStack(spacing: 12) {
                Toggle("CW", isOn: $useCW)
                Toggle("Poll", isOn: $showPoll)

                Menu(visibility.label) {
                    ForEach(StatusVisibility.allCases, id: \.self) { v in
                        Button(v.label) { visibility = v }
                    }
                }

                Spacer()

                Text("\(remaining)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(overLimit ? Color(0xFF3B30) : Color(0x8E8E93))
            }
        }
        .frame(width: 460)
    }
}

// MARK: - Server & Account Sign-In Sheet

struct AccountConnectionSheet: View {
    let store: MasthainStore
    @State private var domainInput: String = ""
    @State private var tokenInput: String = ""
    @State private var showManualToken: Bool = false
    @State private var initialized: Bool = false

    var body: some View {
        let targetDomain = domainInput.isEmpty ? store.session.instance : domainInput

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Server & Account").font(.heading)
                Spacer()
                Button("Done") { store.showAccountSheet = false }
                    .buttonStyle(.borderless)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Popular Servers").font(.caption).secondary()
                HStack(spacing: 6) {
                    ForEach(featuredInstances, id: \.self) { host in
                        Button(host) {
                            domainInput = host
                        }
                        .buttonStyle(targetDomain == host ? .prominent : .plain)
                        .font(.caption)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Mastodon Server").font(.caption).secondary()
                TextField("e.g. iosdev.space or mastodon.social", text: $domainInput)
            }

            // Primary one-click OAuth 2.0 browser sign-in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button(store.isVerifyingAuth ? "Waiting for Browser…" : "Sign In in Browser") {
                        store.triggerOAuthSignIn(instance: targetDomain)
                    }
                    .buttonStyle(.prominent)
                    .disabled(store.isVerifyingAuth)

                    Button("Browse Publicly") {
                        store.triggerConnect(instance: targetDomain, accessToken: "")
                    }
                    .disabled(store.isVerifyingAuth)

                    Spacer()

                    if store.session.isSignedIn {
                        Button("Sign Out") { store.signOut() }
                    }
                }

                Text("Opens \(targetDomain) in your browser using OAuth 2.0 over Masthain's pure Embedded Swift TLS 1.3 stack — no manual token needed.")
                    .font(.caption)
                    .secondary()
            }

            Divider()

            Toggle("Use personal access token instead (advanced)", isOn: $showManualToken)
                .font(.caption)

            if showManualToken {
                VStack(alignment: .leading, spacing: 6) {
                    SecureField("Paste personal access token", text: $tokenInput)
                    HStack {
                        Text("Optional fallback if you already generated a token.")
                            .font(.caption)
                            .secondary()
                        Spacer()
                        Button("Verify Token") {
                            store.triggerConnect(instance: targetDomain, accessToken: tokenInput)
                        }
                        .disabled(store.isVerifyingAuth || tokenInput.isEmpty)
                    }
                }
            }

            if !store.authFeedback.isEmpty {
                Text(store.authFeedback)
                    .font(.caption)
                    .foregroundStyle(Color(0xFF9F0A))
            }
        }
        .frame(width: 500)
        .onAppear {
            if !initialized {
                initialized = true
                domainInput = store.session.instance
                tokenInput = store.session.accessToken
            }
        }
    }
}

// MARK: - Filters Sheet

struct FiltersSheetView: View {
    let store: MasthainStore
    @State private var keywordInput: String = ""
    @State private var hideMode: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Timeline Filters").font(.heading)
                Spacer()
                Button("Done") { store.showFiltersSheet = false }
                    .buttonStyle(.borderless)
            }

            Toggle("Hide Boosts", isOn: Binding(get: { store.hideBoosts }, set: { store.hideBoosts = $0 }))
            Toggle("Hide Replies", isOn: Binding(get: { store.hideReplies }, set: { store.hideReplies = $0 }))

            Divider()

            HStack(spacing: 8) {
                TextField("Mute keyword…", text: $keywordInput)
                Toggle("Hide", isOn: $hideMode)
                Button("Add") {
                    let kw = keywordInput
                    guard !kw.isEmpty else { return }
                    store.addFilterRule(title: kw, keyword: kw, action: hideMode ? .hide : .warn)
                    keywordInput = ""
                }
                .buttonStyle(.prominent)
                .disabled(keywordInput.isEmpty)
            }

            if !store.filterRules.isEmpty {
                VStack(spacing: 6) {
                    ForEach(store.filterRules) { rule in
                        HStack {
                            Text(rule.keyword.string).font(.body)
                            Text(rule.action == .hide ? "Hide" : "Warn").font(.caption).secondary()
                            Spacer()
                            Button("Remove") { store.removeFilterRule(id: rule.id) }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                        .padding(8)
                        .border(Color(0x8E8E93).opacity(0.22), width: 1, radius: 8)
                    }
                }
            }
        }
        .frame(width: 420)
    }
}

// MARK: - Signed-In Profile Tab Wrapper

struct MyProfileView: View {
    let store: MasthainStore

    var body: some View {
        if let account = store.signedInAccount {
            AccountProfileView(account: account, store: store, showBackButton: false)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Profile").font(.title).fontWeight(700)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Connect your Mastodon account")
                        .font(.heading)
                    Text("You are currently browsing \(store.session.instance) publicly. Sign in via your browser to view your profile, home feed, and notifications, and to post live.")
                        .font(.body)
                        .secondary()
                    Button("Server & Sign In") { store.showAccountSheet = true }
                        .buttonStyle(.prominent)
                }
                .padding(20)
                .glass(radius: 14)
                .frame(maxWidth: 680, alignment: .topLeading)
                .padding(20)
                Spacer()
            }
        }
    }
}

// MARK: - Adaptive Masthain Root View (macOS / iPad NavigationSplitView + iPhone TabView)

/// Adaptive root interface for Masthain across macOS, iPadOS, and iOS.
public struct MasthainRootView: View {
    @Environment({ $0.isNarrow }) private var isNarrow
    @State private var store: MasthainStore

    /// Creates the live-connected Masthain root interface.
    public init() {
        _store = State(wrappedValue: MasthainStore())
    }

    /// Creates the root interface backed by a preconfigured ``MasthainStore`` (for verification/tests).
    public init(store: MasthainStore) {
        _store = State(wrappedValue: store)
    }

    public var body: some View {
        ZStack {
            if isNarrow {
                narrowLayout
            } else {
                wideLayout
            }
        }
        .task {
            await store.bootstrapIfNeeded()
        }
        .task(id: store.workSeq) {
            await store.processPendingWork()
        }
        .task(id: store.mediaQueueSeq) {
            await store.processMediaQueue()
        }
        .sheet("Compose", isPresented: store.$showComposeSheet) {
            ComposeSheetView(store: store)
        }
        .sheet("Account", isPresented: store.$showAccountSheet) {
            AccountConnectionSheet(store: store)
        }
        .sheet("Filters", isPresented: store.$showFiltersSheet) {
            FiltersSheetView(store: store)
        }
        .alert(
            "Image Description",
            isPresented: Binding(
                get: { store.activeAltText != nil },
                set: { if !$0 { store.activeAltText = nil } }
            ),
            message: store.activeAltText ?? ""
        ) {
            Button("Close") { store.activeAltText = nil }
        }
    }

    private var wideLayout: some View {
        let selectionBinding = Binding<MasthainDestination?>(
            get: { store.destination },
            set: { if let next = $0 { store.selectDestination(next) } }
        )

        return NavigationSplitView(selection: selectionBinding) {
            VStack(alignment: .leading, spacing: 6) {
                // Brand + Server header
                VStack(alignment: .leading, spacing: 2) {
                    Text("Masthain")
                        .font(.heading)
                        .fontWeight(700)
                    Button(store.signedInAccount?.handle ?? store.session.instance) {
                        store.showAccountSheet = true
                    }
                    .buttonStyle(.bare)
                    .font(.caption)
                    .foregroundStyle(Color(0x8E8E93))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)

                if store.session.isSignedIn {
                    SidebarItem("Home", symbol: .house, value: MasthainDestination.home, selection: selectionBinding)
                }
                SidebarItem("Local", symbol: .people, value: MasthainDestination.local, selection: selectionBinding)
                SidebarItem("Federated", symbol: .globe, value: MasthainDestination.federated, selection: selectionBinding)
                SidebarItem("Trending", symbol: .bolt, value: MasthainDestination.trending, selection: selectionBinding)

                Divider().padding(.vertical, 4)

                SidebarItem("Explore", symbol: .search, value: MasthainDestination.explore, selection: selectionBinding)
                SidebarItem("Notifications", symbol: .bell, value: MasthainDestination.notifications, badge: store.notifications.count, selection: selectionBinding)
                SidebarItem("Bookmarks", symbol: .bookmark, value: MasthainDestination.bookmarks, selection: selectionBinding)
                SidebarItem("Profile", symbol: .person, value: MasthainDestination.profile, selection: selectionBinding)

                Spacer()

                Button("Filters", symbol: .sliders) {
                    store.showFiltersSheet = true
                }
                .buttonStyle(.borderless)

                Button("New Post", symbol: .compose) {
                    store.composeReplyTarget = nil
                    store.showComposeSheet = true
                }
                .buttonStyle(.prominent)
                .keyboardShortcut(.command("n"))
            }
        } detail: { _ in
            activeDetailView
        }
    }

    private var narrowLayout: some View {
        ZStack(alignment: .bottomTrailing) {
            TabView {
                Tab("Timeline", symbol: .house) {
                    activeDetailOrFeed(.local)
                }
                Tab("Explore", symbol: .search) {
                    ExploreScreenView(store: store)
                }
                Tab("Alerts", symbol: .bell, badge: store.notifications.count) {
                    NotificationsScreenView(store: store)
                }
                Tab("Profile", symbol: .person) {
                    MyProfileView(store: store)
                }
            }

            Button("New Post", symbol: .compose) {
                store.composeReplyTarget = nil
                store.showComposeSheet = true
            }
            .buttonStyle(.prominent)
            .padding(.trailing, 18)
            .padding(.bottom, 74)
        }
    }

    @ViewBuilder
    private var activeDetailView: some View {
        if let top = store.detailStack.last {
            switch top {
            case .thread(let st):
                ThreadDetailView(focalStatus: st, store: store)
            case .account(let acct):
                AccountProfileView(account: acct, store: store)
            }
        } else {
            switch store.destination ?? .local {
            case .home, .local, .federated, .trending, .bookmarks:
                TimelineFeedView(store: store)
            case .explore:
                ExploreScreenView(store: store)
            case .notifications:
                NotificationsScreenView(store: store)
            case .profile:
                MyProfileView(store: store)
            }
        }
    }

    @ViewBuilder
    private func activeDetailOrFeed(_ fallback: MasthainDestination) -> some View {
        if let top = store.detailStack.last {
            switch top {
            case .thread(let st):
                ThreadDetailView(focalStatus: st, store: store)
            case .account(let acct):
                AccountProfileView(account: acct, store: store)
            }
        } else {
            TimelineFeedView(store: store)
        }
    }
}
