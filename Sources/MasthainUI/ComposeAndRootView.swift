// ComposeAndRootView.swift — Rich Compose sheet (4-option polls, character Gauge, reply context),
// Server & OAuth Sign-In sheet, Filters sheet, Appearance & Media Settings sheet, live Loom accent/services bridge,
// floating glass Toasts, full-screen Media Lightbox overlay, and adaptive macOS/iPad/iPhone root.

import Loom
public import LoomViews
public import MasthainCore
import VectorSymbols

// MARK: - Live Loom Accent & Services Bridge

/// Lightweight `LoomViews.Primitive` synchronizing the user's live accent theme with `Loom.UI`
/// and binding `Loom.Services` (clipboard & external URL launching) with zero Apple framework imports.
private struct LoomUIBridge: Primitive {
    let accent: Color
    let onBindServices: (Services) -> Void

    func _make(_ box: Box, _ ui: inout UI) {
        ui.setAccent(accent)
        onBindServices(ui.services)
    }
}

// MARK: - Compose Sheet

private enum PollDurationOption: Int, CaseIterable, Hashable {
    case oneHour = 3600
    case sixHours = 21600
    case oneDay = 86400
    case threeDays = 259200
    case sevenDays = 604800

    var label: String {
        switch self {
        case .oneHour: "1 Hour"
        case .sixHours: "6 Hours"
        case .oneDay: "24 Hours"
        case .threeDays: "3 Days"
        case .sevenDays: "7 Days"
        }
    }
}

struct ComposeSheetView: View {
    let store: MasthainStore
    @State private var postText: String = ""
    @State private var useCW: Bool = false
    @State private var spoilerText: String = ""
    @State private var sensitive: Bool = false
    @State private var visibility: StatusVisibility = .public
    @State private var showPoll: Bool = false
    @State private var pollOptionCount: Int = 2
    @State private var pollOption1: String = ""
    @State private var pollOption2: String = ""
    @State private var pollOption3: String = ""
    @State private var pollOption4: String = ""
    @State private var pollDuration: PollDurationOption = .oneDay
    @State private var pollMultiple: Bool = false
    @State private var initialized: Bool = false

    @Environment({ $0.colorScheme }) private var colorScheme

    var body: AnyView {
        let count = HTMLToRichText.scalarCount(postText)
        let remaining = 500 - count
        let overLimit = remaining < 0
        let gaugeColor: Color = overLimit ? Color(0xFF3B30) : (remaining < 60 ? Color(0xFF9F0A) : store.accentColor)

        return AnyView(VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Cancel") {
                    store.composeReplyTarget = nil
                    store.composePrefillText = ""
                    store.showComposeSheet = false
                }
                .buttonStyle(.borderless)
                Spacer()
                Text(store.composeReplyTarget == nil ? "New Post" : "Reply")
                    .font(.heading)
                Spacer()
                Button(store.session.isSignedIn ? "Publish" : "Post Draft") {
                    let allOpts = [pollOption1, pollOption2, pollOption3, pollOption4]
                    let opts = showPoll ? Array(allOpts.prefix(pollOptionCount)) : []
                    store.publishPost(
                        text: postText,
                        spoilerText: useCW ? spoilerText : "",
                        visibility: visibility,
                        pollOptions: opts,
                        sensitive: sensitive || useCW,
                        pollExpiresIn: pollDuration.rawValue,
                        pollMultiple: pollMultiple
                    )
                }
                .buttonStyle(.prominent)
                .disabled(postText.isEmpty || overLimit)
            }

            if let target = store.composeReplyTarget {
                let excerpt = HTMLToRichText.convert(target.contentHTML, isDark: colorScheme == .dark).string
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        AvatarView(account: target.account, store: store, size: 22)
                        Text("Replying to \(target.account.effectiveName)")
                            .font(.caption)
                            .fontWeight(650)
                        Text(target.account.handle)
                            .font(.caption)
                            .secondary()
                    }
                    if !excerpt.isEmpty {
                        Text(excerpt)
                            .font(.caption)
                            .secondary()
                            .lineLimit(2)
                    }
                }
                .padding(10)
                .border(Color(0x8E8E93).opacity(0.24), width: 1, radius: 10)
            }

            if !store.session.isSignedIn {
                Text("Browsing \(store.session.instance) as guest — sign in with your account to publish live.")
                    .font(.caption)
                    .secondary()
            }

            if useCW {
                TextField("Content warning / spoiler summary…", text: $spoilerText)
            }

            TextField("What's on your mind?", text: $postText, isMultiline: true)
                .frame(minHeight: 130)

            if showPoll {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Poll Options").font(.caption).fontWeight(650).secondary()
                        Spacer()
                        Menu(pollDuration.label) {
                            ForEach(PollDurationOption.allCases, id: \.self) { opt in
                                Button(opt.label) { pollDuration = opt }
                            }
                        }
                        .font(.caption)
                    }

                    TextField("Option 1", text: $pollOption1)
                    TextField("Option 2", text: $pollOption2)
                    if pollOptionCount >= 3 { TextField("Option 3", text: $pollOption3) }
                    if pollOptionCount >= 4 { TextField("Option 4", text: $pollOption4) }

                    HStack(spacing: 10) {
                        if pollOptionCount < 4 {
                            Button("Add Choice", symbol: .plus) { pollOptionCount += 1 }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                        if pollOptionCount > 2 {
                            Button("Remove", symbol: .minus) { pollOptionCount -= 1 }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                        Spacer()
                        Toggle("Multiple choice", isOn: $pollMultiple)
                            .font(.caption)
                    }
                }
                .padding(10)
                .border(Color(0x8E8E93).opacity(0.25), width: 1, radius: 10)
            }

            HStack(spacing: 10) {
                Toggle("CW", isOn: $useCW)
                Toggle("Poll", isOn: $showPoll)
                Toggle("Sensitive", isOn: $sensitive)

                Menu(visibility.label) {
                    ForEach(StatusVisibility.allCases, id: \.self) { v in
                        Button(v.label) { visibility = v }
                    }
                }

                Spacer()

                Gauge("Characters", value: Double(min(count, 500)), in: 0...500) {
                    Text("\(remaining)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(overLimit ? Color(0xFF3B30) : Color(0x8E8E93))
                }
                .tint(gaugeColor)
                .lineWidth(3)
                .frame(width: 44, height: 44)
            }
        }
        .frame(width: 500)
        .onAppear {
            if !initialized {
                initialized = true
                if !store.composePrefillText.isEmpty {
                    postText = store.composePrefillText
                }
            }
        })
    }
}

