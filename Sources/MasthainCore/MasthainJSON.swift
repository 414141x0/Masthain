// MasthainJSON.swift — Zero-copy streaming UTF-8 JSON parser and OutputSpan JSON encoder
// for Mastodon REST v1/v2 APIs (timelines, threads, profiles, search, notifications, trends, mutations).

import Loom
import SIMDKit

// MARK: - Zero-Copy JSON Slice & Streaming Reader

/// A lifetime-bound, non-escapable slice into a raw UTF-8 JSON buffer.
public struct JSONSlice: ~Escapable {
    public let bytes: Span<UInt8>

    @_lifetime(copy bytes)
    public init(_ bytes: Span<UInt8>) {
        self.bytes = bytes
    }
}

/// A non-escapable streaming JSON scanner built over ``ByteCursor`` and 16-byte SIMD scans.
public struct JSONReader: ~Escapable {
    public var cursor: ByteCursor

    @_lifetime(copy bytes)
    public init(_ bytes: Span<UInt8>) {
        self.cursor = ByteCursor(bytes)
    }

    public var isAtEnd: Bool { cursor.isAtEnd }

    @inline(always)
    public mutating func skipWS() {
        cursor.skipWhitespace()
    }

    @inline(always)
    public mutating func consume(_ byte: UInt8) -> Bool {
        skipWS()
        guard cursor.peek == byte else { return false }
        cursor.advance()
        return true
    }

    /// Reads a JSON string value as a zero-copy raw slice (excluding outer quotes) using SIMD scan for `"` and `\`.
    @_lifetime(copy self)
    public mutating func readRawStringSlice() -> JSONSlice? {
        skipWS()
        guard cursor.peek == 0x22 else { return nil }
        cursor.advance()
        let start = cursor.position
        while !cursor.isAtEnd {
            guard let hit = cursor.findNext(where: { ($0 .== 0x22) .| ($0 .== 0x5C) }) else {
                cursor.position = cursor.bytes.count
                return nil
            }
            if cursor.bytes[hit] == 0x22 {
                cursor.position = hit &+ 1
                return JSONSlice(cursor.slice(start, hit))
            }
            cursor.position = min(hit &+ 2, cursor.bytes.count)
        }
        return nil
    }

    /// Decodes a JSON string into a Swift `String`, unescaping `\uXXXX` and UTF-16 surrogates via `OutputSpan<UInt8>`.
    public mutating func readString() -> String? {
        guard let slice = readRawStringSlice() else { return nil }
        return Self.decodeString(slice.bytes)
    }

    /// Reads a short JSON string directly into a stack-allocated ``SmallUTF8`` using 64-byte SIMDKit escape scan.
    public mutating func readSmallUTF8<let N: Int>() -> SmallUTF8<N>? {
        guard let slice = readRawStringSlice() else { return nil }
        if slice.bytes.bytes.firstByte(where: { $0 .== 0x5C }) == nil {
            return SmallUTF8<N>(slice.bytes)
        }
        return SmallUTF8<N>(Self.decodeString(slice.bytes))
    }

    /// Reads an integer JSON number (or numeric string fallback).
    public mutating func readInt() -> Int? {
        skipWS()
        guard let first = cursor.peek else { return nil }
        if first == 0x22 {
            guard let s = readRawStringSlice() else { return nil }
            return Self.parseIntSpan(s.bytes)
        }
        let start = cursor.position
        if first == 0x2D { cursor.advance() }
        while let b = cursor.peek, b >= 0x30 && b <= 0x39 { cursor.advance() }
        if cursor.peek == 0x2E || cursor.peek == 0x65 || cursor.peek == 0x45 {
            while let b = cursor.peek, (b >= 0x30 && b <= 0x39) || b == 0x2E || b == 0x2B || b == 0x2D || b == 0x65 || b == 0x45 {
                cursor.advance()
            }
        }
        return Self.parseIntSpan(cursor.slice(start, cursor.position))
    }

    /// Reads a floating-point JSON number (for example, media duration or focal coordinates).
    public mutating func readDouble() -> Double? {
        skipWS()
        guard let first = cursor.peek else { return nil }
        if first == 0x22 {
            guard let s = readRawStringSlice() else { return nil }
            return Self.parseDoubleSpan(s.bytes)
        }
        let start = cursor.position
        if first == 0x2D || first == 0x2B { cursor.advance() }
        while let b = cursor.peek,
              (b >= 0x30 && b <= 0x39) || b == 0x2E || b == 0x65 || b == 0x45 || b == 0x2D || b == 0x2B
        {
            cursor.advance()
        }
        return Self.parseDoubleSpan(cursor.slice(start, cursor.position))
    }

    /// Reads a JSON Boolean literal (`true` / `false`).
    public mutating func readBool() -> Bool? {
        skipWS()
        if cursor.peek == 0x74 && cursor.position &+ 4 <= cursor.bytes.count {
            if spanEqualsASCII(cursor.slice(cursor.position, cursor.position &+ 4), "true") {
                cursor.advance(4)
                return true
            }
        }
        if cursor.peek == 0x66 && cursor.position &+ 5 <= cursor.bytes.count {
            if spanEqualsASCII(cursor.slice(cursor.position, cursor.position &+ 5), "false") {
                cursor.advance(5)
                return false
            }
        }
        return nil
    }

    /// Consumes a JSON `null` literal if present.
    public mutating func readNull() -> Bool {
        skipWS()
        if cursor.peek == 0x6E && cursor.position &+ 4 <= cursor.bytes.count {
            if spanEqualsASCII(cursor.slice(cursor.position, cursor.position &+ 4), "null") {
                cursor.advance(4)
                return true
            }
        }
        return false
    }

    /// Skips any arbitrary JSON value using a zero-allocation `InlineArray<64, UInt8>` nesting stack.
    public mutating func skipValue() {
        skipWS()
        guard let b = cursor.peek else { return }
        switch b {
        case 0x22:
            _ = readRawStringSlice()
        case 0x7B, 0x5B:
            var stack = InlineArray<64, UInt8>(repeating: 0)
            var depth = 0
            stack[0] = (b == 0x7B) ? 0x7D : 0x5D
            depth = 1
            cursor.advance()
            while depth > 0 && !cursor.isAtEnd {
                guard let hit = cursor.findNext(where: {
                    ($0 .== 0x22) .| ($0 .== 0x7B) .| ($0 .== 0x7D) .| ($0 .== 0x5B) .| ($0 .== 0x5D)
                }) else {
                    cursor.position = cursor.bytes.count
                    return
                }
                let ch = cursor.bytes[hit]
                cursor.position = hit
                if ch == 0x22 {
                    _ = readRawStringSlice()
                } else if ch == 0x7B || ch == 0x5B {
                    if depth < 64 { stack[depth] = (ch == 0x7B) ? 0x7D : 0x5D }
                    depth &+= 1
                    cursor.advance()
                } else {
                    depth &-= 1
                    cursor.advance()
                }
            }
        default:
            while let c = cursor.peek, c != 0x2C && c != 0x7D && c != 0x5D && c != 0x20 && c != 0x0A && c != 0x0D && c != 0x09 {
                cursor.advance()
            }
        }
    }

