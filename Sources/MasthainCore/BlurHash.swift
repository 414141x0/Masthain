// The colours of a picture in about 28 letters (blurha.sh).

public import FontGraphics
import SIMDKit

public enum BlurHash {
    /// A small picture of 32 × 24 points, to be shown large for as long as the real one isn't there.
    /// - Returns: Nothing if the text is none.
    public static func decode(_ hash: String) -> Bitmap? {
        let width = 32, height = 24
        // The first letter says how many waves there are in each direction, the second how strong they can be.
        let digits = hash.utf8.map { value(of: $0) }
        guard digits.count >= 6, !digits.contains(-1) else { return nil }
        let columns = digits[0] % 9 + 1, rows = digits[0] / 9 + 1
        guard digits.count == 4 + 2 * columns * rows else { return nil }
        let strength = Float(digits[1] + 1) / 166

        var waves: [SIMD3<Float>] = []
        // The mean colour has four letters of its own, and may be no colour at all.
        let mean = digits[2..<6].reduce(0) { $0 * 83 + $1 }
        guard mean < 1 << 24 else { return nil }
        waves.append(SIMD3(linear(mean >> 16), linear(mean >> 8 & 255), linear(mean & 255)))
        for i in 1..<max(columns * rows, 1) {
            let v = digits[4 + 2 * i] * 83 + digits[5 + 2 * i]
            let c = (SIMD3(Float(v / 361), Float(v / 19 % 19), Float(v % 19)) - 9) / 9
            waves.append(c * c.magnitudes * strength)
        }

        let across = cosines(columns, width), down = cosines(rows, height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            // All waves from above to below are the same for a whole row.
            var row = InlineArray<9, SIMD3<Float>>(repeating: .zero)
            for i in 0..<columns { for j in 0..<rows { row[i] += waves[j * columns + i] * down[j * height + y] } }
            // Two points at a time.
            for x in stride(from: 0, to: width, by: 2) {
                var a = SIMD3<Float>.zero, b = SIMD3<Float>.zero
                for i in 0..<columns { a += row[i] * across[i * width + x]; b += row[i] * across[i * width + x + 1] }
                let v = SIMD8(lowHalf: SIMD4(a, 1), highHalf: SIMD4(b, 1)).clamped(lowerBound: .zero, upperBound: .one)
                let s = (v * 12.92).replacing(with: v.power(1 / 2.4) * 1.055 - 0.055, where: v .> 0.0031308) * 255 + 0.5
                for k in 0..<8 { pixels[(y * width + x) * 4 + k] = UInt8(min(max(s[k], 0), 255)) }
            }
        }
        return Bitmap(width: width, height: height, pixels: pixels)
    }

    private static let letters: InlineArray<128, Int8> = {
        var all = InlineArray<128, Int8>(repeating: -1), n: Int8 = 0
        for c in "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~".utf8 { all[Int(c)] = n; n += 1 }
        return all
    }()
    private static func value(of c: UInt8) -> Int { c < 128 ? Int(letters[Int(c)]) : -1 }
    private static func linear(_ v: Int) -> Float {
        let c = Double(v) / 255
        return Float(c <= 0.04045 ? c / 12.92 : Maths.power((c + 0.055) / 1.055, 2.4))
    }
    private static func cosines(_ waves: Int, _ count: Int) -> [Float] {
        (0..<waves * count).map { Float(Maths.sineAndCosine(.pi * Double($0 / count) * Double($0 % count) / Double(count)).cosine) }
    }
}
extension SIMD3<Float> {
    fileprivate var magnitudes: Self { replacing(with: -self, where: self .< 0) }
}
