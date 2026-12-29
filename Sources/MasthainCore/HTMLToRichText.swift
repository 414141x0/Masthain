// HTMLToRichText.swift — Streaming zero-copy Mastodon HTML to Loom.RichText converter over UTF8Span.

public import Loom
import SIMDKit

/// Streaming Mastodon HTML-to-``RichText`` converter operating directly on `UTF8Span`.
///
/// Handles Mastodon's standard markup semantics (`<p>`, `<br>`, `<span class="invisible">`,
/// `<span class="ellipsis">`, `<span class="quote-inline">`, `<strong>`/`<em>`/`<code>`,
/// `<a href="...">`, and named/numeric HTML entities) without WebKit, libxml2, or Foundation.
public enum HTMLToRichText {
    /// Converts Mastodon status or bio HTML directly into a styled `Loom.RichText`.
    ///
    /// - Parameters:
    ///   - html: Raw HTML string returned by the Mastodon API.
    ///   - isDark: Selects link tint contrast for dark or light appearance.
    /// - Returns: A styled `Loom.RichText` with clickable link/mention/hashtag attributes.
    public static func convert(_ html: String, isDark: Bool = false) -> RichText {
        let utf8 = html.utf8Span
        let bytes = utf8.span

        var result = RichText("")
        let linkColor = isDark ? Color(0x70A5FF) : Color(0x0066CC)
        let codeColor = isDark ? Color(0xFF9F0A) : Color(0x9A3412)

        var boldDepth = 0
        var italicDepth = 0
        var codeDepth = 0
        var hiddenDepth = 0
        var activeHref: String? = nil
        var paragraphCount = 0

        var tagStack = InlineArray<32, UInt8>(repeating: 0)
        var stackDepth = 0

        var textBuf = [UInt8]()
        textBuf.reserveCapacity(min(bytes.count, 512))

        func flushText() {
            guard !textBuf.isEmpty else { return }
            let segment = String(decoding: textBuf, as: UTF8.self)
            textBuf.removeAll(keepingCapacity: true)
            var traits: RichText.Traits = []
            if boldDepth > 0 { traits.insert(.bold) }
            if italicDepth > 0 { traits.insert(.italic) }
            if codeDepth > 0 { traits.insert(.code) }
            let color: Color? = activeHref != nil ? linkColor : (codeDepth > 0 ? codeColor : nil)
            result.append(segment, traits, color: color, link: activeHref)
        }

        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x3C { // '<'
                flushText()
                var end = i &+ 1
                var inQuote: UInt8 = 0
                while end < bytes.count {
                    let c = bytes[end]
                    if inQuote != 0 {
                        if c == inQuote { inQuote = 0 }
                    } else if c == 0x22 || c == 0x27 {
                        inQuote = c
                    } else if c == 0x3E {
                        break
                    }
                    end &+= 1
                }
                if end >= bytes.count { break }
                let tagSpan = bytes.extracting((i &+ 1)..<end)
                i = end &+ 1

                guard tagSpan.count > 0 else { continue }
                let isClosing = (tagSpan[0] == 0x2F)
                var nameStart = isClosing ? 1 : 0
                while nameStart < tagSpan.count && tagSpan[nameStart] == 0x20 { nameStart &+= 1 }
                var nameEnd = nameStart
                while nameEnd < tagSpan.count {
                    let c = tagSpan[nameEnd]
                    if c == 0x20 || c == 0x2F || c == 0x09 || c == 0x0A || c == 0x0D { break }
                    nameEnd &+= 1
                }
                let tagName = tagSpan.extracting(nameStart..<nameEnd)

                if isClosing {
                    if spanEqualsASCIICaseInsensitive(tagName, "p") {
                        paragraphCount &+= 1
                    } else if spanEqualsASCIICaseInsensitive(tagName, "strong") || spanEqualsASCIICaseInsensitive(tagName, "b") {
                        boldDepth = max(0, boldDepth &- 1)
                    } else if spanEqualsASCIICaseInsensitive(tagName, "em") || spanEqualsASCIICaseInsensitive(tagName, "i") {
                        italicDepth = max(0, italicDepth &- 1)
                    } else if spanEqualsASCIICaseInsensitive(tagName, "code") || spanEqualsASCIICaseInsensitive(tagName, "pre") {
                        codeDepth = max(0, codeDepth &- 1)
                    } else if spanEqualsASCIICaseInsensitive(tagName, "a") {
                        activeHref = nil
                    } else if spanEqualsASCIICaseInsensitive(tagName, "span") {
                        if stackDepth > 0 {
                            stackDepth &-= 1
                            let kind = tagStack[stackDepth]
                            if kind == 1 {
                                hiddenDepth = max(0, hiddenDepth &- 1)
                            } else if kind == 2 && hiddenDepth == 0 {
                                textBuf.append(0xE2); textBuf.append(0x80); textBuf.append(0xA6)
                                flushText()
                            }
                        }
                    }
                } else {
                    if spanEqualsASCIICaseInsensitive(tagName, "br") {
                        if hiddenDepth == 0 { textBuf.append(0x0A) }
                    } else if spanEqualsASCIICaseInsensitive(tagName, "p") {
                        if paragraphCount > 0 && hiddenDepth == 0 {
                            textBuf.append(0x0A)
                            textBuf.append(0x0A)
                        }
                    } else if spanEqualsASCIICaseInsensitive(tagName, "strong") || spanEqualsASCIICaseInsensitive(tagName, "b") {
                        boldDepth &+= 1
                    } else if spanEqualsASCIICaseInsensitive(tagName, "em") || spanEqualsASCIICaseInsensitive(tagName, "i") {
                        italicDepth &+= 1
                    } else if spanEqualsASCIICaseInsensitive(tagName, "code") || spanEqualsASCIICaseInsensitive(tagName, "pre") {
                        codeDepth &+= 1
                    } else if spanEqualsASCIICaseInsensitive(tagName, "a") {
                        activeHref = extractAttr(from: tagSpan, named: "href")
                    } else if spanEqualsASCIICaseInsensitive(tagName, "span") {
                        var kind: UInt8 = 0
                        if let cls = extractAttrSpan(from: tagSpan, named: "class") {
                            if containsASCIICaseInsensitive(cls, "invisible".utf8Span.span)
                                || containsASCIICaseInsensitive(cls, "quote-inline".utf8Span.span)
                            {
                                kind = 1
                                hiddenDepth &+= 1
                            } else if containsASCIICaseInsensitive(cls, "ellipsis".utf8Span.span) {
                                kind = 2
                            }
                        }
                        if stackDepth < 32 {
                            tagStack[stackDepth] = kind
                            stackDepth &+= 1
                        }
                    }
                }
            } else if b == 0x26 { // '&'
                if let semi = findSemicolon(in: bytes, from: i &+ 1, maxDistance: 10) {
                    if hiddenDepth == 0 {
                        decodeEntity(bytes.extracting((i &+ 1)..<semi), into: &textBuf)
                    }
                    i = semi &+ 1
                } else {
                    if hiddenDepth == 0 { textBuf.append(b) }
                    i &+= 1
                }
            } else {
                if hiddenDepth == 0 { textBuf.append(b) }
                i &+= 1
            }
        }
        flushText()
        return result
    }

    /// Counts Unicode scalar values directly over `UTF8Span` (counting non-continuation UTF-8 lead bytes).
    public static func scalarCount(_ text: String) -> Int {
        let bytes = text.utf8Span.span
        var count = 0
        for i in 0..<bytes.count {
            if (bytes[i] & 0xC0) != 0x80 { count &+= 1 }
        }
        return count
    }

    private static func findSemicolon(in bytes: borrowing Span<UInt8>, from start: Int, maxDistance: Int) -> Int? {
        let limit = min(bytes.count, start &+ maxDistance)
        var j = start
        while j < limit {
            let c = bytes[j]
            if c == 0x3B { return j }
            if c == 0x20 || c == 0x3C || c == 0x26 { return nil }
            j &+= 1
        }
        return nil
    }

    private static func decodeEntity(_ entity: borrowing Span<UInt8>, into out: inout [UInt8]) {
        if spanEqualsASCII(entity, "amp") { out.append(0x26) }
        else if spanEqualsASCII(entity, "lt") { out.append(0x3C) }
        else if spanEqualsASCII(entity, "gt") { out.append(0x3E) }
        else if spanEqualsASCII(entity, "quot") { out.append(0x22) }
        else if spanEqualsASCII(entity, "apos") { out.append(0x27) }
        else if spanEqualsASCII(entity, "nbsp") { out.append(0x20) }
        else if entity.count >= 2 && entity[0] == 0x23 {
            var code: UInt32 = 0
            if entity.count >= 3 && (entity[1] == 0x78 || entity[1] == 0x58) {
                for k in 2..<entity.count {
                    let c = entity[k]
                    if c >= 0x30 && c <= 0x39 { code = code &* 16 &+ UInt32(c &- 0x30) }
                    else if c >= 0x61 && c <= 0x66 { code = code &* 16 &+ UInt32(c &- 0x61 &+ 10) }
                    else if c >= 0x41 && c <= 0x46 { code = code &* 16 &+ UInt32(c &- 0x41 &+ 10) }
                }
            } else {
                for k in 1..<entity.count {
                    let c = entity[k]
                    if c >= 0x30 && c <= 0x39 { code = code &* 10 &+ UInt32(c &- 0x30) }
                }
            }
            if let scalar = Unicode.Scalar(code) {
                for u in scalar.utf8 { out.append(u) }
            }
        } else {
            out.append(0x26)
            for k in 0..<entity.count { out.append(entity[k]) }
            out.append(0x3B)
        }
    }

    @_lifetime(copy tag)
    private static func extractAttrSpan(from tag: Span<UInt8>, named name: String) -> Span<UInt8>? {
        let nameSpan = name.utf8Span.span
        var i = 0
        while i &+ nameSpan.count &+ 2 < tag.count {
            var match = true
            for k in 0..<nameSpan.count {
                let a = tag[i &+ k]
                let b = nameSpan[k]
                let la = (a >= 0x41 && a <= 0x5A) ? (a | 0x20) : a
                if la != b { match = false; break }
            }
            if match && tag[i &+ nameSpan.count] == 0x3D {
                let qIdx = i &+ nameSpan.count &+ 1
                let quote = tag[qIdx]
                if quote == 0x22 || quote == 0x27 {
                    let valStart = qIdx &+ 1
                    var valEnd = valStart
                    while valEnd < tag.count && tag[valEnd] != quote { valEnd &+= 1 }
                    return tag.extracting(valStart..<valEnd)
                }
            }
            i &+= 1
        }
        return nil
    }

    private static func extractAttr(from tag: Span<UInt8>, named name: String) -> String? {
        guard let s = extractAttrSpan(from: tag, named: name) else { return nil }
        return stringFromSpan(s)
    }
}

