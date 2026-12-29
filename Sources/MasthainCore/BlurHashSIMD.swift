// BlurHashSIMD.swift — 8-wide SIMD8<Float> BlurHash decoder and UniqueBox GPU Photo cache.
// Zero CoreGraphics, zero UIKit, zero unsafe: writes RGBA directly into MutableRawSpan -> FontGraphics.Bitmap -> Loom.Photo.

public import FontGraphics
public import Loom
import Parallel
import SIMDKit

/// Descriptor for a single BlurHash decode item in a multi-core `Parallel` batch.
public struct BlurHashBatchItem: Sendable {
    public let hash: String
    public let width: Int
    public let height: Int

    public var cacheKey: String { "\(hash)_\(width)x\(height)" }

    public init(hash: String, width: Int = 32, height: Int = 24) {
        self.hash = hash
        self.width = width
        self.height = height
    }
}

/// Hardware-accelerated 8-wide `SIMD8<Float>` BlurHash decoder producing `FontGraphics.Bitmap` and `Loom.Photo`.
public enum BlurHashSIMD {
    /// Inline Base-83 lookup table stored without heap allocation (`InlineArray<128, Int8>`).
    private static let base83Table: InlineArray<128, Int8> = {
        var t = InlineArray<128, Int8>(repeating: -1)
        let alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~"
        let bytes = alphabet.utf8Span.span
        for i in 0..<bytes.count {
            let b = Int(bytes[i])
            if b < 128 { t[b] = Int8(i) }
        }
        return t
    }()

    @inline(always)
    private static func decode83(_ span: borrowing Span<UInt8>, start: Int, length: Int) -> Int {
        var value = 0
        let table = base83Table
        for i in 0..<length {
            let b = Int(span[start &+ i])
            let d = b < 128 ? Int(table[b]) : -1
            if d < 0 { return -1 }
            value = value &* 83 &+ d
        }
        return value
    }

    @inline(always)
    private static func srgbByteToLinear(_ v: Int) -> Float {
        let f = Float(v) * (1.0 / 255.0)
        if f <= 0.04045 { return f * (1.0 / 12.92) }
        return Float(Maths.power(Double((f + 0.055) / 1.055), 2.4))
    }

    @inline(always)
    private static func signPow2(_ v: Float) -> Float {
        v < 0 ? -(v * v) : (v * v)
    }

    /// Decodes a BlurHash digest into a `Bitmap`, throwing a typed ``MasthainError/invalidBlurHash`` on failure.
    public static func decodeBitmapStrict(
        _ hashBytes: borrowing Span<UInt8>,
        width: Int = 32,
        height: Int = 24,
        punch: Float = 1.0
    ) throws(MasthainError) -> Bitmap {
        guard let bmp = decodeBitmap(hashBytes, width: width, height: height, punch: punch) else {
            throw .invalidBlurHash
        }
        return bmp
    }