    @inline(always)
    private static func parseIntSpan(_ s: borrowing Span<UInt8>) -> Int? {
        guard s.count > 0 else { return nil }
        var idx = 0
        var neg = false
        if s[0] == 0x2D { neg = true; idx = 1 }
        guard idx < s.count else { return nil }
        var acc = 0
        var any = false
        while idx < s.count {
            let b = s[idx]
            if b >= 0x30 && b <= 0x39 {
                acc = acc &* 10 &+ Int(b &- 0x30)
                any = true
                idx &+= 1
            } else {
                break
            }
        }
        guard any else { return nil }
        return neg ? -acc : acc
    }

    private static func parseDoubleSpan(_ s: borrowing Span<UInt8>) -> Double? {
        guard s.count > 0 else { return nil }
        var idx = 0
        var neg = false
        if s[0] == 0x2D { neg = true; idx = 1 }
        else if s[0] == 0x2B { idx = 1 }
        guard idx < s.count else { return nil }
        var intPart = 0.0
        var any = false
        while idx < s.count {
            let b = s[idx]
            if b >= 0x30 && b <= 0x39 {
                intPart = intPart * 10.0 + Double(b &- 0x30)
                any = true
                idx &+= 1
            } else {
                break
            }
        }
        var fracPart = 0.0
        var fracScale = 0.1
        if idx < s.count && s[idx] == 0x2E {
            idx &+= 1
            while idx < s.count {
                let b = s[idx]
                if b >= 0x30 && b <= 0x39 {
                    fracPart += Double(b &- 0x30) * fracScale
                    fracScale *= 0.1
                    any = true
                    idx &+= 1
                } else {
                    break
                }
            }
        }
        guard any else { return nil }
        var value = intPart + fracPart
        if idx < s.count && (s[idx] == 0x65 || s[idx] == 0x45) {
            idx &+= 1
            var expNeg = false
            if idx < s.count && s[idx] == 0x2D { expNeg = true; idx &+= 1 }
            else if idx < s.count && s[idx] == 0x2B { idx &+= 1 }
            var exp = 0
            while idx < s.count && s[idx] >= 0x30 && s[idx] <= 0x39 {
                exp = exp &* 10 &+ Int(s[idx] &- 0x30)
                idx &+= 1
            }
            let clampedExp = min(exp, 300)
            var scale = 1.0
            for _ in 0..<clampedExp { scale *= 10.0 }
            value = expNeg ? (value / scale) : (value * scale)
        }
        return neg ? -value : value
    }

    @inline(always)
    private static func hexVal(_ b: UInt8) -> UInt32? {
        if b >= 0x30 && b <= 0x39 { return UInt32(b &- 0x30) }
        if b >= 0x61 && b <= 0x66 { return UInt32(b &- 0x61 &+ 10) }
        if b >= 0x41 && b <= 0x46 { return UInt32(b &- 0x41 &+ 10) }
        return nil
    }

    @inline(always)
    private static func appendUTF8(_ scalar: UInt32, to out: inout OutputSpan<UInt8>) {
        if scalar < 0x80 {
            if out.count < out.capacity { out.append(UInt8(scalar)) }
        } else if scalar < 0x800 {
            if out.count &+ 2 <= out.capacity {
                out.append(UInt8(0xC0 | (scalar >> 6)))
                out.append(UInt8(0x80 | (scalar & 0x3F)))
            }
        } else if scalar < 0x10000 {
            if out.count &+ 3 <= out.capacity {
                out.append(UInt8(0xE0 | (scalar >> 12)))
                out.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
                out.append(UInt8(0x80 | (scalar & 0x3F)))
            }
        } else if scalar <= 0x10FFFF {
            if out.count &+ 4 <= out.capacity {
                out.append(UInt8(0xF0 | (scalar >> 18)))
                out.append(UInt8(0x80 | ((scalar >> 12) & 0x3F)))
                out.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
                out.append(UInt8(0x80 | (scalar & 0x3F)))
            }
        }
    }

    private static func decodeString(_ raw: borrowing Span<UInt8>) -> String {
        var hasEscape = false
        for i in 0..<raw.count where raw[i] == 0x5C { hasEscape = true; break }
        if !hasEscape { return stringFromSpan(raw) }

        let cap = raw.count &+ 16
        let decoded = [UInt8](capacity: cap) { out in
            var i = 0
            while i < raw.count {
                let b = raw[i]
                if b == 0x5C && i &+ 1 < raw.count {
                    let esc = raw[i &+ 1]
                    i &+= 2
                    switch esc {
                    case 0x22: if out.count < out.capacity { out.append(0x22) }
                    case 0x5C: if out.count < out.capacity { out.append(0x5C) }
                    case 0x2F: if out.count < out.capacity { out.append(0x2F) }
                    case 0x62: if out.count < out.capacity { out.append(0x08) }
                    case 0x66: if out.count < out.capacity { out.append(0x0C) }
                    case 0x6E: if out.count < out.capacity { out.append(0x0A) }
                    case 0x72: if out.count < out.capacity { out.append(0x0D) }
                    case 0x74: if out.count < out.capacity { out.append(0x09) }
                    case 0x75:
                        if i &+ 4 <= raw.count,
                           let h0 = hexVal(raw[i]), let h1 = hexVal(raw[i &+ 1]),
                           let h2 = hexVal(raw[i &+ 2]), let h3 = hexVal(raw[i &+ 3])
                        {
                            let u1 = (h0 << 12) | (h1 << 8) | (h2 << 4) | h3
                            i &+= 4
                            if u1 >= 0xD800 && u1 <= 0xDBFF,
                               i &+ 6 <= raw.count,
                               raw[i] == 0x5C && raw[i &+ 1] == 0x75,
                               let l0 = hexVal(raw[i &+ 2]), let l1 = hexVal(raw[i &+ 3]),
                               let l2 = hexVal(raw[i &+ 4]), let l3 = hexVal(raw[i &+ 5])
                            {
                                let u2 = (l0 << 12) | (l1 << 8) | (l2 << 4) | l3
                                if u2 >= 0xDC00 && u2 <= 0xDFFF {
                                    i &+= 6
                                    let cp = 0x10000 &+ ((u1 &- 0xD800) << 10) &+ (u2 &- 0xDC00)
                                    appendUTF8(cp, to: &out)
                                    continue
                                }
                            }
                            appendUTF8(u1, to: &out)
                        }
                    default:
                        if out.count < out.capacity { out.append(esc) }
                    }
                } else {
                    if out.count < out.capacity { out.append(b) }
                    i &+= 1
                }
            }
        }
        return String(decoding: decoded, as: UTF8.self)
    }
}

