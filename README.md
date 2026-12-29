# Masthain

A native, live-connected Mastodon client for macOS, iPadOS, and iOS written in **pure Embedded Swift** using only the local workspace libraries (`swift-cryptography`, `swift-tls13`, `swift-parallel`, `loom`, `swift-simd`, `swift-font`, `swift-cg`, `swift-media`, `swift-color`, `swift-symbols`, `swift-curves`, `swift-ca`, `swift-locale`, `swift-gpu`).

## Highlights

- **Pure Embedded Swift RFC 8446 TLS 1.3 Stack (`CryptoCore` + `CryptoX509` + `TLS13Core` + `TLS13`)**: Talks directly to live Mastodon servers over raw POSIX TCP port 443 with **zero `/usr/bin/curl`**, **zero `URLSession`**, and **zero Apple security frameworks**. Implements Apple Silicon hardware DIT (`<timingsafe.h>`), 4-block interleaved NEON `SIMD4<UInt32>` ChaCha20-Poly1305, 16-lane NEON zero-table constant-time AES-128/256-GCM, constant-time X25519 / NIST P-256 / NIST P-384 ECDHE, Ed25519 / ECDSA / RSA-PSS verification, strict DER X.509 v3 certificate & trust policy evaluation (`CryptoX509`), pure sans-I/O RFC 8446 session state machine (`TLS13Core`), and `ByteCodecs` gzip decompression.
- **Direct One-Click OAuth 2.0 Browser Sign-In**: Registers Masthain automatically via `POST /api/v1/apps`, opens your browser to Mastodon's `/oauth/authorize` consent page with an ephemeral `127.0.0.1` RFC 8252 loopback listener, and exchanges the authorization code over pure TLS 1.3 — with optional personal access token fallback.
- **Multi-Core `swift-parallel` Media & BlurHash Pipeline**: Decodes 8-wide `SIMD8<Float>` BlurHash placeholders (`BlurHashSIMD.decodeBatchParallel`) and downloads remote avatars/media attachments (`MastodonClient.downloadMediaBatchParallel`) concurrently across CPU cores via `Range<Int>.concurrentMap`.
- **Pure Embedded Swift Core**: Zero Apple framework imports (`Foundation`, `UIKit`, `SwiftUI`, `CoreGraphics`, `URLSession`, `Security`, `CryptoKit`), zero `unsafe` code, `-strict-memory-safety`, `-warnings-as-errors`, `InlineArray`, `Span`/`RawSpan`/`MutableSpan`/`MutableRawSpan`/`OutputSpan`/`OutputRawSpan`/`UTF8Span`, `UniqueArray`, `UniqueBox`, noncopyable generics, typed throws, monomorphized `~Copyable` pipelines, and variadic parameter packs.
- **DocC Documentation**: Full Swift-DocC documentation catalogs in `Sources/MasthainCore/MasthainCore.docc` and `Sources/MasthainUI/MasthainUI.docc`.

## Commands

```zsh
# Verify zero Apple imports, zero unsafe, pure Embedded Swift (macOS + iOS arm64), and live connectivity
zsh Tools/audit.sh

# Build and launch the interactive macOS Metal application
zsh Tools/run.sh
```
