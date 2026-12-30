// MediaViews.swift — Smart aspect-ratio media grids, animated GIF/WebP playback, inline LoomMedia
// video/GIFV/audio players, sensitive media guards with re-hide, and full-screen zoomable lightbox.

import Loom
import LoomMedia
import LoomViews
import MasthainCore
import VectorSymbols

// MARK: - Animated & Still Image Renderer

/// Displays a ``DecodedImageAsset`` — rendering still photos directly with zero timer overhead,
/// or stepping multi-frame GIF/WebP/APNG animations smoothly at each frame's embedded delay.
struct DecodedAssetImageView: View {
    let asset: DecodedImageAsset
    let label: String
    var scaledToFill: Bool = true
    @State private var frameIndex: Int = 0

    var body: some View {
        let photo = asset.isAnimated ? asset.frame(at: frameIndex) : asset.firstFrame
        let nextDelay: Double? = asset.isAnimated ? asset.delay(at: frameIndex) : nil

        Group {
            if scaledToFill {
                Image(photo, label: label).scaledToFill()
            } else {
                Image(photo, label: label).scaledToFit()
            }
        }
        .after(nextDelay, id: frameIndex) {
            frameIndex = (frameIndex &+ 1) % max(asset.frameCount, 1)
        }
    }
}

// MARK: - Smart Timeline Media Gallery

/// Adaptive editorial media gallery supporting 1–4+ attachments, true single-media aspect ratios,
/// asymmetric 3-up grids, inline GIFV/video/audio playback via `LoomMedia`, and re-hidable sensitive guards.
struct SmartMediaGalleryView: View {
    let status: MastodonStatus
    let store: MasthainStore

    var body: AnyView {
        let items = status.attachments
        let isHidden = store.shouldHideMedia(for: status)
        let canRehide = status.sensitive || store.mediaDisplayMode == .hideAll

        return AnyView(VStack(alignment: .leading, spacing: 6) {
            if isHidden {
                sensitiveGuardView(items: items)
            } else if items.count == 1, let first = items.first {
                if first.isAudio {
                    InlineAudioPlayerCard(attachment: first, store: store)
                } else {
                    let naturalH = computedSingleHeight(for: first)
                    ZStack(alignment: .topLeading) {
                        MediaAttachmentTileView(
                            attachment: first,
                            allAttachments: items,
                            index: 0,
                            height: naturalH,
                            store: store
                        )
                        if canRehide {
                            rehideButton
                        }
                    }
                }
            } else if items.count == 2 {
                let h = store.displayDensity.multiMediaHeight
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 6) {
                        MediaAttachmentTileView(attachment: items[0], allAttachments: items, index: 0, height: h, store: store)
                        MediaAttachmentTileView(attachment: items[1], allAttachments: items, index: 1, height: h, store: store)
                    }
                    if canRehide { rehideButton }
                }
            } else if items.count == 3 {
                let subH = max(store.displayDensity.multiMediaHeight * 0.72, 112)
                let tallH = subH * 2 + 6
                ZStack(alignment: .topLeading) {
                    HStack(alignment: .top, spacing: 6) {
                        MediaAttachmentTileView(attachment: items[0], allAttachments: items, index: 0, height: tallH, store: store)
                        VStack(spacing: 6) {
                            MediaAttachmentTileView(attachment: items[1], allAttachments: items, index: 1, height: subH, store: store)
                            MediaAttachmentTileView(attachment: items[2], allAttachments: items, index: 2, height: subH, store: store)
                        }
                    }
                    if canRehide { rehideButton }
                }
            } else {
                let h = max(store.displayDensity.multiMediaHeight * 0.85, 130)
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            MediaAttachmentTileView(attachment: items[0], allAttachments: items, index: 0, height: h, store: store)
                            MediaAttachmentTileView(attachment: items[1], allAttachments: items, index: 1, height: h, store: store)
                        }
                        HStack(spacing: 6) {
                            MediaAttachmentTileView(attachment: items[2], allAttachments: items, index: 2, height: h, store: store)
                            ZStack(alignment: .center) {
                                MediaAttachmentTileView(attachment: items[3], allAttachments: items, index: 3, height: h, store: store)
                                if items.count > 4 {
                                    Text("+\(items.count - 4)")
                                        .font(.title)
                                        .fontWeight(700)
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Color.black.opacity(0.65), radius: 12)
                                }
                            }
                        }
                    }
                    if canRehide { rehideButton }
                }
            }
        })
    }

    private var rehideButton: some View {
        Button(action: { store.toggleMediaReveal(status.id) }) {
            Image(.eyeOff)
                .symbolStyle(.symbol(13).color(Color.white))
                .padding(7)
                .background(Color.black.opacity(0.62), radius: 8)
        }
        .buttonStyle(.bare)
        .help("Hide sensitive media")
        .padding(8)
    }

    private func computedSingleHeight(for att: MastodonAttachment) -> Float {
        let density = store.displayDensity
        let referenceWidth: Float = 560
        let ideal = referenceWidth / max(att.aspectRatio, 0.45)
        return min(max(ideal, density.singleMediaMinHeight), density.singleMediaMaxHeight)
    }

    private func sensitiveGuardView(items: [MastodonAttachment]) -> some View {
        let first = items.first
        let h: Float = first.map { min(computedSingleHeight(for: $0), 260) } ?? 200
        let blur = first.flatMap { store.blurHashPhoto(for: $0.blurHash.string, width: 40, height: 28) }
        let label = status.sensitive ? "Sensitive Media" : "Hidden Media"

        return ZStack {
            if let blur {
                Image(blur, label: label)
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: h, maxHeight: h)
                    .cornerRadius(12)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(0x2C2C2E))
                    .frame(height: h)
            }

            VStack(spacing: 8) {
                Image(.eyeOff).symbolStyle(.symbol(22)).foregroundStyle(Color.white)
                Text(label)
                    .font(.body)
                    .fontWeight(650)
                    .foregroundStyle(Color.white)
                if items.count > 1 {
                    Text("\(items.count) attachments")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.82))
                }
                Button("Show Media", symbol: .eye) {
                    store.toggleMediaReveal(status.id)
                }
                .buttonStyle(.prominent)
            }
            .padding(16)
            .glass(.floating, radius: 14)
        }
        .frame(height: h)
        .border(Color(0x8E8E93).opacity(0.22), width: 1, radius: 12)
    }
}

