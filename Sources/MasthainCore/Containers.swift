// Containers.swift — Zero-allocation stack containers, single-owner byte arenas,
// lifetime-bound SIMD cursors, and OutputSpan wire encoders for MasthainCore.

public import SIMDKit

// MARK: - SmallUTF8

/// A fixed-capacity inline UTF-8 string stored directly on the stack via `InlineArray`.
///
/// Use ``SmallUTF8`` for short, bounded protocol tokens such as BlurHash digests,
/// ISO-8601 timestamps, BCP-47 language codes, and Mastodon instance hostnames to avoid
/// heap allocation and ARC traffic on hot paths.
public struct SmallUTF8<let Capacity: Int>: Equatable, Hashable, Sendable {
    private var bytes: InlineArray<Capacity, UInt8>

    /// The number of valid UTF-8 code units stored in this buffer.
    public private(set) var count: Int

    /// Creates an empty inline UTF-8 buffer.
    public init() {
        self.bytes = InlineArray<Capacity, UInt8>(repeating: 0)
        self.count = 0
    }

    /// Creates an inline UTF-8 buffer by copying up to `Capacity` bytes from a `Span<UInt8>`.
    ///
    /// - Parameter span: The source UTF-8 bytes to copy.
    public init(_ span: borrowing Span<UInt8>) {
        self.bytes = InlineArray<Capacity, UInt8>(repeating: 0)
        let n = min(span.count, Capacity)
        for i in 0..<n { self.bytes[i] = span[i] }
        self.count = n
    }

    /// Creates an inline UTF-8 buffer from a `String`, truncating cleanly if longer than `Capacity`.
    ///
    /// - Parameter string: The source string.
    public init(_ string: String) {
        self.init(string.utf8Span.span)
    }

    /// A Boolean value indicating whether the buffer contains zero bytes.
    public var isEmpty: Bool { count == 0 }

    /// A lifetime-bound read-only view of the initialized UTF-8 bytes.
    public var span: Span<UInt8> {
        @_lifetime(borrow self)
        get { bytes.span.extracting(first: count) }
    }

    /// A validated `UTF8Span` over the initialized bytes, or `nil` if invalid UTF-8.
    public var utf8Span: UTF8Span? {
        @_lifetime(borrow self)
        get { try? UTF8Span(validating: span) }
    }

    /// Materializes a standard Swift `String` copy of the stored UTF-8 bytes.
    public var string: String { stringFromSpan(span) }

    /// Appends a single byte if capacity remains.
    ///
    /// - Parameter byte: The UTF-8 byte to append.
    /// - Returns: `true` if appended, or `false` if the inline buffer is full.
    @discardableResult
    public mutating func append(_ byte: UInt8) -> Bool {
        guard count < Capacity else { return false }
        bytes[count] = byte
        count &+= 1
        return true
    }

    /// Invokes a closure with a lifetime-bound `MutableSpan<UInt8>` over the initialized bytes.
    ///
    /// - Parameter body: A closure that mutates the active byte range in place.
    /// - Returns: The value returned by `body`.
    public mutating func withMutableBytes<R>(_ body: (inout MutableSpan<UInt8>) -> R) -> R {
        var full = bytes.mutableSpan
        var active = full._mutatingExtracting(first: count)
        return body(&active)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for i in 0..<lhs.count where lhs.bytes[i] != rhs.bytes[i] { return false }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(count)
        for i in 0..<count { hasher.combine(bytes[i]) }
    }
}

// MARK: - OwnedByteBuffer

/// A single-owner, noncopyable contiguous byte arena backed by `UniqueArray<UInt8>`.
///
/// ``OwnedByteBuffer`` holds raw HTTPS payloads and downloaded image buffers without ARC
/// retain/release overhead or accidental deep copies.
public struct OwnedByteBuffer: ~Copyable, Sendable {
    /// The underlying unique storage buffer.
    public var storage: UniqueArray<UInt8>

    /// Creates an empty owned byte buffer with reserved `capacity`.
    ///
    /// - Parameter capacity: Initial capacity in bytes.
    public init(capacity: Int = 0) {
        self.storage = UniqueArray<UInt8>(capacity: max(capacity, 0))
    }

    /// Creates an owned byte buffer by copying a borrowed `Span<UInt8>`.
    ///
    /// - Parameter bytes: Source bytes to copy.
    public init(copying bytes: borrowing Span<UInt8>) {
        self.storage = UniqueArray<UInt8>(capacity: bytes.count)
        for i in 0..<bytes.count { self.storage.append(bytes[i]) }
    }

    /// The number of bytes currently stored.
    public var count: Int { storage.count }

    /// A Boolean value indicating whether zero bytes are stored.
    public var isEmpty: Bool { storage.count == 0 }

    /// A lifetime-bound read-only `Span<UInt8>` over all stored bytes.
    public var span: Span<UInt8> {
        @_lifetime(borrow self)
        get { storage.span }
    }

    /// A lifetime-bound `RawSpan` over all stored bytes.
    public var rawSpan: RawSpan {
        @_lifetime(borrow self)
        get { storage.span.bytes }
    }
}

// MARK: - ByteCursor

/// A non-escapable, zero-copy streaming cursor over a borrowed `Span<UInt8>`.
///
/// Uses `SIMDKit`'s 16-byte NEON `RawSpan.firstByte` scanner for fast delimiter lookup
/// in JSON and HTTP parsing.
public struct ByteCursor: ~Escapable {
    /// The borrowed byte slice being scanned.
    public let bytes: Span<UInt8>