// MARK: - MasthainJSON API Decoders & Encoders

/// Zero-copy Mastodon REST v1/v2 JSON decoders and `OutputSpan<UInt8>` request encoders.
public enum MasthainJSON {
    private static let palette: InlineArray<8, UInt32> = [
        0x5E5CE6, 0x0A84FF, 0x30D158, 0xFF9F0A,
        0xFF375F, 0xBF5AF2, 0x64D2FF, 0xAC8E68,
    ]

    private static func accentForAcct(_ acct: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for b in acct.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return palette[Int(h & 7)]
    }

    // MARK: Public Entry Points

    /// Parses a JSON array of statuses (`/api/v1/timelines/*`, `/api/v1/trends/statuses`, `/api/v1/bookmarks`).
    public static func parseStatuses(_ bytes: Span<UInt8>, instanceDomain: String) -> [MastodonStatus] {
        var reader = JSONReader(bytes)
        var statuses: [MastodonStatus] = []
        guard reader.consume(0x5B) else { return statuses }
        reader.skipWS()
        while !reader.isAtEnd && reader.cursor.peek != 0x5D {
            if let st = parseStatusObject(&reader, instanceDomain: instanceDomain) {
                statuses.append(st)
            }
            if !reader.consume(0x2C) { break }
        }
        _ = reader.consume(0x5D)
        return statuses
    }

    /// Parses a single Mastodon status JSON object (e.g. response from `POST /api/v1/statuses`).
    public static func parseSingleStatus(_ bytes: Span<UInt8>, instanceDomain: String) -> MastodonStatus? {
        var reader = JSONReader(bytes)
        return parseStatusObject(&reader, instanceDomain: instanceDomain)
    }

    /// Parses `/api/v1/statuses/:id/context` into ancestors and descendants.
    public static func parseStatusContext(_ bytes: Span<UInt8>, instanceDomain: String) -> StatusContext {
        var reader = JSONReader(bytes)
        guard reader.consume(0x7B) else { return StatusContext() }
        var ancestors: [MastodonStatus] = []
        var descendants: [MastodonStatus] = []
        while !reader.isAtEnd && reader.cursor.peek != 0x7D {
            guard let key = reader.readRawStringSlice() else { break }
            guard reader.consume(0x3A) else { break }
            if spanEqualsASCII(key.bytes, "ancestors") {
                if reader.consume(0x5B) {
                    reader.skipWS()
                    while !reader.isAtEnd && reader.cursor.peek != 0x5D {
                        if let st = parseStatusObject(&reader, instanceDomain: instanceDomain) { ancestors.append(st) }
                        if !reader.consume(0x2C) { break }
                    }
                    _ = reader.consume(0x5D)
                } else {
                    reader.skipValue()
                }
            } else if spanEqualsASCII(key.bytes, "descendants") {
                if reader.consume(0x5B) {
                    reader.skipWS()
                    while !reader.isAtEnd && reader.cursor.peek != 0x5D {
                        if let st = parseStatusObject(&reader, instanceDomain: instanceDomain) { descendants.append(st) }
                        if !reader.consume(0x2C) { break }
                    }
                    _ = reader.consume(0x5D)
                } else {
                    reader.skipValue()
                }
            } else {
                reader.skipValue()
            }
            if !reader.consume(0x2C) { break }
        }
        _ = reader.consume(0x7D)
        return StatusContext(ancestors: ancestors, descendants: descendants)
    }

    /// Parses a single Mastodon account object (`/api/v1/accounts/verify_credentials`).
    public static func parseAccount(_ bytes: Span<UInt8>) -> MastodonAccount? {
        var reader = JSONReader(bytes)
        return parseAccountObject(&reader)
    }

    /// Parses `/api/v1/accounts/relationships` JSON array into ``AccountRelationship`` entries.
    public static func parseRelationships(_ bytes: Span<UInt8>) -> [AccountRelationship] {
        var reader = JSONReader(bytes)
        var out: [AccountRelationship] = []
        guard reader.consume(0x5B) else { return out }
        reader.skipWS()
        while !reader.isAtEnd && reader.cursor.peek != 0x5D {
            if let rel = parseRelationshipObject(&reader) { out.append(rel) }
            if !reader.consume(0x2C) { break }
        }
        _ = reader.consume(0x5D)
        return out
    }

    /// Parses a single ``AccountRelationship`` returned by `POST /api/v1/accounts/:id/follow` or `unfollow`.
    public static func parseSingleRelationship(_ bytes: Span<UInt8>) -> AccountRelationship? {
        var reader = JSONReader(bytes)
        return parseRelationshipObject(&reader)
    }

    private static func parseRelationshipObject(_ r: inout JSONReader) -> AccountRelationship? {
        guard r.consume(0x7B) else { r.skipValue(); return nil }
        var id = ""
        var following = false
        var followedBy = false
        var muting = false
        var blocking = false
        var requested = false
        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let k = r.readRawStringSlice(), r.consume(0x3A) else { break }
            let kb = k.bytes
            if spanEqualsASCII(kb, "id") { id = r.readString() ?? id }
            else if spanEqualsASCII(kb, "following") { following = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "followed_by") { followedBy = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "muting") { muting = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "blocking") { blocking = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "requested") { requested = r.readBool() ?? false }
            else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        guard !id.isEmpty else { return nil }
        return AccountRelationship(
            id: id,
            following: following,
            followedBy: followedBy,
            muting: muting,
            blocking: blocking,
            requested: requested
        )
    }

    /// Parses `/api/v1/notifications`.
    public static func parseNotifications(_ bytes: Span<UInt8>, instanceDomain: String) -> [MastodonNotification] {
        var reader = JSONReader(bytes)
        var out: [MastodonNotification] = []
        guard reader.consume(0x5B) else { return out }
        reader.skipWS()
        while !reader.isAtEnd && reader.cursor.peek != 0x5D {
            if let n = parseNotificationObject(&reader, instanceDomain: instanceDomain) {
                out.append(n)
            }
            if !reader.consume(0x2C) { break }
        }
        _ = reader.consume(0x5D)
        return out
    }

