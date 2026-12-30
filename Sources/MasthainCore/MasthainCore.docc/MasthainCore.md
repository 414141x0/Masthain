# ``MasthainCore``

A pure Embedded Swift Mastodon REST v1/v2 engine built with zero Apple frameworks and zero `unsafe` code.

## Overview

`MasthainCore` powers Masthain's networking, streaming JSON decoding, HTML-to-``RichText`` formatting, SIMD BlurHash progressive placeholders, multi-frame animated image decoding, disk media saving, content filtering, and fuzzy search using Swift 6.5's ownership, lifetime, span, and inline-storage primitives.

Every hot path avoids heap copies and existential boxing:
- Raw HTTPS responses flow directly over our pure Embedded Swift RFC 8446 ``TLS`` + ``CryptoCore`` stack (hardware DIT via `<timingsafe.h>`, NEON ChaCha20-Poly1305, 8-way stitched AES-GCM, 2-way NEON X25519, zero-mul Montgomery P-256, constant-time Ed25519/P-384, hybrid PQ `X25519MLKEM768`, full X.509 certificate chain verification, and `ByteCodecs` gzip decompression) with zero `/usr/bin/curl` and zero Apple networking frameworks.
- ``MasthainJSON`` parses timelines, thread contexts, profiles, relationships, media durations/focal points, notifications, trends, OAuth 2.0 app/token payloads, and v2 search results over a borrowed `Span<UInt8>` using 16-byte NEON scans (``ByteCursor``).
- ``HTMLToRichText`` streams `UTF8Span` directly into styled `Loom.RichText` with clickable hashtags, mentions, and links.
- ``MediaImageDecoder`` decodes multi-frame animated GIF/WebP/APNG via `ImageCodecs.ImageFile` and high-resolution stills via multi-core `Loom.Photo.decoded`, while ``MediaFileSaver`` persists full-resolution media directly via `LoomSystem.Files`.
- ``BlurHashSIMD`` decodes progressive image placeholders using 8-wide `SIMD8<Float>` straight into `MutableRawSpan` → `Bitmap` → GPU `Loom.Photo`, scaled across all CPU cores with `swift-parallel` (`decodeBatchParallel`), alongside concurrent multi-core media downloads (`MastodonClient.downloadMediaBatchParallel`).

## Topics

### Essentials
- <doc:Architecture>
- ``MastodonClient``
- ``MastodonTransport``
- ``LiveHTTPTransport``
- ``SessionCredentials``

### Domain Models & Preferences
- ``MastodonStatus``
- ``MastodonAccount``
- ``AccountRelationship``
- ``MastodonAttachment``
- ``MastodonPoll``
- ``MastodonCard``
- ``StatusContext``
- ``MastodonNotification``
- ``TrendingTag``
- ``SearchResults``
- ``TimelineKind``
- ``StatusVisibility``
- ``RelativeTime``
- ``MasthainThemePreset``
- ``StatusDisplayDensity``
- ``MediaDisplayMode``
- ``ProfileTab``
- ``NotificationFilter``
- ``ExploreTab``

### Media, Parsing & Formatting
- ``DecodedImageAsset``
- ``MediaImageDecoder``
- ``MediaFileSaver``
- ``MasthainJSON``
- ``JSONReader``
- ``JSONSlice``
- ``HTMLToRichText``
- ``HTTPCodec``
- ``HTTPResponseView``
- ``BlurHashSIMD``
- ``OwnedBlurHashCache``

### Filtering & Search
- ``FuzzyMatcherSIMD``
- ``StatusFilterEngine``
- ``FilterRule``
- ``FilterDecision``
- ``CompiledFilterChain``
- ``StatusPipeline``

### Memory-Safe Embedded Primitives
- ``SmallUTF8``
- ``OwnedByteBuffer``
- ``ByteCursor``
- ``WireEncoder``
- ``ScopedSocket``
- ``OwnedSlot``
- ``FetchOutcome``
- ``MasthainError``
