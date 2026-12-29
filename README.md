# Masthain

A native, live-connected Mastodon client for macOS, iPadOS, and iOS written in **pure Embedded Swift** using exclusively our modular local workspace library suite (`swift-cryptography`, `swift-tls`, `swift-parallel`, `loom`, `swift-simd`, `swift-font`, `swift-cg`, `swift-media`, `swift-color`, `swift-symbols`, `swift-curves`, `swift-ca`, `swift-locale`, `swift-gpu`).

## Highlights

- **Zero-Dependency Pure Embedded Swift Crypto & TLS 1.3 Stack (`NetTypes` + `ASN1` + `CryptoCore` + `CryptoX509` + `TLSTypes` + `TLSCore` + `TLS`)**: Talks directly to live Mastodon servers over raw POSIX TCP port 443 with **zero external dependencies**, **zero `/usr/bin/curl`**, **zero `URLSession`**, and **zero Apple security frameworks**. Features Apple Silicon hardware ARMv8 SHA-256/384/512, 8-way stitched `AESE`/`AESMC` + `PMULL` AES-128/256-GCM with `AESGCM.PreparedKey`, spill-free NEON ChaCha20-Poly1305, Apple Silicon hardware DIT (`<timingsafe.h>`), 2-way parallel NEON X25519, zero-mul 4-limb Montgomery P-256, constant-time Ed25519 / P-384 / RSA-PSS, FIPS 203 `ML-KEM-768` + `X25519MLKEM768` hybrid post-quantum key exchange, zero-allocation bidirectional ASN.1 DER/PEM (`ASN1`), single-buffer `CryptoX509`, pure sans-I/O `TLSCore` (Client + Server + QUIC TLS + zero-alloc `MutableSpan` records), and `ByteCodecs` gzip decompression.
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