    /// Parses `/api/v1/trends/tags`.
    public static func parseTrendingTags(_ bytes: Span<UInt8>) -> [TrendingTag] {
        var reader = JSONReader(bytes)
        var tags: [TrendingTag] = []
        guard reader.consume(0x5B) else { return tags }
        reader.skipWS()
        while !reader.isAtEnd && reader.cursor.peek != 0x5D {
            if let tag = parseTrendingTagObject(&reader) { tags.append(tag) }
            if !reader.consume(0x2C) { break }
        }
        _ = reader.consume(0x5D)
        return tags
    }

    /// Parses `/api/v1/trends/links` into OpenGraph ``MastodonCard`` items.
    public static func parseTrendingLinks(_ bytes: Span<UInt8>) -> [MastodonCard] {
        var reader = JSONReader(bytes)
        var links: [MastodonCard] = []
        guard reader.consume(0x5B) else { return links }
        reader.skipWS()
        while !reader.isAtEnd && reader.cursor.peek != 0x5D {
            if let card = parseCardObject(&reader) { links.append(card) }
            if !reader.consume(0x2C) { break }
        }
        _ = reader.consume(0x5D)
        return links
    }

    /// Parses `/api/v2/search` into combined accounts, statuses, and hashtags.
    public static func parseSearchResults(_ bytes: Span<UInt8>, instanceDomain: String) -> SearchResults {
        var reader = JSONReader(bytes)
        guard reader.consume(0x7B) else { return SearchResults() }
        var accounts: [MastodonAccount] = []
        var statuses: [MastodonStatus] = []
        var hashtags: [TrendingTag] = []

        while !reader.isAtEnd && reader.cursor.peek != 0x7D {
            guard let key = reader.readRawStringSlice() else { break }
            guard reader.consume(0x3A) else { break }
            if spanEqualsASCII(key.bytes, "accounts") {
                if reader.consume(0x5B) {
                    reader.skipWS()
                    while !reader.isAtEnd && reader.cursor.peek != 0x5D {
                        if let a = parseAccountObject(&reader) { accounts.append(a) }
                        if !reader.consume(0x2C) { break }
                    }
                    _ = reader.consume(0x5D)
                } else { reader.skipValue() }
            } else if spanEqualsASCII(key.bytes, "statuses") {
                if reader.consume(0x5B) {
                    reader.skipWS()
                    while !reader.isAtEnd && reader.cursor.peek != 0x5D {
                        if let s = parseStatusObject(&reader, instanceDomain: instanceDomain) { statuses.append(s) }
                        if !reader.consume(0x2C) { break }
                    }
                    _ = reader.consume(0x5D)
                } else { reader.skipValue() }
            } else if spanEqualsASCII(key.bytes, "hashtags") {
                if reader.consume(0x5B) {
                    reader.skipWS()
                    while !reader.isAtEnd && reader.cursor.peek != 0x5D {
                        if let t = parseTrendingTagObject(&reader) { hashtags.append(t) }
                        if !reader.consume(0x2C) { break }
                    }
                    _ = reader.consume(0x5D)
                } else { reader.skipValue() }
            } else {
                reader.skipValue()
            }
            if !reader.consume(0x2C) { break }
        }
        _ = reader.consume(0x7D)
        return SearchResults(accounts: accounts, statuses: statuses, hashtags: hashtags)
    }

    // MARK: Zero-Copy Request JSON Encoding

    /// Writes a properly escaped JSON string literal (`"..."`) directly into an `OutputSpan<UInt8>`.
    public static func writeEscapedString(_ value: String, into out: inout OutputSpan<UInt8>) {
        if out.count < out.capacity { out.append(0x22) }
        let bytes = value.utf8Span.span
        for i in 0..<bytes.count {
            let b = bytes[i]
            switch b {
            case 0x22: WireEncoder.writeASCII("\\\"", into: &out)
            case 0x5C: WireEncoder.writeASCII("\\\\", into: &out)
            case 0x0A: WireEncoder.writeASCII("\\n", into: &out)
            case 0x0D: WireEncoder.writeASCII("\\r", into: &out)
            case 0x09: WireEncoder.writeASCII("\\t", into: &out)
            default:
                if b >= 0x20, out.count < out.capacity { out.append(b) }
            }
        }
        if out.count < out.capacity { out.append(0x22) }
    }

    /// Encodes a `POST /api/v1/statuses` JSON payload directly into `[UInt8]` via `OutputSpan<UInt8>`.
    public static func encodeCreateStatus(
        status: String,
        spoilerText: String,
        visibility: StatusVisibility,
        inReplyToId: String?,
        pollOptions: [String],
        sensitive: Bool = false,
        pollExpiresIn: Int = 86400,
        pollMultiple: Bool = false
    ) -> [UInt8] {
        let cap = status.utf8.count &* 2 &+ spoilerText.utf8.count &* 2 &+ 768
        return [UInt8](capacity: cap) { out in
            WireEncoder.writeASCII("{\"status\":", into: &out)
            writeEscapedString(status, into: &out)
            WireEncoder.writeASCII(",\"visibility\":", into: &out)
            writeEscapedString(visibility.apiName, into: &out)
            if sensitive {
                WireEncoder.writeASCII(",\"sensitive\":true", into: &out)
            }
            if !spoilerText.isEmpty {
                WireEncoder.writeASCII(",\"spoiler_text\":", into: &out)
                writeEscapedString(spoilerText, into: &out)
            }
            if let replyId = inReplyToId, !replyId.isEmpty {
                WireEncoder.writeASCII(",\"in_reply_to_id\":", into: &out)
                writeEscapedString(replyId, into: &out)
            }
            let validOpts = pollOptions.filter { !$0.isEmpty }
            if validOpts.count >= 2 {
                WireEncoder.writeASCII(",\"poll\":{\"options\":[", into: &out)
                for idx in validOpts.indices {
                    if idx > 0 { WireEncoder.writeASCII(",", into: &out) }
                    writeEscapedString(validOpts[idx], into: &out)
                }
                WireEncoder.writeASCII("],\"expires_in\":", into: &out)
                WireEncoder.writeInt(max(pollExpiresIn, 300), into: &out)
                if pollMultiple {
                    WireEncoder.writeASCII(",\"multiple\":true", into: &out)
                }
                WireEncoder.writeASCII("}", into: &out)
            }
            WireEncoder.writeASCII("}", into: &out)
        }
    }

    // MARK: OAuth 2.0 App Registration & Token Exchange Codecs