// MARK: - Single Media Tile (Image, Animated GIF/WebP, Inline GIFV, Inline Video)

struct MediaAttachmentTileView: View {
    let attachment: MastodonAttachment
    let allAttachments: [MastodonAttachment]
    let index: Int
    let height: Float
    let store: MasthainStore

    var body: AnyView {
        let playURL = attachment.playableURL
        let player = attachment.isPlayableVideo ? store.videoPlayer(for: playURL) : nil
        let isVideoLoading = attachment.isPlayableVideo && store.isVideoLoading(playURL)
        let isVideoFailed = attachment.isPlayableVideo && store.isVideoFailed(playURL)
        let imageAsset = store.remoteAsset(for: attachment.displayImageURL)
        let blur = store.blurHashPhoto(for: attachment.blurHash.string, width: 40, height: 28)
        let isImageFailed = !attachment.isPlayableVideo && store.isPhotoFailed(attachment.displayImageURL)

        return AnyView(ZStack {
            baseVisualLayer(player: player, imageAsset: imageAsset, blur: blur)
            centerOverlayLayer(player: player, isVideoLoading: isVideoLoading, isVideoFailed: isVideoFailed, isImageFailed: isImageFailed)
            bottomHUDLayer(player: player, imageAsset: imageAsset)
        }
        .frame(height: height)
        .border(Color(0x8E8E93).opacity(0.20), width: 1, radius: 12)
        .onAppear {
            if attachment.kind == .gifv && store.autoPlayGIFs {
                store.requestVideoPlayer(url: attachment.playableURL, loops: true, autoPlay: true, muted: true)
            } else if attachment.kind == .video && store.autoPlayVideos {
                store.requestVideoPlayer(
                    url: attachment.playableURL,
                    loops: false,
                    autoPlay: true,
                    muted: store.muteVideosByDefault
                )
            }
        }
        .contextMenu {
            tileContextMenuItems
        })
    }