// MARK: - Server & Account Sign-In Sheet

struct AccountConnectionSheet: View {
    let store: MasthainStore
    @State private var domainInput: String = ""
    @State private var tokenInput: String = ""
    @State private var showManualToken: Bool = false
    @State private var initialized: Bool = false

    var body: AnyView {
        let targetDomain = domainInput.isEmpty ? store.session.instance : domainInput

        return AnyView(VStack(alignment: .leading, spacing: 14) {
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
                        Button(host) { domainInput = host }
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
        })
    }
}

// MARK: - Appearance & Media Settings Sheet

struct AppearanceAndMediaSheetView: View {
    let store: MasthainStore

    var body: AnyView {
        let densityBinding = Binding<StatusDisplayDensity>(
            get: { store.displayDensity },
            set: { store.displayDensity = $0 }
        )
        let mediaModeBinding = Binding<MediaDisplayMode>(
            get: { store.mediaDisplayMode },
            set: { store.mediaDisplayMode = $0 }
        )

        return AnyView(VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Appearance & Media").font(.heading)
                Spacer()
                Button("Done") { store.showSettingsSheet = false }
                    .buttonStyle(.borderless)
            }

            // Live Accent Theme Palette
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Accent Theme").font(.caption).fontWeight(650).secondary()
                    Spacer()
                    Text(store.themePreset.description)
                        .font(.caption)
                        .foregroundStyle(store.accentColor)
                }

                HStack(spacing: 12) {
                    ForEach(MasthainThemePreset.allCases, id: \.self) { preset in
                        let selected = store.themePreset == preset
                        Button(preset.description, action: {
                            store.themePreset = preset
                            store.showToast("Theme: \(preset.description)", symbol: .wand)
                        }) {
                            ZStack {
                                Circle()
                                    .fill(Color(preset.accentHex))
                                    .frame(width: 30, height: 30)
                                if selected {
                                    Image(.check)
                                        .symbolStyle(.symbol(13).bold.color(Color.white))
                                }
                            }
                            .frame(width: 36, height: 36)
                            .border(selected ? Color(preset.accentHex) : Color.clear, width: 2, radius: 18)
                        }
                        .buttonStyle(.bare)
                        .help(preset.description)
                    }
                }
            }

            Divider()

            // Timeline Density
            VStack(alignment: .leading, spacing: 6) {
                Text("Timeline Density").font(.caption).fontWeight(650).secondary()
                Picker("Timeline Density", selection: densityBinding, options: StatusDisplayDensity.allCases)
            }

            Divider()

            // Media & Video Playback Controls
            VStack(alignment: .leading, spacing: 10) {
                Text("Media & Playback").font(.caption).fontWeight(650).secondary()
                Picker("Media Visibility", selection: mediaModeBinding, options: MediaDisplayMode.allCases)
                Toggle("Auto-play GIFs (GIFV) inline", isOn: store.$autoPlayGIFs)
                Toggle("Auto-play videos inline", isOn: store.$autoPlayVideos)
                Toggle("Start inline videos muted", isOn: store.$muteVideosByDefault)
                Toggle("Show ALT description badges", isOn: store.$showAltBadges)
            }
        }
        .frame(width: 460))
    }
}

// MARK: - Filters Sheet

struct FiltersSheetView: View {
    let store: MasthainStore
    @State private var keywordInput: String = ""
    @State private var hideMode: Bool = false

