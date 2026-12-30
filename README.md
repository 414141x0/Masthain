# Masthain

A native, live-connected Mastodon client for macOS, iPadOS, and iOS written in **pure Embedded Swift** using exclusively our modular local workspace library suite (`swift-cryptography`, `swift-tls`, `swift-parallel`, `loom`, `swift-simd`, `swift-font`, `swift-cg`, `swift-media`, `swift-color`, `swift-symbols`, `swift-curves`, `swift-ca`, `swift-locale`, `swift-gpu`).

## Highlights

- **Full Rich Media, Animated Images, Video/GIFV & Audio Pipeline (`LoomMedia` + `swift-media` + `swift-cg`)**:
  - **Smart Aspect-Ratio Media Grids**: True aspect-ratio single-attachment cards, balanced 2-up, asymmetric editorial 3-up, and 2×2 4-up grids with sensitive media BlurHash guards and one-tap re-hide.
  - **Animated GIF / Animated WebP / APNG**: Multi-frame decoding off the main thread via `ImageCodecs.ImageFile` with per-frame timing playback.
  - **Inline & Full-Screen Video, GIFV & Audio**: Direct multi-core decoding and speaker-clock-synced A/V playback powered by `LoomMedia.Player` and `LoomMedia.VideoPlayer` (`Movies` + `Film` + `Sound` — H.264, HEVC, VP8/VP9, AV1, AAC, Opus, MP3, Vorbis) over pure Embedded Swift TLS 1.3.
  - **Full-Screen Cinema Lightbox**: Multi-attachment `Carousel` + `PageControl`, progressive preview-to-full-resolution `HD` image upgrade, interactive zoom & drag-to-pan, collapsible ALT text drawer, copy link/text, open in browser, and direct `Save to Downloads` via `LoomSystem.Files`.
- **Premium Mastodon Reading & Discovery Experience**:
  - **Live Accent Themes & Density**: Instant live accent palette switching (`Indigo`, `Ice Blue`, `Emerald`, `Amber`, `Rose`, `Violet`, `Graphite`), `Large` / `Medium` / `Compact` timeline density, and granular auto-play & sensitive media preferences.
  - **Editorial Link Cards, Threads & Profiles**: Full-bleed OpenGraph link preview cards, vertical thread connector rails with emphasized focal post metadata, rolling engagement counters, account Follow/Following controls, verified `rel="me"` badges, segmented `Posts | Replies | Media` profile tabs with a 3-column media grid, categorized notification filters, 4-option poll composer with circular character `Gauge`, and floating glass `Toast` confirmations.
- **Zero-Dependency Pure Embedded Swift Crypto & TLS 1.3 Stack (`NetTypes` + `ASN1` + `CryptoCore` + `CryptoX509` + `TLSTypes` + `TLSCore` + `TLS`)**: Talks directly to live Mastodon servers over raw POSIX TCP port 443 with **zero external dependencies**, **zero `/usr/bin/curl`**, **zero `URLSession`**, and **zero Apple security frameworks**.
- **Direct One-Click OAuth 2.0 Browser Sign-In**: Registers Masthain automatically via `POST /api/v1/apps`, opens your browser to Mastodon's `/oauth/authorize` consent page with an ephemeral `127.0.0.1` RFC 8252 loopback listener, and exchanges the authorization code over pure TLS 1.3 — with optional personal access token fallback.
- **Multi-Core `swift-parallel` Media & BlurHash Pipeline**: Decodes 8-wide `SIMD8<Float>` BlurHash placeholders (`BlurHashSIMD.decodeBatchParallel`) and downloads remote avatars/media attachments (`MastodonClient.downloadMediaBatchParallel`) concurrently across CPU cores via `Range<Int>.concurrentMap`.
- **Pure Embedded Swift Core**: Zero Apple framework imports (`Foundation`, `UIKit`, `SwiftUI`, `AVFoundation`, `CoreGraphics`, `URLSession`, `Security`, `CryptoKit`), zero `unsafe` code, `-strict-memory-safety`, `-warnings-as-errors`, `InlineArray`, `Span`/`RawSpan`/`MutableSpan`/`MutableRawSpan`/`OutputSpan`/`OutputRawSpan`/`UTF8Span`, `UniqueArray`, `UniqueBox`, noncopyable generics, typed throws, monomorphized `~Copyable` pipelines, and variadic parameter packs.
- **DocC Documentation**: Full Swift-DocC documentation catalogs in `Sources/MasthainCore/MasthainCore.docc` and `Sources/MasthainUI/MasthainUI.docc`.

## Commands

```zsh
# Verify zero Apple imports, zero unsafe, pure Embedded Swift (macOS + iOS arm64), and live connectivity
zsh Tools/audit.sh

# Build and launch the interactive macOS Metal application
zsh Tools/run.sh
```