    private func baseVisualLayer(player: Player?, imageAsset: DecodedImageAsset?, blur: Photo?) -> AnyView {
        if let player, player.status == .ready {
            return AnyView(VideoPlayer(player, label: attachment.altText.isEmpty ? "Video" : attachment.altText)
                .scaledToFill()
                .controls(false)
                .ignoresKeys(true)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .cornerRadius(12)
                .onTapGesture {
                    store.openLightbox(attachments: allAttachments, startIndex: index)
                })
        } else if let imageAsset {
            return AnyView(DecodedAssetImageView(
                asset: imageAsset,
                label: attachment.altText.isEmpty ? "Media attachment" : attachment.altText,
                scaledToFill: true
            )
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .cornerRadius(12)
            .onTapGesture { handlePrimaryTap() })
        } else if let blur {
            return AnyView(Image(blur, label: "Loading media")
                .scaledToFill()
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .cornerRadius(12)
                .onTapGesture { handlePrimaryTap() })
        } else {
            return AnyView(RoundedRectangle(cornerRadius: 12)
                .fill(Color(0x2C2C2E).opacity(0.32))
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .onTapGesture { handlePrimaryTap() })
        }
    }

    private func centerOverlayLayer(player: Player?, isVideoLoading: Bool, isVideoFailed: Bool, isImageFailed: Bool) -> AnyView {
        if attachment.isPlayableVideo {
            if isVideoLoading {
                return AnyView(HStack(spacing: 8) {
                    ProgressView()
                    Text(attachment.kind == .gifv ? "Loading GIF…" : "Loading video…")
                        .font(.caption)
                        .fontWeight(600)
                        .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.black.opacity(0.72), radius: 20))
            } else if isVideoFailed {
                return AnyView(Button(action: { startInlineVideo() }) {
                    Label("Retry Video", symbol: .refresh)
                        .font(.caption)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.75), radius: 18)
                }
                .buttonStyle(.bare))
            } else if player == nil || player?.status != .ready || player?.isPlaying == false {
                return AnyView(Button(action: { startInlineVideo() }) {
                    Image(.playFilled)
                        .symbolStyle(.symbol(24).color(Color.white))
                        .frame(width: 52, height: 52)
                        .background(Color.black.opacity(0.60), radius: 26)
                        .border(Color.white.opacity(0.35), width: 1, radius: 26)
                }
                .buttonStyle(.bare)
                .help(attachment.kind == .gifv ? "Play GIF" : "Play Video"))
            }
        } else if isImageFailed {
            return AnyView(Button(action: { store.retryRemotePhoto(url: attachment.displayImageURL) }) {
                Label("Tap to Retry", symbol: .refresh)
                    .font(.caption)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.70), radius: 14)
            }
            .buttonStyle(.bare))
        }
        return AnyView(EmptyView())
    }

    private func bottomHUDLayer(player: Player?, imageAsset: DecodedImageAsset?) -> AnyView {
        AnyView(VStack {
            Spacer()
            HStack(spacing: 6) {
                if attachment.kind == .gifv {
                    mediaPill("GIF")
                } else if attachment.kind == .video {
                    let dur = attachment.formattedDuration
                    mediaPill(dur.isEmpty ? "VIDEO" : "VIDEO · \(dur)")
                } else if imageAsset?.isAnimated == true {
                    mediaPill("ANIMATED")
                }

                if let player, player.status == .ready {
                    Button(action: { player.toggle() }) {
                        Image(player.isPlaying ? .pause : .playFilled)
                            .symbolStyle(.symbol(12).color(Color.white))
                            .padding(6)
                            .background(Color.black.opacity(0.68), radius: 8)
                    }
                    .buttonStyle(.bare)
                    .help(player.isPlaying ? "Pause" : "Play")

                    if attachment.kind == .video {
                        Button(action: { player.setMuted(!player.isMuted) }) {
                            Image(player.isMuted ? .speakerOff : .speaker)
                                .symbolStyle(.symbol(12).color(Color.white))
                                .padding(6)
                                .background(Color.black.opacity(0.68), radius: 8)
                        }
                        .buttonStyle(.bare)
                        .help(player.isMuted ? "Unmute" : "Mute")
                    }
                }

                Spacer()

                if store.showAltBadges && !attachment.altText.isEmpty {
                    Button(action: { store.activeAltText = attachment.altText }) {
                        mediaPill("ALT")
                    }
                    .buttonStyle(.bare)
                    .help(attachment.altText)
                }

                if attachment.isPlayableVideo {
                    Button(action: { store.openLightbox(attachments: allAttachments, startIndex: index) }) {
                        Image(.expand)
                            .symbolStyle(.symbol(12).color(Color.white))
                            .padding(6)
                            .background(Color.black.opacity(0.68), radius: 8)
                    }
                    .buttonStyle(.bare)
                    .help("Open Full Screen")
                }
            }
            .padding(8)
        })
    }

    private var tileContextMenuItems: AnyView {
        AnyView(Group {
            Button("Open Full Screen", symbol: .expand) {
                store.openLightbox(attachments: allAttachments, startIndex: index)
            }
            if attachment.isPlayableVideo {
                Button("Play Inline", symbol: .playFilled) { startInlineVideo() }
            }
            Button("Save to Downloads", symbol: .download) {
                store.saveAttachmentToDownloads(attachment)
            }
            if !attachment.fullResolutionURL.isEmpty {
                Button("Copy Media Link", symbol: .link) {
                    store.copyToClipboard(attachment.fullResolutionURL, feedback: "Copied media link")
                }
                Button("Open in Browser", symbol: .arrowOut) {
                    store.openExternalURL(attachment.fullResolutionURL)
                }
            }
            if !attachment.altText.isEmpty {
                Button("View Alt Text", symbol: .captions) {
                    store.activeAltText = attachment.altText
                }
            }
        })
    }

    private func handlePrimaryTap() {
        if attachment.isPlayableVideo {
            startInlineVideo()
        } else {
            store.openLightbox(attachments: allAttachments, startIndex: index)
        }
    }

    private func startInlineVideo() {
        let playURL = attachment.playableURL
        guard !playURL.isEmpty else {
            store.openLightbox(attachments: allAttachments, startIndex: index)
            return
        }
        if let existing = store.videoPlayer(for: playURL) {
            existing.toggle()
        } else {
            let isGif = attachment.kind == .gifv
            store.requestVideoPlayer(
                url: playURL,
                loops: isGif,
                autoPlay: true,
                muted: isGif ? true : store.muteVideosByDefault
            )
        }
    }

    private func mediaPill(_ label: String) -> some View {
        Text(label)
            .font(.caption)
            .fontWeight(700)
            .foregroundStyle(Color.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.68), radius: 6)
    }
}