    /// OAuth 2.0 client credentials registered dynamically via `POST /api/v1/apps`.
    public struct OAuthAppRegistration: Equatable, Sendable {
        public let clientID: String
        public let clientSecret: String
        public init(clientID: String, clientSecret: String) {
            self.clientID = clientID
            self.clientSecret = clientSecret
        }
    }

    /// Encodes a `POST /api/v1/apps` JSON registration payload via `OutputSpan<UInt8>`.
    public static func encodeRegisterOAuthApp(
        clientName: String,
        redirectURI: String,
        scopes: String = "read write follow push",
        website: String = "https://github.com/typealias/masthain"
    ) -> [UInt8] {
        let cap = clientName.utf8.count &+ redirectURI.utf8.count &+ scopes.utf8.count &+ website.utf8.count &+ 256
        return [UInt8](capacity: cap) { out in
            WireEncoder.writeASCII("{\"client_name\":", into: &out)
            writeEscapedString(clientName, into: &out)
            WireEncoder.writeASCII(",\"redirect_uris\":", into: &out)
            writeEscapedString(redirectURI, into: &out)
            WireEncoder.writeASCII(",\"scopes\":", into: &out)
            writeEscapedString(scopes, into: &out)
            WireEncoder.writeASCII(",\"website\":", into: &out)
            writeEscapedString(website, into: &out)
            WireEncoder.writeASCII("}", into: &out)
        }
    }

    /// Parses `client_id` and `client_secret` from `POST /api/v1/apps`.
    public static func parseOAuthApp(_ bytes: Span<UInt8>) -> OAuthAppRegistration? {
        var r = JSONReader(bytes)
        guard r.consume(0x7B) else { return nil }
        var clientID = ""
        var clientSecret = ""
        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let k = r.readRawStringSlice(), r.consume(0x3A) else { break }
            if spanEqualsASCII(k.bytes, "client_id") { clientID = r.readString() ?? "" }
            else if spanEqualsASCII(k.bytes, "client_secret") { clientSecret = r.readString() ?? "" }
            else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        guard !clientID.isEmpty, !clientSecret.isEmpty else { return nil }
        return OAuthAppRegistration(clientID: clientID, clientSecret: clientSecret)
    }

    /// Encodes a `POST /oauth/token` authorization code exchange payload via `OutputSpan<UInt8>`.
    public static func encodeOAuthTokenExchange(
        clientID: String,
        clientSecret: String,
        redirectURI: String,
        code: String,
        scopes: String = "read write follow push"
    ) -> [UInt8] {
        let cap = clientID.utf8.count &+ clientSecret.utf8.count &+ redirectURI.utf8.count &+ code.utf8.count &+ 256
        return [UInt8](capacity: cap) { out in
            WireEncoder.writeASCII("{\"grant_type\":\"authorization_code\",\"client_id\":", into: &out)
            writeEscapedString(clientID, into: &out)
            WireEncoder.writeASCII(",\"client_secret\":", into: &out)
            writeEscapedString(clientSecret, into: &out)
            WireEncoder.writeASCII(",\"redirect_uri\":", into: &out)
            writeEscapedString(redirectURI, into: &out)
            WireEncoder.writeASCII(",\"scope\":", into: &out)
            writeEscapedString(scopes, into: &out)
            WireEncoder.writeASCII(",\"code\":", into: &out)
            writeEscapedString(code, into: &out)
            WireEncoder.writeASCII("}", into: &out)
        }
    }

    /// Parses `access_token` from `POST /oauth/token`.
    public static func parseOAuthAccessToken(_ bytes: Span<UInt8>) -> String? {
        var r = JSONReader(bytes)
        guard r.consume(0x7B) else { return nil }
        var token = ""
        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let k = r.readRawStringSlice(), r.consume(0x3A) else { break }
            if spanEqualsASCII(k.bytes, "access_token") { token = r.readString() ?? "" }
            else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        return token.isEmpty ? nil : token
    }

    // MARK: Internal Object Decoders

    private static func parseNotificationObject(_ r: inout JSONReader, instanceDomain: String) -> MastodonNotification? {
        guard r.consume(0x7B) else { return nil }
        var id = ""
        var kind = NotificationKind.mention
        var account: MastodonAccount? = nil
        var status: MastodonStatus? = nil
        var createdAt = SmallUTF8<32>()

        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let key = r.readRawStringSlice() else { break }
            guard r.consume(0x3A) else { break }
            let kb = key.bytes
            if spanEqualsASCII(kb, "id") {
                id = r.readString() ?? id
            } else if spanEqualsASCII(kb, "type") {
                if let t = r.readRawStringSlice() { kind = NotificationKind.fromAPI(t.bytes) }
                else { r.skipValue() }
            } else if spanEqualsASCII(kb, "created_at") {
                createdAt = r.readSmallUTF8() ?? createdAt
            } else if spanEqualsASCII(kb, "account") {
                account = parseAccountObject(&r)
            } else if spanEqualsASCII(kb, "status") {
                if !r.readNull() { status = parseStatusObject(&r, instanceDomain: instanceDomain) }
            } else {
                r.skipValue()
            }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        guard !id.isEmpty, let account else { return nil }
        return MastodonNotification(
            id: id,
            kind: kind,
            account: account,
            status: status,
            relativeTime: RelativeTime.format(iso8601: createdAt.span)
        )
    }

