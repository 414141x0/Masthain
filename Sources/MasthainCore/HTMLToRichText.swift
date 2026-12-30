// The HTML of posts, as text with looks.

public import Loom
import SIMDKit

/// Reads the little HTML that Mastodon servers send: paragraphs, lists, bold and italic text, code, links, and what is hidden in them.
public enum HTMLToRichText {
    private enum Tag { case paragraph, item, quote, line, bold, italic, code, struck, link, span, script, other }
    private enum Mark { case none, hidden, cut }

    /// - Parameter isDark: Whether it is read on a dark ground.
    /// - Returns: The text. Its links are addresses, "#name" for hashtags, and "@name@server" for people.
    public static func convert(_ html: String, isDark: Bool = false) -> RichText {
        let bytes = html.utf8Span.span
        var result = RichText(), text: [UInt8] = []
        var bold = 0, italic = 0, code = 0, struck = 0, hidden = 0, link: String?
        // What each `span` that isn't closed yet does.
        var marks: [Mark] = []
        var needsLine = 0

        func flush() {
            if text.isEmpty { return }
            var traits: RichText.Traits = []
            if bold > 0 { traits.insert(.bold) }
            if italic > 0 { traits.insert(.italic) }
            if code > 0 { traits.insert(.code) }
            if struck > 0 { traits.insert(.struck) }
            let color: Color? = link != nil ? Color(isDark ? 0x70A5FF : 0x0066CC) : code > 0 ? Color(isDark ? 0xFF9F0A : 0x9A3412) : nil
            result.append(String(decoding: text, as: UTF8.self), traits, color: color, link: link)
            text.removeAll(keepingCapacity: true)
        }
        /// Lines between what is there and what comes, if both are.
        func add(_ byte: UInt8) {
            if hidden > 0 { return }
            if needsLine > 0 {
                if !(result.isEmpty && text.isEmpty) { for _ in 0..<needsLine { text.append(0x0A) } }
                needsLine = 0
            }
            text.append(byte)
        }

        var i = 0
        while i < bytes.count {
            switch bytes[i] {
            case 0x3C:
                guard let end = end(ofTag: bytes, i &+ 1) else { i = bytes.count; break }
                flush()
                let tag = bytes.extracting(i &+ 1..<end), isEnd = tag.count > 0 && tag[0] == 0x2F, step = isEnd ? -1 : 1
                i = end &+ 1
                switch kind(tag, isEnd) {
                case .paragraph: needsLine = max(needsLine, 2)
                case .item: needsLine = max(needsLine, 1); if !isEnd { for b in "• ".utf8 { add(b) } }
                case .quote: needsLine = max(needsLine, 2); italic = max(0, italic &+ step)
                case .line: if needsLine == 0 { add(0x0A) }
                case .bold: bold = max(0, bold &+ step)
                case .italic: italic = max(0, italic &+ step)
                case .code: code = max(0, code &+ step)
                case .struck: struck = max(0, struck &+ step)
                case .script: hidden = max(0, hidden &+ step)
                case .link: link = isEnd ? nil : target(tag)
                case .span:
                    if isEnd {
                        switch marks.popLast() { case .hidden: hidden = max(0, hidden &- 1); case .cut: for b in "…".utf8 { add(b) }; default: break }
                    } else {
                        let names = attribute("class", tag)
                        let mark: Mark = contains(names, "invisible") || contains(names, "quote-inline") ? .hidden : contains(names, "ellipsis") ? .cut : .none
                        if mark == .hidden { hidden &+= 1 }
                        marks.append(mark)
                    }
                case .other: break
                }
            case 0x26:
                var end = i &+ 1
                while end < bytes.count, end < i &+ 12, bytes[end] != 0x3B, bytes[end] > 0x20, bytes[end] != 0x3C, bytes[end] != 0x26 { end &+= 1 }
                if end < bytes.count, bytes[end] == 0x3B, let c = character(bytes.extracting(i &+ 1..<end)) {
                    for b in c.utf8 { add(b) }
                    i = end &+ 1
                } else { add(0x26); i &+= 1 }
            // Lines in the HTML are only space.
            case 0x0A, 0x0D: if code > 0 { add(bytes[i]) } else if needsLine == 0, !(result.isEmpty && text.isEmpty) { add(0x20) }; i &+= 1
            default: add(bytes[i]); i &+= 1
            }
        }
        flush()
        return result
    }

    /// How many characters a server counts in a text.
    public static func scalarCount(_ text: String) -> Int { text.unicodeScalars.count }

    // MARK: Tags

