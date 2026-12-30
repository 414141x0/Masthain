// What comes over the timelines: writing, servers, filters and looks.

import Loom
import LoomViews
import MasthainCore
import VectorSymbols
import _Concurrency

private struct SheetTitle: View {
    let title: String, close: () -> Void
    var body: some View {
        HStack {
            Text(title).font(.heading)
            Spacer()
            Button("Done", action: close).buttonStyle(.borderless)
        }
    }
}

/// Writes a post.
struct ComposeSheetView: View {
    let store: MasthainStore
    @State private var draft: PostDraft
    @State private var hasWarning: Bool

    init(_ draft: PostDraft, store: MasthainStore) {
        self.store = store
        _draft = State(wrappedValue: draft); _hasWarning = State(wrappedValue: !draft.spoilerText.isEmpty)
    }

    private static let durations = [(3600, "1 Hour"), (21_600, "6 Hours"), (86_400, "1 Day"), (259_200, "3 Days"), (604_800, "7 Days")]

    /// What is posted: a warning that was put away again isn't.
    private var finished: PostDraft {
        var d = draft
        if !hasWarning { d.spoilerText = "" }
        return d
    }

    var body: some View {
        let left = store.longestPost - finished.length
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Cancel") { store.draft = nil }.buttonStyle(.borderless)
                Spacer()
                Text(draft.replyTo == nil ? "New Post" : "Reply").font(.heading)
                Spacer()
                Button(store.isPosting ? "Posting…" : "Post") { Task { await store.post(finished) } }
                    .buttonStyle(.prominent)
                    .keyboardShortcut(KeyChord(.enter, .command))
                    .disabled(draft.text.isEmpty || left < 0 || store.isPosting)
            }
            if !store.postProblem.isEmpty { Label(store.postProblem, symbol: .warning).foregroundStyle(Color(0xFF9F0A)) }
            if let to = draft.replyTo { answered(to) }
            if hasWarning { TextField("What to warn of", text: $draft.part(id: "warning", get: { $0.spoilerText }, set: { $0.spoilerText = $1 })) }
            TextField("What's on your mind?", text: $draft.part(id: "text", get: { $0.text }, set: { $0.text = $1 }), isMultiline: true).frame(minHeight: 130)
            if !draft.pollOptions.isEmpty { poll }
            HStack(spacing: 10) {
                Toggle("Warning", isOn: $hasWarning)
                Toggle("Poll", isOn: Binding(get: { !draft.pollOptions.isEmpty }, set: { draft.pollOptions = $0 ? ["", ""] : [] }))
                Menu(draft.visibility.label) { ForEach(StatusVisibility.allCases, id: { $0 }) { v in Button(v.label) { draft.visibility = v } } }
                Spacer()
                Gauge("Characters", value: Double(min(max(store.longestPost - left, 0), store.longestPost)), in: 0...Double(store.longestPost)) {
                    Text("\(left)").font(.caption).monospacedDigit()
                }
                .tint(left < 0 ? Color(0xFF3B30) : left < 60 ? Color(0xFF9F0A) : store.accentColor)
                .lineWidth(3)
                .frame(width: 44, height: 44)
            }
        }
        .frame(width: 500)
    }

    private func answered(_ to: MastodonStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AvatarView(account: to.account, store: store, size: 22)
                Text("Replying to \(to.account.effectiveName)").font(.caption).fontWeight(650)
            }
            Text(HTMLToRichText.convert(to.contentHTML).string).font(.caption).secondary().lineLimit(2)
        }
        .padding(10)
        .border(Color(0x8E8E93).opacity(0.24), width: 1, radius: 10)
    }

    private var poll: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<draft.pollOptions.count) { i in
                TextField("Choice \(i + 1)", text: $draft.part(id: i, get: { $0.pollOptions.indices.contains(i) ? $0.pollOptions[i] : "" }, set: { if $0.pollOptions.indices.contains(i) { $0.pollOptions[i] = $1 } }))
            }
            HStack(spacing: 10) {
                Button("Add", symbol: .plus) { draft.pollOptions.append("") }.disabled(draft.pollOptions.count >= 4)
                Button("Remove", symbol: .minus) { draft.pollOptions.removeLast() }.disabled(draft.pollOptions.count <= 2)
                Spacer()
                Toggle("Several choices", isOn: $draft.part(id: "several", get: { $0.isPollMultiple }, set: { $0.isPollMultiple = $1 }))
                Menu(Self.durations.first { $0.0 == draft.pollSeconds }?.1 ?? "") { ForEach(Self.durations, id: { $0.0 }) { d in Button(d.1) { draft.pollSeconds = d.0 } } }
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(10)
        .border(Color(0x8E8E93).opacity(0.25), width: 1, radius: 10)
    }
}