    /// The current zero-based byte offset within ``bytes``.
    public var position: Int

    /// Creates a cursor positioned at `position` within `bytes`.
    ///
    /// - Parameters:
    ///   - bytes: The source byte span to borrow.
    ///   - position: Initial byte offset (defaults to `0`).
    @_lifetime(copy bytes)
    public init(_ bytes: Span<UInt8>, position: Int = 0) {
        self.bytes = bytes
        self.position = position
    }

    /// `true` when ``position`` has reached the end of ``bytes``.
    public var isAtEnd: Bool { position >= bytes.count }

    /// The byte at ``position``, or `nil` if at the end of the span.
    public var peek: UInt8? {
        position < bytes.count ? bytes[position] : nil
    }

    /// Advances the cursor by `n` bytes, clamped to the end of ``bytes``.
    @inline(always)
    public mutating func advance(_ n: Int = 1) {
        position = min(position &+ n, bytes.count)
    }

    /// Advances past ASCII whitespace (` `, `\t`, `\r`, `\n`).
    @inline(always)
    public mutating func skipWhitespace() {
        while position < bytes.count {
            let b = bytes[position]
            if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 {
                position &+= 1
            } else {
                break
            }
        }
    }

    /// Scans forward 16 bytes per SIMD vector for the first byte matching `predicate`.
    ///
    /// - Parameter predicate: A 16-lane SIMD byte comparison producing a `ByteMask`.
    /// - Returns: The byte index of the first match, or `nil` if none exists.
    @inline(always)
    public func findNext(where predicate: (SIMD16<UInt8>) -> ByteMask) -> Int? {
        bytes.bytes.firstByte(from: position, where: predicate)
    }

    /// Extracts a zero-copy `Span<UInt8>` subslice covering `start..<end`.
    @_lifetime(copy self)
    public func slice(_ start: Int, _ end: Int) -> Span<UInt8> {
        let lo = max(0, min(start, bytes.count))
        let hi = max(lo, min(end, bytes.count))
        return bytes.extracting(lo..<hi)
    }
}

// MARK: - WireEncoder

/// Zero-copy wire formatting helpers targeting `OutputSpan<UInt8>` and `OutputRawSpan`.
public enum WireEncoder {
    /// Writes UTF-8 bytes of an ASCII/UTF-8 string directly into `out`.
    @inline(always)
    public static func writeASCII(_ text: String, into out: inout OutputSpan<UInt8>) {
        let s = text.utf8Span.span
        for i in 0..<s.count {
            if out.count < out.capacity { out.append(s[i]) }
        }
    }

    /// Writes a borrowed byte span directly into `out`.
    @inline(always)
    public static func writeBytes(_ bytes: borrowing Span<UInt8>, into out: inout OutputSpan<UInt8>) {
        for i in 0..<bytes.count {
            if out.count < out.capacity { out.append(bytes[i]) }
        }
    }

    /// Appends a single byte into an `OutputRawSpan`.
    @inline(always)
    public static func writeUInt8(_ value: UInt8, into out: inout OutputRawSpan) {
        out.append(value, as: UInt8.self)
    }

    /// Appends a little-endian 32-bit unsigned integer into an `OutputRawSpan`.
    @inline(always)
    public static func writeUInt32LE(_ value: UInt32, into out: inout OutputRawSpan) {
        out.append(value.littleEndian, as: UInt32.self)
    }

    /// Encodes a signed decimal integer into `OutputSpan<UInt8>` without intermediate strings.
    public static func writeInt(_ value: Int, into out: inout OutputSpan<UInt8>) {
        if value == 0 {
            if out.count < out.capacity { out.append(0x30) }
            return
        }
        var digits = InlineArray<20, UInt8>(repeating: 0)
        var n = 0
        var v = value
        if v < 0 {
            if out.count < out.capacity { out.append(0x2D) }
            v = -v
        }
        while v > 0 && n < 20 {
            digits[n] = UInt8(0x30 &+ (v % 10))
            v /= 10
            n &+= 1
        }
        while n > 0 {
            n &-= 1
            if out.count < out.capacity { out.append(digits[n]) }
        }
    }
}

// MARK: - Zero-Copy Span Utilities

/// Compares a borrowed `Span<UInt8>` for exact equality against an ASCII string literal.
@inline(always)
public func spanEqualsASCII(_ lhs: borrowing Span<UInt8>, _ rhs: String) -> Bool {
    let r = rhs.utf8Span.span
    guard lhs.count == r.count else { return false }
    for i in 0..<lhs.count where lhs[i] != r[i] { return false }
    return true
}

/// Compares a borrowed `Span<UInt8>` for ASCII case-insensitive equality against a string literal.
@inline(always)
public func spanEqualsASCIICaseInsensitive(_ lhs: borrowing Span<UInt8>, _ rhs: String) -> Bool {
    let r = rhs.utf8Span.span
    guard lhs.count == r.count else { return false }
    for i in 0..<lhs.count {
        let a = lhs[i]
        let b = r[i]
        let la = (a >= 0x41 && a <= 0x5A) ? (a | 0x20) : a
        let lb = (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
        if la != lb { return false }
    }
    return true
}

/// Decodes a borrowed `Span<UInt8>` into a `String` via a single `OutputSpan<UInt8>` allocation.
public func stringFromSpan(_ bytes: borrowing Span<UInt8>) -> String {
    if bytes.count == 0 { return "" }
    let arr = [UInt8](capacity: bytes.count) { out in
        for i in 0..<bytes.count { out.append(bytes[i]) }
    }
    return String(decoding: arr, as: UTF8.self)
}