    private static func end(ofTag bytes: Span<UInt8>, _ start: Int) -> Int? {
        var quote: UInt8 = 0
        for i in start..<max(start, bytes.count) {
            let b = bytes[i]
            if quote != 0 { if b == quote { quote = 0 } } else if b == 0x22 || b == 0x27 { quote = b } else if b == 0x3E { return i }
        }
        return nil
    }
    private static func kind(_ tag: Span<UInt8>, _ isEnd: Bool) -> Tag {
        let start = isEnd ? 1 : 0
        var end = start
        while end < tag.count, tag[end] > 0x20, tag[end] != 0x2F { end &+= 1 }
        guard end &- start <= 10 else { return .other }
        return switch String(decoding: (start..<end).map { tag[$0] | 0x20 }, as: UTF8.self) {
        case "p", "pre", "ul", "ol": .paragraph
        case "li": .item
        case "blockquote": .quote
        case "br": .line
        case "b", "strong", "h1", "h2", "h3", "h4", "h5", "h6": .bold
        case "i", "em": .italic
        case "code": .code
        case "s", "del": .struck
        case "a": .link
        case "span": .span
        case "script", "style": .script
        default: .other
        }
    }
    /// What it says for a name, or nothing.
    @_lifetime(copy tag)
    private static func attribute(_ name: String, _ tag: Span<UInt8>) -> Span<UInt8> {
        let name = name.utf8Span.span
        var i = 1
        while i &+ name.count &+ 1 < tag.count {
            // Where a name begins is space, and what is in quotes is passed over as a whole.
            if tag[i] == 0x22 || tag[i] == 0x27 {
                let quote = tag[i]
                i &+= 1
                while i < tag.count, tag[i] != quote { i &+= 1 }
            } else if tag[i &- 1] <= 0x20, tag[i &+ name.count] == 0x3D, name.indices.allSatisfy({ tag[i &+ $0] | 0x20 == name[$0] }) {
                let quote = tag[i &+ name.count &+ 1], start = i &+ name.count &+ 2
                guard quote == 0x22 || quote == 0x27 else { break }
                var end = start
                while end < tag.count, tag[end] != quote { end &+= 1 }
                return tag.extracting(start..<end)
            }
            i &+= 1
        }
        return tag.extracting(0..<0)
    }
    private static func contains(_ names: Span<UInt8>, _ name: String) -> Bool { containsASCIICaseInsensitive(names, name.utf8Span.span) }

    /// Where a link leads. People and hashtags are what the server says they are: other sites have `@` and `tags` in their addresses, too.
    private static func target(_ tag: Span<UInt8>) -> String? {
        let address = attribute("href", tag)
        if address.isEmpty { return nil }
        let url = convert(string(address)).string
        let names = attribute("class", tag)
        guard contains(names, "mention"), let slash = url.lastIndex(of: "/") else { return url }
        let last = url[url.index(after: slash)...]
        if last.isEmpty { return url }
        if contains(names, "hashtag") { return "#" + percentDecodeURLComponent(String(last)) }
        let parts = url.split(separator: "/", maxSplits: 2)
        guard parts.count == 3 else { return url }
        return (last.hasPrefix("@") ? "" : "@") + last + (last.dropFirst().contains("@") ? "" : "@" + parts[1])
    }

    private static func string(_ bytes: Span<UInt8>) -> String { String(decoding: bytes.indices.map { bytes[$0] }, as: UTF8.self) }

    /// What is between & and ;
    private static func character(_ name: Span<UInt8>) -> String? {
        let name = string(name)
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return "\u{A0}"
        default:
            guard name.hasPrefix("#") else { return nil }
            let digits = name.dropFirst(), isHex = digits.hasPrefix("x") || digits.hasPrefix("X")
            return UInt32(isHex ? digits.dropFirst() : digits, radix: isHex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String($0) }
        }
    }
}

/// Whether some text is in another, whatever its ASCII letters are written like.
public func containsASCIICaseInsensitive(_ text: Span<UInt8>, _ part: Span<UInt8>) -> Bool {
    guard part.count > 0 else { return true }
    func lower(_ b: UInt8) -> UInt8 { b &- 0x41 < 26 ? b | 0x20 : b }
    let first = lower(part[0]), upper = first &- 0x61 < 26 ? first & 0xDF : first
    var start = 0
    while start &+ part.count <= text.count, let i = text.bytes.firstByte(from: start, where: { ($0 .== first) .| ($0 .== upper) }), i &+ part.count <= text.count {
        if part.indices.allSatisfy({ lower(text[i &+ $0]) == lower(part[$0]) }) { return true }
        start = i &+ 1
    }
    return false
}

/// Writes text so that it can be part of an address.
public func percentEncodeURLComponent(_ value: String) -> String {
    let digits = Array("0123456789ABCDEF".utf8)
    var all: [UInt8] = []
    for b in value.utf8 {
        if b &- 0x30 < 10 || (b | 0x20) &- 0x61 < 26 || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x7E { all.append(b) } else { all += [0x25, digits[Int(b >> 4)], digits[Int(b & 15)]] }
    }
    return String(decoding: all, as: UTF8.self)
}
/// Reads text that was part of an address.
public func percentDecodeURLComponent(_ value: String) -> String {
    let bytes = Array(value.utf8)
    var all: [UInt8] = [], i = 0
    while i < bytes.count {
        if bytes[i] == 0x25, i + 2 < bytes.count, let b = UInt8(String(decoding: bytes[i + 1...i + 2], as: UTF8.self), radix: 16) { all.append(b); i += 3 } else { all.append(bytes[i]); i += 1 }
    }
    return String(decoding: all, as: UTF8.self)
}