/// Chooses a server, and signs in there.
struct AccountSheetView: View {
    let store: MasthainStore
    @State private var typed = ""
    @State private var token = ""
    @State private var usesToken = false

    var body: some View {
        let server = typed.isEmpty ? store.session.instance : SessionCredentials.normalizeInstance(typed)
        VStack(alignment: .leading, spacing: 14) {
            SheetTitle(title: "Server & Account") { store.showAccountSheet = false; store.stopSigningIn() }
            HStack(spacing: 6) {
                ForEach(featuredInstances, id: { $0 }) { name in
                    Button(name) { typed = name }.buttonStyle(server == name ? .prominent : .plain).font(.caption)
                }
            }
            TextField("Any other server, such as mastodon.social", text: $typed).autocorrectionDisabled()
            HStack(spacing: 8) {
                Button("Sign In on \(server)") { store.signIn(to: server) }.buttonStyle(.prominent).disabled(store.isSigningIn)
                Button("Only Look Around") { Task { await store.browse(server) } }.disabled(store.isSigningIn)
                Spacer()
                if store.isSigningIn { Button("Stop") { store.stopSigningIn() } } else if store.session.isSignedIn { Button("Sign Out") { store.signOut() } }
            }
            Text("Your browser opens, and you sign in there. Masthain never sees your password.").font(.caption).secondary()
            if !store.signInMessage.isEmpty {
                HStack(spacing: 8) {
                    if store.isSigningIn { ProgressView() }
                    Text(store.signInMessage).font(.caption).foregroundStyle(store.isSigningIn ? store.accentColor : Color(0xFF9F0A))
                }
            }
            Divider()
            Toggle("Use an access token instead", isOn: $usesToken).font(.caption)
            if usesToken {
                HStack {
                    SecureField("Access token for \(server)", text: $token)
                    Button("Use It") { store.signIn(to: server, token: token) }.disabled(store.isSigningIn || token.isEmpty)
                }
            }
        }
        .frame(width: 500)
    }
}

/// How it looks, and what plays by itself.
struct AppearanceSheetView: View {
    let store: MasthainStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetTitle(title: "Appearance & Media") { store.showSettingsSheet = false }
            HStack(spacing: 12) { ForEach(MasthainThemePreset.allCases, id: { $0 }) { swatch($0) } }
            Divider()
            Picker("Timeline Density", selection: store.$displayDensity, options: StatusDisplayDensity.allCases)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Picker("Media Visibility", selection: store.$mediaDisplayMode, options: MediaDisplayMode.allCases)
                Toggle("Play GIFs by themselves", isOn: store.$autoPlayGIFs)
                Toggle("Play videos by themselves", isOn: store.$autoPlayVideos)
                Toggle("Start videos without sound", isOn: store.$muteVideosByDefault)
                Toggle("Show where there is a description", isOn: store.$showAltBadges)
            }
        }
        .frame(width: 460)
    }

    private func swatch(_ preset: MasthainThemePreset) -> some View {
        let isIt = store.themePreset == preset, color = Color(preset.accentHex)
        return Button(preset.description, action: { store.themePreset = preset }) {
            ZStack {
                Circle().fill(color).frame(width: 30, height: 30)
                if isIt { Image(.check).symbolStyle(.symbol(13).bold.color(Color.white)) }
            }
            .frame(width: 36, height: 36)
            .border(isIt ? color : Color.clear, width: 2, radius: 18)
        }
        .buttonStyle(.bare)
        .help(preset.description)
    }
}

/// What isn't wanted in the timelines.
struct FiltersSheetView: View {
    let store: MasthainStore
    @State private var words = ""
    @State private var hides = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTitle(title: "Filters") { store.showFiltersSheet = false }
            Toggle("Hide Boosts", isOn: store.$filter.part(id: "boosts", get: { $0.hidesBoosts }, set: { $0.hidesBoosts = $1 }))
            Toggle("Hide Replies", isOn: store.$filter.part(id: "replies", get: { $0.hidesReplies }, set: { $0.hidesReplies = $1 }))
            Divider()
            HStack(spacing: 8) {
                TextField("Words in posts", text: $words).onSubmit(add)
                Toggle("Hide", isOn: $hides)
                Button("Add", action: add).buttonStyle(.prominent).disabled(words.isEmpty)
            }
            ForEach(store.filter.rules) { rule in
                HStack {
                    Text(rule.title)
                    Text(rule.action == .hide ? "Hidden" : "Folded").font(.caption).secondary()
                    Spacer()
                    Button("Remove") { store.filter.remove(rule.id) }.buttonStyle(.borderless).font(.caption)
                }
                .padding(8)
                .border(Color(0x8E8E93).opacity(0.22), width: 1, radius: 8)
            }
        }
        .frame(width: 420)
    }
    private func add() {
        if words.isEmpty { return }
        store.filter.add(.words(words), hides ? .hide : .warn)
        words = ""
    }
}