// MARK: - Inline Audio Player Card (Powered by LoomMedia.Player + swift-media Sound)

struct InlineAudioPlayerCard: View {
    let attachment: MastodonAttachment
    let store: MasthainStore

    var body: AnyView {
        let url = attachment.playableURL
        let player = store.videoPlayer(for: url)
        let isLoading = store.isVideoLoading(url)
        let poster = store.remotePhoto(for: attachment.previewURL)

        return AnyView(HStack(spacing: 12) {
            ZStack {
                if let poster {
                    Image(poster, label: "Audio artwork")
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .cornerRadius(10)
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(store.accentColor.opacity(0.22))
                        .frame(width: 56, height: 56)
                    Image(.waveform)
                        .symbolStyle(.symbol(22).color(store.accentColor))
                }
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(attachment.altText.isEmpty ? "Audio Attachment" : attachment.altText)
                        .font(.body)
                        .fontWeight(600)
                        .lineLimit(1)
                    Spacer()
                    let dur = attachment.formattedDuration
                    if !dur.isEmpty {
                        Text(dur).font(.caption).secondary().monospacedDigit()
                    }
                }

                if let player, player.status == .ready {
                    HStack(spacing: 10) {
                        Button(action: {
                            if !player.isPlaying { store.pauseAllVideos(exceptURL: url) }
                            player.toggle()
                        }) {
                            Image(player.isPlaying ? .pause : .playFilled)
                                .symbolStyle(.symbol(16).color(store.accentColor))
                        }
                        .buttonStyle(.borderless)

                        Text(formatClock(player.time))
                            .font(.caption)
                            .monospacedDigit()
                            .secondary()

                        Slider(
                            "Seek audio",
                            value: Binding(get: { player.time }, set: { player.scrub(to: $0) }),
                            in: 0...max(player.duration, 0.01)
                        )

                        Text(formatClock(player.duration))
                            .font(.caption)
                            .monospacedDigit()
                            .secondary()

                        Button(action: { player.setMuted(!player.isMuted) }) {
                            Image(player.isMuted ? .speakerOff : .speaker)
                                .symbolStyle(.symbol(14))
                        }
                        .buttonStyle(.borderless)
                    }
                } else if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading audio…").font(.caption).secondary()
                    }
                } else {
                    HStack(spacing: 10) {
                        Button("Play Audio", symbol: .playFilled) {
                            store.pauseAllVideos(exceptURL: url)
                            store.requestVideoPlayer(url: url, loops: false, autoPlay: true, muted: false)
                        }
                        .buttonStyle(.prominent)

                        Button("Save", symbol: .download) {
                            store.saveAttachmentToDownloads(attachment)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            }
        }
        .padding(12)
        .glass(radius: 14)
        .border(Color(0x8E8E93).opacity(0.22), width: 1, radius: 14))
    }