    /// Decodes a BlurHash digest directly from a borrowed `Span<UInt8>` into an RGBA `Bitmap`
    /// using 8-wide `SIMD8<Float>` inverse DCT and sRGB transfer.
    public static func decodeBitmap(
        _ hashBytes: borrowing Span<UInt8>,
        width: Int = 32,
        height: Int = 24,
        punch: Float = 1.0
    ) -> Bitmap? {
        guard hashBytes.count >= 6, width > 0, height > 0 else { return nil }
        let sizeFlag = decode83(hashBytes, start: 0, length: 1)
        guard sizeFlag >= 0 else { return nil }
        let numY = (sizeFlag / 9) &+ 1
        let numX = (sizeFlag % 9) &+ 1
        guard numX <= 9, numY <= 9 else { return nil }
        let totalComps = numX &* numY
        guard hashBytes.count == 4 &+ 2 &* totalComps else { return nil }

        let quantMax = decode83(hashBytes, start: 1, length: 1)
        guard quantMax >= 0 else { return nil }
        let maxValue = Float(quantMax &+ 1) * (1.0 / 166.0) * punch

        var colors = InlineArray<81, SIMD4<Float>>(repeating: .zero)
        let dc = decode83(hashBytes, start: 2, length: 4)
        guard dc >= 0 else { return nil }
        colors[0] = SIMD4(
            srgbByteToLinear((dc &>> 16) & 255),
            srgbByteToLinear((dc &>> 8) & 255),
            srgbByteToLinear(dc & 255),
            1
        )

        for i in 1..<totalComps {
            let ac = decode83(hashBytes, start: 4 &+ i &* 2, length: 2)
            guard ac >= 0 else { return nil }
            let qr = ac / (19 * 19)
            let qg = (ac / 19) % 19
            let qb = ac % 19
            colors[i] = SIMD4(
                signPow2(Float(qr &- 9) * (1.0 / 9.0)) * maxValue,
                signPow2(Float(qg &- 9) * (1.0 / 9.0)) * maxValue,
                signPow2(Float(qb &- 9) * (1.0 / 9.0)) * maxValue,
                0
            )
        }

        let invW = Double.pi / Double(width)
        let invH = Double.pi / Double(height)
        var cosX = UniqueArray<Float>(capacity: width &* numX)
        for j in 0..<numX {
            let jf = Double(j) * invW
            for x in 0..<width { cosX.append(Float(Maths.sineAndCosine(jf * Double(x)).cosine)) }
        }
        var cosY = UniqueArray<Float>(capacity: height &* numY)
        for i in 0..<numY {
            let ifv = Double(i) * invH
            for y in 0..<height { cosY.append(Float(Maths.sineAndCosine(ifv * Double(y)).cosine)) }
        }

        var pixels = [UInt8](repeating: 255, count: width &* height &* 4)
        let cxSpan = cosX.span
        let cySpan = cosY.span
        var pms = pixels.mutableSpan
        var rawOut = pms.mutableBytes

        let zero8 = SIMD8<Float>(repeating: 0)
        let one8 = SIMD8<Float>(repeating: 1)
        let thresh8 = SIMD8<Float>(repeating: 0.0031308)
        let lowScale8 = SIMD8<Float>(repeating: 12.92)
        let hiScale8 = SIMD8<Float>(repeating: 1.055)
        let hiBias8 = SIMD8<Float>(repeating: 0.055)
        let invGamma8 = SIMD8<Float>(repeating: 1.0 / 2.4)
        let scale255 = SIMD8<Float>(repeating: 255.0)
        let half8 = SIMD8<Float>(repeating: 0.5)

        @inline(always)
        func linear8ToSRGBBytes(_ v: SIMD8<Float>) -> SIMD8<UInt8> {
            let c = v.clamped(lowerBound: zero8, upperBound: one8)
            let lo = c * lowScale8
            let hi = c.power(invGamma8) * hiScale8 - hiBias8
            let srgb = lo.replacing(with: hi, where: c .> thresh8)
            let scaled = (srgb * scale255 + half8).clamped(lowerBound: zero8, upperBound: scale255)
            return SIMD8<UInt8>(truncatingIfNeeded: SIMD8<Int32>(scaled))
        }

        for y in 0..<height {
            var rowR = InlineArray<9, Float>(repeating: 0)
            var rowG = InlineArray<9, Float>(repeating: 0)
            var rowB = InlineArray<9, Float>(repeating: 0)
            for j in 0..<numX {
                var sr: Float = 0, sg: Float = 0, sb: Float = 0
                for i in 0..<numY {
                    let b = cySpan[i &* height &+ y]
                    let c = colors[i &* numX &+ j]
                    sr += c.x * b
                    sg += c.y * b
                    sb += c.z * b
                }
                rowR[j] = sr
                rowG[j] = sg
                rowB[j] = sb
            }

            let cxRaw = cxSpan.bytes
            let rowBase = y &* width &* 4
            var x = 0
            while x &+ 8 <= width {
                var accR = zero8, accG = zero8, accB = zero8
                for j in 0..<numX {
                    let base = j &* width &+ x
                    let bx = cxRaw.load(fromByteOffset: base &* 4, as: SIMD8<Float>.self)
                    accR.addProduct(bx, rowR[j])
                    accG.addProduct(bx, rowG[j])
                    accB.addProduct(bx, rowB[j])
                }
                let r8 = linear8ToSRGBBytes(accR)
                let g8 = linear8ToSRGBBytes(accG)
                let b8 = linear8ToSRGBBytes(accB)
                for k in 0..<8 {
                    let px = SIMD4<UInt8>(r8[k], g8[k], b8[k], 255)
                    rawOut.storeBytes(of: px, toByteOffset: rowBase &+ (x &+ k) &* 4, as: SIMD4<UInt8>.self)
                }
                x &+= 8
            }

            while x < width {
                var r: Float = 0, g: Float = 0, b: Float = 0
                for j in 0..<numX {
                    let bx = cxSpan[j &* width &+ x]
                    r += rowR[j] * bx
                    g += rowG[j] * bx
                    b += rowB[j] * bx
                }
                let rv = linear8ToSRGBBytes(SIMD8(repeating: r))[0]
                let gv = linear8ToSRGBBytes(SIMD8(repeating: g))[0]
                let bv = linear8ToSRGBBytes(SIMD8(repeating: b))[0]
                rawOut.storeBytes(of: SIMD4<UInt8>(rv, gv, bv, 255), toByteOffset: rowBase &+ x &* 4, as: SIMD4<UInt8>.self)
                x &+= 1
            }
        }

        return Bitmap(width: width, height: height, pixels: pixels)
    }