/// Zero-copy SIMD-accelerated ASCII case-insensitive substring search over borrowed `Span<UInt8>` values.
public func containsASCIICaseInsensitive(_ haystack: borrowing Span<UInt8>, _ needle: borrowing Span<UInt8>) -> Bool {
    guard needle.count > 0 else { return true }
    guard haystack.count >= needle.count else { return false }
    let firstRaw = needle[0]
    let firstLower: UInt8 = (firstRaw >= 0x41 && firstRaw <= 0x5A) ? (firstRaw | 0x20) : firstRaw
    let firstUpper: UInt8 = (firstLower >= 0x61 && firstLower <= 0x7A) ? (firstLower &- 0x20) : firstLower

    var pos = 0
    let maxStart = haystack.count &- needle.count
    while pos <= maxStart {
        guard let hit = haystack.bytes.firstByte(from: pos, where: { ($0 .== firstLower) .| ($0 .== firstUpper) }) else {
            return false
        }
        if hit > maxStart { return false }
        var ok = true
        for j in 1..<needle.count {
            let a = haystack[hit &+ j]
            let b = needle[j]
            let la = (a >= 0x41 && a <= 0x5A) ? (a | 0x20) : a
            let lb = (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
            if la != lb { ok = false; break }
        }
        if ok { return true }
        pos = hit &+ 1
    }
    return false
}
