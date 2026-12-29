# Embedded Performance Architecture

How ``MasthainCore`` combines Swift 6.5 ownership, spans, SIMD, and link-fast static dead-stripping.

## Overview

Masthain compiles cleanly under `-enable-experimental-feature Embedded`, `-strict-memory-safety`, and `-warnings-as-errors` for both macOS and iOS (`arm64-apple-ios27.0`, `apple-a15`).

### Zero-Copy Network-to-UI Pipeline

1. **Bounded POSIX Transport**: `CMasthainNet` annotates every C pointer with `__sized_by` and `__noescape`, exposing safe `RawSpan` and `MutableRawSpan` entry points to Swift without any `unsafe` block.
2. **Single-Owner Arenas**: ``OwnedByteBuffer`` wraps `UniqueArray<UInt8>` so response payloads are borrowed into ``MasthainJSON`` via `Span<UInt8>` with zero extra copies.
3. **Inline Value Storage**: ``SmallUTF8`` (`InlineArray<Capacity, UInt8>`) stores BlurHash digests, ISO-8601 timestamps, and language codes inline on the stack.
4. **Monomorphized Pipelines**: ``StatusPipeline`` and ``CompiledFilterChain`` fuse noncopyable-capable stages and `borrowing MastodonStatus` predicates via generic combinators (`StageChain` / `PredicateChain`), eliminating `[any Filter]` boxing and ARC traffic.
5. **Typed Throws & RAII**: ``MasthainError`` avoids existential `any Error` allocations, and ``ScopedSocket`` guarantees single-close POSIX descriptor safety via `discard self` and `deinit`.
6. **Link-Fast Stripping**: Release binaries link with `-dead_strip -dead_strip_dylibs -x -no_exported_symbols`, minimizing `__DATA` dirty pages and keeping pure Embedded Swift binaries at 3 dylibs (`libSystem.B.dylib` plus `CLoomSystem` audio).