    /// Decodes a batch of BlurHash digests concurrently across all CPU cores using `swift-parallel` (`Range<Int>.concurrentMap`).
    public static func decodeBatchParallel(_ items: [BlurHashBatchItem]) async -> [(cacheKey: String, bitmap: Bitmap?)] {
        guard !items.isEmpty else { return [] }
        return await (0..<items.count).concurrentMap { i in
            let item = items[i]
            let bmp = decodeBitmap(item.hash.utf8Span.span, width: item.width, height: item.height)
            return (cacheKey: item.cacheKey, bitmap: bmp)
        }
    }

    /// Decodes a batch of BlurHash digests concurrently across CPU cores directly into GPU-ready `Loom.Photo` textures.
    @inline(never)
    public static func decodePhotosParallel(_ items: [BlurHashBatchItem]) async -> [(cacheKey: String, photo: Photo?)] {
        let bitmaps = await decodeBatchParallel(items)
        var out: [(cacheKey: String, photo: Photo?)] = []
        out.reserveCapacity(bitmaps.count)
        for entry in bitmaps {
            out.append((cacheKey: entry.cacheKey, photo: entry.bitmap.map { Photo($0) }))
        }
        return out
    }
}

// MARK: - OwnedBlurHashCache

/// Backing dictionary state for ``OwnedBlurHashCache``.
public struct BlurHashCacheState: Sendable {
    public var photos: [String: Photo] = [:]
    public var totalDecodes: Int = 0
    public init() {}
}

/// A single-owner, noncopyable cache of GPU-ready BlurHash placeholder `Photo` textures boxed in `UniqueBox`.
public struct OwnedBlurHashCache: ~Copyable, Sendable {
    private var box: UniqueBox<BlurHashCacheState>

    /// Creates an empty BlurHash placeholder cache.
    public init() {
        self.box = UniqueBox(BlurHashCacheState())
    }

    /// Number of unique BlurHash textures decoded so far.
    public var totalDecodes: Int { box.value.totalDecodes }

    /// Returns `true` if a decoded `Photo` already exists in cache for `cacheKey`.
    public func contains(cacheKey: String) -> Bool {
        box.value.photos[cacheKey] != nil
    }

    /// Stores a pre-decoded GPU `Photo` (for example from ``BlurHashSIMD/decodePhotosParallel(_:)``).
    public mutating func insertDecoded(cacheKey: String, photo: Photo) {
        guard box.value.photos[cacheKey] == nil else { return }
        if box.value.photos.count > 160 { box.value.photos.removeAll() }
        box.value.photos[cacheKey] = photo
        box.value.totalDecodes &+= 1
    }

    /// Returns a cached GPU `Photo` for `hash`, decoding it via ``BlurHashSIMD`` on first access.
    public mutating func photo(for hash: String, width: Int = 32, height: Int = 24) -> Photo? {
        guard !hash.isEmpty else { return nil }
        let key = "\(hash)_\(width)x\(height)"
        if let hit = box.value.photos[key] { return hit }
        guard let bmp = BlurHashSIMD.decodeBitmap(hash.utf8Span.span, width: width, height: height) else { return nil }
        let photo = Photo(bmp)
        if box.value.photos.count > 160 { box.value.photos.removeAll() }
        box.value.photos[key] = photo
        box.value.totalDecodes &+= 1
        return photo
    }
}