    private static func parseStatusObject(_ r: inout JSONReader, instanceDomain: String) -> MastodonStatus? {
        guard r.consume(0x7B) else { return nil }

        var id = ""
        var url = ""
        var createdAt = SmallUTF8<32>()
        var account: MastodonAccount? = nil
        var reblog: MastodonStatus? = nil
        var contentHTML = ""
        var spoilerText = ""
        var visibility = StatusVisibility.public
        var sensitive = false
        var inReplyToId: String? = nil
        var repliesCount = 0
        var reblogsCount = 0
        var favouritesCount = 0
        var reblogged = false
        var favourited = false
        var bookmarked = false
        var attachments: [MastodonAttachment] = []
        var poll: MastodonPoll? = nil
        var card: MastodonCard? = nil
        var tags: [String] = []
        var language = SmallUTF8<8>("en")

        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let key = r.readRawStringSlice() else { break }
            guard r.consume(0x3A) else { break }
            let kb = key.bytes

            if spanEqualsASCII(kb, "id") {
                id = r.readString() ?? id
            } else if spanEqualsASCII(kb, "url") {
                if !r.readNull() { url = r.readString() ?? url }
            } else if spanEqualsASCII(kb, "created_at") {
                createdAt = r.readSmallUTF8() ?? createdAt
            } else if spanEqualsASCII(kb, "content") {
                contentHTML = r.readString() ?? ""
            } else if spanEqualsASCII(kb, "spoiler_text") {
                spoilerText = r.readString() ?? ""
            } else if spanEqualsASCII(kb, "visibility") {
                if let v = r.readRawStringSlice() { visibility = StatusVisibility.fromAPI(v.bytes) }
                else { r.skipValue() }
            } else if spanEqualsASCII(kb, "sensitive") {
                sensitive = r.readBool() ?? false
            } else if spanEqualsASCII(kb, "in_reply_to_id") {
                if !r.readNull() { inReplyToId = r.readString() }
            } else if spanEqualsASCII(kb, "replies_count") {
                repliesCount = r.readInt() ?? 0
            } else if spanEqualsASCII(kb, "reblogs_count") {
                reblogsCount = r.readInt() ?? 0
            } else if spanEqualsASCII(kb, "favourites_count") {
                favouritesCount = r.readInt() ?? 0
            } else if spanEqualsASCII(kb, "reblogged") {
                reblogged = r.readBool() ?? false
            } else if spanEqualsASCII(kb, "favourited") {
                favourited = r.readBool() ?? false
            } else if spanEqualsASCII(kb, "bookmarked") {
                bookmarked = r.readBool() ?? false
            } else if spanEqualsASCII(kb, "language") {
                if !r.readNull() { language = r.readSmallUTF8() ?? language }
            } else if spanEqualsASCII(kb, "account") {
                account = parseAccountObject(&r)
            } else if spanEqualsASCII(kb, "reblog") {
                if !r.readNull() { reblog = parseStatusObject(&r, instanceDomain: instanceDomain) }
            } else if spanEqualsASCII(kb, "media_attachments") {
                attachments = parseAttachmentsArray(&r)
            } else if spanEqualsASCII(kb, "poll") {
                if !r.readNull() { poll = parsePollObject(&r) }
            } else if spanEqualsASCII(kb, "card") {
                if !r.readNull() { card = parseCardObject(&r) }
            } else if spanEqualsASCII(kb, "tags") {
                tags = parseTagNamesArray(&r)
            } else {
                r.skipValue()
            }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)

        if let boosted = reblog, let booster = account {
            return MastodonStatus(
                id: boosted.id,
                url: boosted.url,
                createdAt: boosted.createdAt,
                relativeTime: boosted.relativeTime,
                account: boosted.account,
                rebloggedBy: booster,
                contentHTML: boosted.contentHTML,
                spoilerText: boosted.spoilerText,
                visibility: boosted.visibility,
                sensitive: boosted.sensitive,
                inReplyToId: boosted.inReplyToId,
                repliesCount: boosted.repliesCount,
                reblogsCount: boosted.reblogsCount,
                favouritesCount: boosted.favouritesCount,
                reblogged: boosted.reblogged || reblogged,
                favourited: boosted.favourited || favourited,
                bookmarked: boosted.bookmarked || bookmarked,
                attachments: boosted.attachments,
                poll: boosted.poll,
                card: boosted.card,
                tags: boosted.tags,
                instanceDomain: instanceDomain,
                language: boosted.language
            )
        }