    var body: AnyView {
        AnyView(VStack(alignment: .leading, spacing: 14) {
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
        .frame(width: 420))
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
                .frame(maxWidth: 700, alignment: .topLeading)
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
    @export(interface)
    public init() {
        _store = State(wrappedValue: MasthainStore())
    }

    /// Creates the root interface backed by a preconfigured ``MasthainStore`` (for verification/tests).
    @export(interface)
    public init(store: MasthainStore) {
        _store = State(wrappedValue: store)
    }

    @export(interface)
    public var body: AnyView {
        let base = AnyView(ZStack {
            LoomUIBridge(accent: store.accentColor) { services in
                store.bindServices(services)
            }

            if isNarrow {
                narrowLayout
            } else {
                wideLayout
            }

            if store.showLightbox {
                MediaLightboxOverlay(store: store)
            }
        }
        .toasts(store.$toasts, seconds: 3.5)
        .sheet("Compose", isPresented: store.$showComposeSheet) {
            ComposeSheetView(store: store)
        }
        .sheet("Account", isPresented: store.$showAccountSheet) {
            AccountConnectionSheet(store: store)
        }
        .sheet("Filters", isPresented: store.$showFiltersSheet) {
            FiltersSheetView(store: store)
        }
        .sheet("Appearance", isPresented: store.$showSettingsSheet) {
            AppearanceAndMediaSheetView(store: store)
        }
        .alert(
            "Image Description",
            isPresented: Binding(
                get: { store.activeAltText != nil },
                set: { if !$0 { store.activeAltText = nil } }
            ),
            message: store.activeAltText ?? ""
        ) {
            if let alt = store.activeAltText {
                Button("Copy", symbol: .copy) {
                    store.copyToClipboard(alt, feedback: "Copied alt text")
                    store.activeAltText = nil
                }
            }
            Button("Close") { store.activeAltText = nil }
        })

        if store.runsBackgroundTasks {
            return AnyView(
                base
                    .task {
                        await store.bootstrapIfNeeded()
                    }
                    .task(id: store.workSeq) {
                        await store.processPendingWork()
                    }
                    .task(id: store.mediaQueueSeq) {
                        await store.processMediaQueue()
                    }
                    .task(id: store.videoQueueSeq) {
                        await store.processVideoQueue()
                    }
            )
        }
        return base
    }

    private var wideLayout: AnyView {
        let selectionBinding = Binding<MasthainDestination?>(
            get: { store.destination },
            set: { if let next = $0 { store.selectDestination(next) } }
        )

        return AnyView(NavigationSplitView(selection: selectionBinding) {
            VStack(alignment: .leading, spacing: 6) {
                // Brand + Account Switcher Header
                Button(action: { store.showAccountSheet = true }) {
                    HStack(spacing: 10) {
                        if let signedIn = store.signedInAccount {
                            AvatarView(account: signedIn, store: store, size: 32)
                        } else {
                            ZStack {
                                Circle().fill(store.accentColor).frame(width: 32, height: 32)
                                Image(.globe).symbolStyle(.symbol(16).color(Color.white))
                            }
                            .frame(width: 32, height: 32)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Masthain")
                                .font(.heading)
                                .fontWeight(700)
                            Text(store.signedInAccount?.handle ?? store.session.instance)
                                .font(.caption)
                                .secondary()
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.bare)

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

                Button("Appearance", symbol: .gear) {
                    store.showSettingsSheet = true
                }
                .buttonStyle(.borderless)

                Button("Filters", symbol: .sliders) {
                    store.showFiltersSheet = true
                }
                .buttonStyle(.borderless)

                Button("New Post", symbol: .compose) {
                    store.composeReplyTarget = nil
                    store.composePrefillText = ""
                    store.showComposeSheet = true
                }
                .buttonStyle(.prominent)
                .keyboardShortcut(.command("n"))
            }
        } detail: { _ in
            activeDetailView
        })
    }

    private var narrowLayout: AnyView {
        AnyView(ZStack(alignment: .bottomTrailing) {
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
                store.composePrefillText = ""
                store.showComposeSheet = true
            }
            .buttonStyle(.prominent)
            .padding(.trailing, 18)
            .padding(.bottom, 74)
        })
    }

    private var activeDetailView: AnyView {
        if let top = store.detailStack.last {
            switch top {
            case .thread(let st):
                return AnyView(ThreadDetailView(focalStatus: st, store: store))
            case .account(let acct):
                return AnyView(AccountProfileView(account: acct, store: store))
            }
        } else {
            switch store.destination ?? .local {
            case .home, .local, .federated, .trending, .bookmarks:
                return AnyView(TimelineFeedView(store: store))
            case .explore:
                return AnyView(ExploreScreenView(store: store))
            case .notifications:
                return AnyView(NotificationsScreenView(store: store))
            case .profile:
                return AnyView(MyProfileView(store: store))
            }
        }
    }

    private func activeDetailOrFeed(_ fallback: MasthainDestination) -> AnyView {
        if let top = store.detailStack.last {
            switch top {
            case .thread(let st):
                return AnyView(ThreadDetailView(focalStatus: st, store: store))
            case .account(let acct):
                return AnyView(AccountProfileView(account: acct, store: store))
            }
        } else {
            return AnyView(TimelineFeedView(store: store))
        }
    }
}
