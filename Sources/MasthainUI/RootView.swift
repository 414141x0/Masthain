// The whole app: a sidebar where there is room for it, and tabs where there isn't.

import Loom
public import LoomViews
import MasthainCore
import VectorSymbols
import _Concurrency

/// Gives the store what only the interface can do, and the interface its colour.
private struct Bridge: Primitive {
    let store: MasthainStore, accent: Color
    func _make(_ box: Box, _ ui: inout UI) { ui.setAccent(accent); store.services = ui.services }
}

/// Everything there is of Masthain.
public struct MasthainRootView: View {
    @Environment({ $0.isNarrow }) private var isNarrow
    private let store: MasthainStore

    /// - Parameter store: Has to be kept by whoever makes this.
    public init(store: MasthainStore) { self.store = store }

    public var body: some View {
        ZStack {
            Bridge(store: store, accent: store.accentColor)
            if isNarrow { tabs } else { split }
            if !store.lightboxAttachments.isEmpty { MediaLightboxOverlay(store: store) }
        }
        .task { await store.begin() }
        .toasts(store.$toasts)
        .sheet("Compose", isPresented: Binding(get: { store.draft != nil }, set: { if !$0 { store.draft = nil } })) {
            if let d = store.draft { ComposeSheetView(d, store: store) }
        }
        .sheet("Account", isPresented: store.$showAccountSheet) { AccountSheetView(store: store) }
        .sheet("Filters", isPresented: store.$showFiltersSheet) { FiltersSheetView(store: store) }
        .sheet("Appearance", isPresented: store.$showSettingsSheet) { AppearanceSheetView(store: store) }
        .alert("Description", isPresented: Binding(get: { store.activeAltText != nil }, set: { if !$0 { store.activeAltText = nil } }), message: store.activeAltText ?? "") {
            Button("Copy", symbol: .copy) { if let t = store.activeAltText { store.copy(t, "Copied the description") }; store.activeAltText = nil }
            Button("Close") { store.activeAltText = nil }
        }
    }

    private var place: Binding<MasthainDestination?> { Binding(get: { store.destination }, set: { if let d = $0 { store.go(to: d) } }) }

    private var split: some View {
        NavigationSplitView(selection: place) {
            VStack(alignment: .leading, spacing: 6) {
                account
                if store.session.isSignedIn { item(.home) }
                item(.local); item(.federated); item(.trending)
                Divider().padding(.vertical, 4)
                item(.explore)
                if store.session.isSignedIn { item(.notifications); item(.bookmarks) }
                item(.profile)
                Spacer()
                Button("Appearance", symbol: .gear) { store.showSettingsSheet = true }.buttonStyle(.borderless)
                Button("Filters", symbol: .sliders) { store.showFiltersSheet = true }.buttonStyle(.borderless)
                Button("New Post", symbol: .compose) { store.compose() }.buttonStyle(.prominent).keyboardShortcut(.command("n"))
            }
        } detail: { _ in content(store.destination) }
    }
    private func item(_ d: MasthainDestination) -> some View {
        SidebarItem(d.title, symbol: d.symbol, value: d, badge: d == .notifications ? store.unread : 0, selection: place)
    }
    private var account: some View {
        Button(action: { store.showAccountSheet = true }) {
            HStack(spacing: 10) {
                if let me = store.signedInAccount { AvatarView(account: me, store: store, size: 32) } else {
                    ZStack {
                        Circle().fill(store.accentColor).frame(width: 32, height: 32)
                        Image(.globe).symbolStyle(.symbol(16).color(Color.white))
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.signedInAccount?.effectiveName ?? "Masthain").font(.heading).lineLimit(1)
                    Text(store.session.instance).font(.caption).secondary().lineLimit(1)
                }
                Spacer()
            }
            .padding(8)
        }
        .buttonStyle(.bare)
        .help("Server & Account")
    }

    private var first: MasthainDestination { store.session.isSignedIn ? .home : .local }
    private var tabs: some View {
        // All timelines are behind the first one.
        let tab = Binding<MasthainDestination?>(get: { store.destination.timeline == nil ? store.destination : first }, set: { if let d = $0 { store.go(to: d) } })
        return TabView {
            Tab(first.title, symbol: .house, value: first, selection: tab) { narrow(store.destination.timeline == nil ? first : store.destination) }
            Tab("Explore", symbol: .search, value: MasthainDestination.explore, selection: tab) { narrow(.explore) }
            Tab("Notifications", symbol: .bell, value: MasthainDestination.notifications, badge: store.unread, selection: tab) { narrow(.notifications) }
            Tab("Profile", symbol: .person, value: MasthainDestination.profile, selection: tab) { narrow(.profile) }
        }
    }
    private func narrow(_ d: MasthainDestination) -> some View {
        ZStack(alignment: .bottomTrailing) {
            content(d)
            Button("New Post", symbol: .compose) { store.compose() }.titles(false).buttonStyle(.prominent).padding(.trailing, 18).padding(.bottom, 74)
        }
    }

    /// What is at a place, or what somebody has opened there last.
    @ViewBuilder private func content(_ d: MasthainDestination) -> some View {
        switch d == store.destination ? store.detailStack.last : nil {
        case .thread(let s): ThreadDetailView(status: s, store: store)
        case .account(let a): AccountProfileView(account: a, store: store)
        case nil:
            switch d {
            case .explore: ExploreScreenView(store: store)
            case .notifications: NotificationsScreenView(store: store)
            case .profile:
                if let me = store.signedInAccount { AccountProfileView(account: me, store: store, showBackButton: false) } else {
                    SignInCard(title: "Profile", text: "Sign in to see your profile, your home timeline and your notifications, and to post.", store: store)
                }
            default: TimelineFeedView(store: store)
            }
        }
    }
}

/// Stands where there would be something for somebody who is signed in.
struct SignInCard: View {
    let title: String, text: String, store: MasthainStore
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title).fontWeight(700).padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Text(text)
                Button("Sign In") { store.showAccountSheet = true }.buttonStyle(.prominent)
            }
            .padding(20)
            .glass(radius: 14)
            .padding(20)
            Spacer()
        }
    }
}