        guard !id.isEmpty, let author = account else { return nil }
        return MastodonStatus(
            id: id,
            url: url,
            createdAt: createdAt,
            account: author,
            contentHTML: contentHTML,
            spoilerText: spoilerText,
            visibility: visibility,
            sensitive: sensitive,
            inReplyToId: inReplyToId,
            repliesCount: repliesCount,
            reblogsCount: reblogsCount,
            favouritesCount: favouritesCount,
            reblogged: reblogged,
            favourited: favourited,
            bookmarked: bookmarked,
            attachments: attachments,
            poll: poll,
            card: card,
            tags: tags,
            instanceDomain: instanceDomain,
            language: language
        )
    }

    private static func parseAccountObject(_ r: inout JSONReader) -> MastodonAccount? {
        guard r.consume(0x7B) else { return nil }
        var id = ""
        var username = ""
        var acct = ""
        var displayName = ""
        var noteHTML = ""
        var url = ""
        var avatarURL = ""
        var avatarStaticURL = ""
        var headerURL = ""
        var headerStaticURL = ""
        var createdAt = SmallUTF8<32>()
        var followers = 0
        var following = 0
        var statuses = 0
        var bot = false
        var locked = false
        var fields: [ProfileField] = []

        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let key = r.readRawStringSlice() else { break }
            guard r.consume(0x3A) else { break }
            let kb = key.bytes

            if spanEqualsASCII(kb, "id") { id = r.readString() ?? id }
            else if spanEqualsASCII(kb, "username") { username = r.readString() ?? username }
            else if spanEqualsASCII(kb, "acct") { acct = r.readString() ?? acct }
            else if spanEqualsASCII(kb, "display_name") { displayName = r.readString() ?? displayName }
            else if spanEqualsASCII(kb, "note") { noteHTML = r.readString() ?? noteHTML }
            else if spanEqualsASCII(kb, "url") { url = r.readString() ?? url }
            else if spanEqualsASCII(kb, "created_at") { createdAt = r.readSmallUTF8() ?? createdAt }
            else if spanEqualsASCII(kb, "avatar") { avatarURL = r.readString() ?? avatarURL }
            else if spanEqualsASCII(kb, "avatar_static") { avatarStaticURL = r.readString() ?? avatarStaticURL }
            else if spanEqualsASCII(kb, "header") { headerURL = r.readString() ?? headerURL }
            else if spanEqualsASCII(kb, "header_static") { headerStaticURL = r.readString() ?? headerStaticURL }
            else if spanEqualsASCII(kb, "followers_count") { followers = r.readInt() ?? 0 }
            else if spanEqualsASCII(kb, "following_count") { following = r.readInt() ?? 0 }
            else if spanEqualsASCII(kb, "statuses_count") { statuses = r.readInt() ?? 0 }
            else if spanEqualsASCII(kb, "bot") { bot = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "locked") { locked = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "fields") { fields = parseFieldsArray(&r) }
            else { r.skipValue() }

            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        guard !id.isEmpty else { return nil }
        let effectiveAcct = acct.isEmpty ? username : acct
        let chosenAvatar = avatarStaticURL.isEmpty ? avatarURL : avatarStaticURL
        let chosenHeader = headerStaticURL.isEmpty ? headerURL : headerStaticURL
        return MastodonAccount(
            id: id,
            username: username,
            acct: effectiveAcct,
            displayName: displayName,
            noteHTML: noteHTML,
            url: url,
            avatarURL: chosenAvatar,
            animatedAvatarURL: avatarURL.isEmpty ? chosenAvatar : avatarURL,
            headerURL: chosenHeader,
            createdAt: createdAt,
            avatarColorHex: accentForAcct(effectiveAcct),
            followersCount: followers,
            followingCount: following,
            statusesCount: statuses,
            isBot: bot,
            isLocked: locked,
            fields: fields
        )
    }

    private static func parseFieldsArray(_ r: inout JSONReader) -> [ProfileField] {
        var out: [ProfileField] = []
        guard r.consume(0x5B) else { r.skipValue(); return out }
        r.skipWS()
        while !r.isAtEnd && r.cursor.peek != 0x5D {
            if r.consume(0x7B) {
                var name = ""
                var value = ""
                var verified = false
                while !r.isAtEnd && r.cursor.peek != 0x7D {
                    guard let key = r.readRawStringSlice() else { break }
                    guard r.consume(0x3A) else { break }
                    if spanEqualsASCII(key.bytes, "name") { name = r.readString() ?? "" }
                    else if spanEqualsASCII(key.bytes, "value") { value = r.readString() ?? "" }
                    else if spanEqualsASCII(key.bytes, "verified_at") {
                        if !r.readNull() { _ = r.readString(); verified = true }
                    } else { r.skipValue() }
                    if !r.consume(0x2C) { break }
                }
                _ = r.consume(0x7D)
                if !name.isEmpty {
                    let cleanValue = HTMLToRichText.convert(value).string
                    out.append(ProfileField(name: name, value: cleanValue.isEmpty ? value : cleanValue, isVerified: verified))
                }
            } else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x5D)
        return out
    }

    private static func parseAttachmentsArray(_ r: inout JSONReader) -> [MastodonAttachment] {
        var out: [MastodonAttachment] = []
        guard r.consume(0x5B) else { r.skipValue(); return out }
        r.skipWS()
        while !r.isAtEnd && r.cursor.peek != 0x5D {
            if r.consume(0x7B) {
                var id = ""
                var kind = MediaKind.image
                var url = ""
                var previewURL = ""
                var remoteURL = ""
                var alt = ""
                var blurHash = SmallUTF8<48>()
                var origW = 0
                var origH = 0
                var smallW = 0
                var smallH = 0
                var duration = 0.0
                var focusX: Float = 0
                var focusY: Float = 0
                while !r.isAtEnd && r.cursor.peek != 0x7D {
                    guard let key = r.readRawStringSlice() else { break }
                    guard r.consume(0x3A) else { break }
                    let kb = key.bytes
                    if spanEqualsASCII(kb, "id") { id = r.readString() ?? id }
                    else if spanEqualsASCII(kb, "type") {
                        if let t = r.readRawStringSlice() { kind = MediaKind.fromAPI(t.bytes) }
                        else { r.skipValue() }
                    } else if spanEqualsASCII(kb, "url") {
                        if !r.readNull() { url = r.readString() ?? url }
                    } else if spanEqualsASCII(kb, "preview_url") {
                        if !r.readNull() { previewURL = r.readString() ?? previewURL }
                    } else if spanEqualsASCII(kb, "remote_url") {
                        if !r.readNull() { remoteURL = r.readString() ?? remoteURL }
                    } else if spanEqualsASCII(kb, "description") {
                        if !r.readNull() { alt = r.readString() ?? "" }
                    } else if spanEqualsASCII(kb, "blurhash") {
                        if !r.readNull(), let bh: SmallUTF8<48> = r.readSmallUTF8(), !bh.isEmpty { blurHash = bh }
                    } else if spanEqualsASCII(kb, "meta") {
                        if r.consume(0x7B) {
                            while !r.isAtEnd && r.cursor.peek != 0x7D {
                                guard let mk = r.readRawStringSlice() else { break }
                                guard r.consume(0x3A) else { break }
                                if spanEqualsASCII(mk.bytes, "original") {
                                    if r.consume(0x7B) {
                                        while !r.isAtEnd && r.cursor.peek != 0x7D {
                                            guard let dk = r.readRawStringSlice() else { break }
                                            guard r.consume(0x3A) else { break }
                                            if spanEqualsASCII(dk.bytes, "width") { origW = r.readInt() ?? origW }
                                            else if spanEqualsASCII(dk.bytes, "height") { origH = r.readInt() ?? origH }
                                            else if spanEqualsASCII(dk.bytes, "duration") { duration = r.readDouble() ?? duration }
                                            else { r.skipValue() }
                                            if !r.consume(0x2C) { break }
                                        }
                                        _ = r.consume(0x7D)
                                    } else { r.skipValue() }
                                } else if spanEqualsASCII(mk.bytes, "small") {
                                    if r.consume(0x7B) {
                                        while !r.isAtEnd && r.cursor.peek != 0x7D {
                                            guard let dk = r.readRawStringSlice() else { break }
                                            guard r.consume(0x3A) else { break }
                                            if spanEqualsASCII(dk.bytes, "width") { smallW = r.readInt() ?? smallW }
                                            else if spanEqualsASCII(dk.bytes, "height") { smallH = r.readInt() ?? smallH }
                                            else { r.skipValue() }
                                            if !r.consume(0x2C) { break }
                                        }
                                        _ = r.consume(0x7D)
                                    } else { r.skipValue() }
                                } else if spanEqualsASCII(mk.bytes, "focus") {
                                    if r.consume(0x7B) {
                                        while !r.isAtEnd && r.cursor.peek != 0x7D {
                                            guard let fk = r.readRawStringSlice() else { break }
                                            guard r.consume(0x3A) else { break }
                                            if spanEqualsASCII(fk.bytes, "x") { focusX = Float(r.readDouble() ?? 0) }
                                            else if spanEqualsASCII(fk.bytes, "y") { focusY = Float(r.readDouble() ?? 0) }
                                            else { r.skipValue() }
                                            if !r.consume(0x2C) { break }
                                        }
                                        _ = r.consume(0x7D)
                                    } else { r.skipValue() }
                                } else if spanEqualsASCII(mk.bytes, "duration") {
                                    duration = r.readDouble() ?? duration
                                } else { r.skipValue() }
                                if !r.consume(0x2C) { break }
                            }
                            _ = r.consume(0x7D)
                        } else { r.skipValue() }
                    } else { r.skipValue() }
                    if !r.consume(0x2C) { break }
                }
                _ = r.consume(0x7D)
                if !id.isEmpty {
                    let finalW = origW > 0 ? origW : (smallW > 0 ? smallW : 1200)
                    let finalH = origH > 0 ? origH : (smallH > 0 ? smallH : 800)
                    out.append(MastodonAttachment(
                        id: id,
                        kind: kind,
                        url: url,
                        previewURL: previewURL,
                        remoteURL: remoteURL,
                        altText: alt,
                        blurHash: blurHash,
                        width: max(finalW, 1),
                        height: max(finalH, 1),
                        duration: max(duration, 0),
                        focusX: focusX,
                        focusY: focusY
                    ))
                }
            } else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x5D)
        return out
    }

    private static func parsePollObject(_ r: inout JSONReader) -> MastodonPoll? {
        guard r.consume(0x7B) else { r.skipValue(); return nil }
        var id = ""
        var multiple = false
        var expired = false
        var voted = false
        var votesCount = 0
        var options: [PollOption] = []
        var ownVotes: [Int] = []

        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let key = r.readRawStringSlice() else { break }
            guard r.consume(0x3A) else { break }
            let kb = key.bytes
            if spanEqualsASCII(kb, "id") { id = r.readString() ?? id }
            else if spanEqualsASCII(kb, "multiple") { multiple = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "expired") { expired = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "voted") { voted = r.readBool() ?? false }
            else if spanEqualsASCII(kb, "votes_count") { votesCount = r.readInt() ?? 0 }
            else if spanEqualsASCII(kb, "own_votes") {
                if r.consume(0x5B) {
                    r.skipWS()
                    while !r.isAtEnd && r.cursor.peek != 0x5D {
                        if let idx = r.readInt() { ownVotes.append(idx) } else { r.skipValue() }
                        if !r.consume(0x2C) { break }
                    }
                    _ = r.consume(0x5D)
                } else { r.skipValue() }
            } else if spanEqualsASCII(kb, "options") {
                if r.consume(0x5B) {
                    r.skipWS()
                    while !r.isAtEnd && r.cursor.peek != 0x5D {
                        if r.consume(0x7B) {
                            var title = ""
                            var votes = 0
                            while !r.isAtEnd && r.cursor.peek != 0x7D {
                                guard let ok = r.readRawStringSlice() else { break }
                                guard r.consume(0x3A) else { break }
                                if spanEqualsASCII(ok.bytes, "title") { title = r.readString() ?? "" }
                                else if spanEqualsASCII(ok.bytes, "votes_count") { if !r.readNull() { votes = r.readInt() ?? 0 } }
                                else { r.skipValue() }
                                if !r.consume(0x2C) { break }
                            }
                            _ = r.consume(0x7D)
                            if !title.isEmpty { options.append(PollOption(title: title, votesCount: votes)) }
                        } else { r.skipValue() }
                        if !r.consume(0x2C) { break }
                    }
                    _ = r.consume(0x5D)
                } else { r.skipValue() }
            } else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        guard !id.isEmpty && !options.isEmpty else { return nil }
        return MastodonPoll(
            id: id, multiple: multiple, expired: expired, voted: voted,
            ownVotes: ownVotes, votesCount: votesCount, options: options,
            expiresLabel: expired ? "Closed" : "Open"
        )
    }

    private static func parseCardObject(_ r: inout JSONReader) -> MastodonCard? {
        guard r.consume(0x7B) else { r.skipValue(); return nil }
        var url = ""
        var title = ""
        var desc = ""
        var provider = ""
        var imageURL = ""
        var blurHash = SmallUTF8<48>()
        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let key = r.readRawStringSlice() else { break }
            guard r.consume(0x3A) else { break }
            let kb = key.bytes
            if spanEqualsASCII(kb, "url") { url = r.readString() ?? "" }
            else if spanEqualsASCII(kb, "title") { title = r.readString() ?? "" }
            else if spanEqualsASCII(kb, "description") { desc = r.readString() ?? "" }
            else if spanEqualsASCII(kb, "provider_name") { provider = r.readString() ?? "" }
            else if spanEqualsASCII(kb, "image") { if !r.readNull() { imageURL = r.readString() ?? "" } }
            else if spanEqualsASCII(kb, "blurhash") {
                if !r.readNull(), let bh: SmallUTF8<48> = r.readSmallUTF8() { blurHash = bh }
            } else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        guard !title.isEmpty else { return nil }
        return MastodonCard(url: url, title: title, description: desc, providerName: provider, imageURL: imageURL, blurHash: blurHash)
    }

    private static func parseTagNamesArray(_ r: inout JSONReader) -> [String] {
        var out: [String] = []
        guard r.consume(0x5B) else { r.skipValue(); return out }
        r.skipWS()
        while !r.isAtEnd && r.cursor.peek != 0x5D {
            if r.consume(0x7B) {
                var name = ""
                while !r.isAtEnd && r.cursor.peek != 0x7D {
                    guard let k = r.readRawStringSlice() else { break }
                    guard r.consume(0x3A) else { break }
                    if spanEqualsASCII(k.bytes, "name") { name = r.readString() ?? "" }
                    else { r.skipValue() }
                    if !r.consume(0x2C) { break }
                }
                _ = r.consume(0x7D)
                if !name.isEmpty { out.append(name) }
            } else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x5D)
        return out
    }

    private static func parseTrendingTagObject(_ r: inout JSONReader) -> TrendingTag? {
        guard r.consume(0x7B) else { return nil }
        var name = ""
        var url = ""
        var totalUses = 0
        var totalAccounts = 0

        while !r.isAtEnd && r.cursor.peek != 0x7D {
            guard let k = r.readRawStringSlice() else { break }
            guard r.consume(0x3A) else { break }
            if spanEqualsASCII(k.bytes, "name") { name = r.readString() ?? "" }
            else if spanEqualsASCII(k.bytes, "url") { url = r.readString() ?? "" }
            else if spanEqualsASCII(k.bytes, "history") {
                if r.consume(0x5B) {
                    r.skipWS()
                    while !r.isAtEnd && r.cursor.peek != 0x5D {
                        if r.consume(0x7B) {
                            while !r.isAtEnd && r.cursor.peek != 0x7D {
                                guard let hk = r.readRawStringSlice() else { break }
                                guard r.consume(0x3A) else { break }
                                if spanEqualsASCII(hk.bytes, "uses") { totalUses &+= r.readInt() ?? 0 }
                                else if spanEqualsASCII(hk.bytes, "accounts") { totalAccounts &+= r.readInt() ?? 0 }
                                else { r.skipValue() }
                                if !r.consume(0x2C) { break }
                            }
                            _ = r.consume(0x7D)
                        } else { r.skipValue() }
                        if !r.consume(0x2C) { break }
                    }
                    _ = r.consume(0x5D)
                } else { r.skipValue() }
            } else { r.skipValue() }
            if !r.consume(0x2C) { break }
        }
        _ = r.consume(0x7D)
        guard !name.isEmpty else { return nil }
        return TrendingTag(name: name, url: url, totalUses: totalUses, totalAccounts: totalAccounts)
    }
}