    private func formatClock(_ seconds: Double) -> String {
        let s = max(Int(seconds), 0)
        let m = s / 60
        let rem = s % 60
        return "\(m):\(rem < 10 ? "0\(rem)" : "\(rem)")"
    }
}

// MARK: - Full-Screen Media Lightbox (Carousel, Zoom/Pan, Cinema VideoPlayer, ALT Drawer, Save)

struct MediaLightboxOverlay: View {
    let store: MasthainStore
    @State private var zoomScale: Double = 1.0
    @State private var committedPan: SIMD2<Float> = .zero
    @State private var dragDelta: SIMD2<Float> = .zero

    var body: AnyView {
        let items = store.lightboxAttachments
        let idx = min(max(store.lightboxIndex, 0), max(items.count - 1, 0))
        let current = items.indices.contains(idx) ? items[idx] : nil
        let isImage = current?.kind == .image
        let indexBinding = Binding<Int>(
            get: { store.lightboxIndex },
            set: { next in
                let clamped = min(max(next, 0), max(items.count - 1, 0))
                if clamped != store.lightboxIndex {
                    store.lightboxIndex = clamped
                    zoomScale = 1.0
                    committedPan = .zero
                    dragDelta = .zero
                    store.prepareLightboxItem(at: clamped)
                }
            }
        )

        return AnyView(ZStack {
            // Cinema backdrop
            Color.black.opacity(0.95)
                .onTapGesture {
                    if zoomScale <= 1.01 { store.closeLightbox() }
                }

            // Main Stage
            if let current {
                if items.count > 1 && zoomScale <= 1.01 {
                    Carousel(items, current: indexBinding, share: 1.0) { att in
                        lightboxSlide(for: att)
                            .padding(.top, 64)
                            .padding(.bottom, store.lightboxShowAltDrawer ? 140 : 54)
                            .padding(.horizontal, 44)
                    }
                } else {
                    lightboxSlide(for: current)
                        .padding(.top, 64)
                        .padding(.bottom, store.lightboxShowAltDrawer ? 140 : 54)
                        .padding(.horizontal, 24)
                }
            }

            // Left / Right Carousel Arrows (for multi-attachment galleries)
            if items.count > 1 {
                HStack {
                    if idx > 0 {
                        Button("Previous", symbol: .chevronBack) {
                            indexBinding.wrappedValue = idx - 1
                        }
                        .titles(false)
                        .buttonStyle(.borderless)
                        .symbolStyle(.symbol(20).bold.color(Color.white))
                        .padding(10)
                        .glass(.floating, radius: 22)
                        .keyboardShortcut(KeyChord(.left))
                        .padding(.leading, 16)
                    }
                    Spacer()
                    if idx + 1 < items.count {
                        Button("Next", symbol: .chevronForward) {
                            indexBinding.wrappedValue = idx + 1
                        }
                        .titles(false)
                        .buttonStyle(.borderless)
                        .symbolStyle(.symbol(20).bold.color(Color.white))
                        .padding(10)
                        .glass(.floating, radius: 22)
                        .keyboardShortcut(KeyChord(.right))
                        .padding(.trailing, 16)
                    }
                }
            }

            // Top Glass Control Bar + Bottom Page Control & ALT Drawer
            VStack(spacing: 0) {
                if let current {
                    topBar(current: current, index: idx, total: items.count, isImage: isImage)
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                }

                Spacer()

                if let current, store.lightboxShowAltDrawer, !current.altText.isEmpty {
                    altDrawer(text: current.altText)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 10)
                        .transition(.offset(y: 20).combined(with: .opacity))
                }

                if items.count > 1 {
                    PageControl(count: items.count, current: indexBinding)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glass(.floating, radius: 16)
                        .padding(.bottom, 14)
                }
            }
        }
        .transition(.opacity))
    }

    private func lightboxSlide(for att: MastodonAttachment) -> AnyView {
        if att.isPlayableVideo || att.isAudio {
            let playURL = att.playableURL
            let player = store.videoPlayer(for: playURL)
            let isLoading = store.isVideoLoading(playURL)
            let isFailed = store.isVideoFailed(playURL)
            let poster = store.remotePhoto(for: att.displayImageURL) ?? store.blurHashPhoto(for: att.blurHash.string, width: 40, height: 28)

            return AnyView(ZStack {
                if let player, player.status == .ready {
                    VideoPlayer(player, label: att.altText.isEmpty ? "Video" : att.altText)
                } else {
                    if let poster {
                        Image(poster, label: "Video poster")
                            .scaledToFit()
                            .opacity(0.45)
                    }
                    if isLoading {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Downloading media over TLS 1.3…")
                                .font(.caption)
                                .foregroundStyle(Color.white)
                        }
                        .padding(18)
                        .glass(.floating, radius: 16)
                    } else if isFailed {
                        VStack(spacing: 10) {
                            Image(.warning).symbolStyle(.symbol(24)).foregroundStyle(Color(0xFF9F0A))
                            Text("Could not decode media stream")
                                .font(.body)
                                .foregroundStyle(Color.white)
                            HStack(spacing: 10) {
                                Button("Retry", symbol: .refresh) {
                                    store.requestVideoPlayer(url: playURL, loops: att.kind == .gifv, autoPlay: true, muted: att.kind == .gifv)
                                }
                                .buttonStyle(.prominent)
                                Button("Open in Browser", symbol: .arrowOut) {
                                    store.openExternalURL(att.fullResolutionURL)
                                }
                            }
                        }
                        .padding(18)
                        .glass(.floating, radius: 16)
                    } else {
                        Button("Play Media", symbol: .playFilled) {
                            store.requestVideoPlayer(url: playURL, loops: att.kind == .gifv, autoPlay: true, muted: att.kind == .gifv)
                        }
                        .buttonStyle(.prominent)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity))
        } else {
            let fullAsset = store.remoteAsset(for: att.fullResolutionURL)
            let previewAsset = store.remoteAsset(for: att.displayImageURL)
            let blur = store.blurHashPhoto(for: att.blurHash.string, width: 48, height: 32)
            let activePan = committedPan + dragDelta

            return AnyView(ZStack {
                if let asset = fullAsset ?? previewAsset {
                    DecodedAssetImageView(
                        asset: asset,
                        label: att.altText.isEmpty ? "Full screen photo" : att.altText,
                        scaledToFill: false
                    )
                    .scaleEffect(zoomScale)
                    .offset(activePan)
                    .animation(.spring(duration: 0.28, bounce: 0.12))
                    .onTapGesture {
                        if zoomScale > 1.05 {
                            zoomScale = 1.0
                            committedPan = .zero
                            dragDelta = .zero
                        } else {
                            zoomScale = 2.0
                        }
                    }
                    .onDrag { drag in
                        guard zoomScale > 1.05 else {
                            if drag.isOver && drag.dy > 90 { store.closeLightbox() }
                            return
                        }
                        if drag.isOver {
                            committedPan += drag.translation
                            dragDelta = .zero
                        } else {
                            dragDelta = drag.translation
                        }
                    }
                } else if let blur {
                    Image(blur, label: "Loading full resolution image")
                        .scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity))
        }
    }

    private func topBar(current: MastodonAttachment, index: Int, total: Int, isImage: Bool) -> AnyView {
        let hasFullRes = isImage && store.remoteAsset(for: current.fullResolutionURL) != nil

        return AnyView(HStack(spacing: 10) {
            // Left metadata pills
            HStack(spacing: 8) {
                if total > 1 {
                    Text("\(index + 1) / \(total)")
                        .font(.caption)
                        .fontWeight(700)
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                }
                if !current.resolutionLabel.isEmpty {
                    Text(current.resolutionLabel)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.8))
                }
                if !current.formattedDuration.isEmpty {
                    Text("· \(current.formattedDuration)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.8))
                }
                if isImage {
                    if hasFullRes {
                        Text("HD")
                            .font(.caption)
                            .fontWeight(700)
                            .foregroundStyle(Color(0x30D158))
                    } else {
                        ProgressView()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glass(.floating, radius: 16)

            Spacer()

            // Right action cluster
            HStack(spacing: 6) {
                if isImage {
                    Button("Zoom Out", symbol: .minus) {
                        zoomScale = max(1.0, zoomScale - 0.5)
                        if zoomScale <= 1.05 { committedPan = .zero; dragDelta = .zero }
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                    .disabled(zoomScale <= 1.01)

                    Button(action: {
                        zoomScale = zoomScale > 1.05 ? 1.0 : 2.0
                        if zoomScale <= 1.05 { committedPan = .zero; dragDelta = .zero }
                    }) {
                        Text("\(Int((zoomScale * 100).rounded()))%")
                            .font(.caption)
                            .monospacedDigit()
                    }
                    .buttonStyle(.borderless)

                    Button("Zoom In", symbol: .plus) {
                        zoomScale = min(3.5, zoomScale + 0.5)
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                    .disabled(zoomScale >= 3.45)

                    Divider().frame(height: 16)
                }

                if !current.altText.isEmpty {
                    Button("ALT", symbol: .captions) {
                        store.lightboxShowAltDrawer.toggle()
                    }
                    .buttonStyle(store.lightboxShowAltDrawer ? .prominent : .borderless)
                    .font(.caption)
                }

                Button("Save", symbol: .download) {
                    store.saveAttachmentToDownloads(current)
                }
                .titles(false)
                .buttonStyle(.borderless)
                .help("Save to Downloads")

                if !current.fullResolutionURL.isEmpty {
                    Button("Copy Link", symbol: .link) {
                        store.copyToClipboard(current.fullResolutionURL, feedback: "Copied media link")
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                    .help("Copy Media Link")

                    Button("Open in Browser", symbol: .arrowOut) {
                        store.openExternalURL(current.fullResolutionURL)
                    }
                    .titles(false)
                    .buttonStyle(.borderless)
                    .help("Open in Browser")
                }

                Divider().frame(height: 16)

                Button("Close", symbol: .cross) {
                    store.closeLightbox()
                }
                .titles(false)
                .buttonStyle(.borderless)
                .keyboardShortcut(KeyChord(.escape))
                .help("Close (Esc)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glass(.floating, radius: 18)
        })
    }

    private func altDrawer(text: String) -> AnyView {
        AnyView(HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Image Description")
                    .font(.caption)
                    .fontWeight(700)
                    .foregroundStyle(Color.white.opacity(0.72))
                Text(text)
                    .font(.body)
                    .foregroundStyle(Color.white)
                    .textSelection()
            }
            Spacer()
            Button("Copy", symbol: .copy) {
                store.copyToClipboard(text, feedback: "Copied alt text")
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(14)
        .frame(maxWidth: 740)
        .background(Color.black.opacity(0.78), radius: 16)
        .border(Color.white.opacity(0.18), width: 1, radius: 16))
    }
}
