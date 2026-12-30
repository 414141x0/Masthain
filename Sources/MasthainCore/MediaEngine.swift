// MediaEngine.swift — Multi-frame animated GIF/WebP & still image decoding over swift-cg ImageCodecs + Loom.Photo,
// plus pure Embedded Swift file saving via LoomSystem.Files. Zero Foundation, zero Apple frameworks.

import ImageCodecs
public import Loom
import LoomSystem
import Raster

/// A GPU-ready decoded visual media asset supporting both still photos and multi-frame animations (GIF, WebP).
public enum DecodedImageAsset: Sendable {
    /// A single upright RGBA image texture.
    case still(Photo)
    /// Multiple upright animation frames paired with per-frame display durations in seconds.
    case animated(frames: [Photo], delays: [Double])

    /// First (or only) frame for immediate display and dimensions.
    public var firstFrame: Photo {
        switch self {
        case .still(let p): p
        case .animated(let frames, _): frames[0]
        }
    }

    /// `true` when this asset contains more than one animation frame.
    public var isAnimated: Bool {
        if case .animated(let frames, _) = self { return frames.count > 1 }
        return false
    }

    /// Number of decoded frames in this asset.
    public var frameCount: Int {
        switch self {
        case .still: 1
        case .animated(let frames, _): frames.count
        }
    }

    /// Frame photo at `index`, wrapped cleanly within bounds.
    public func frame(at index: Int) -> Photo {
        switch self {
        case .still(let p):
            return p
        case .animated(let frames, _):
            guard !frames.isEmpty else { return firstFrame }
            return frames[index % frames.count]
        }
    }

    /// Frame delay in seconds at `index`, clamped to `[0.03, 2.5]` for smooth animation playback.
    public func delay(at index: Int) -> Double {
        switch self {
        case .still:
            return 0
        case .animated(_, let delays):
            guard !delays.isEmpty else { return 0.1 }
            let d = delays[index % delays.count]
            return min(max(d, 0.03), 2.5)
        }
    }
}

/// Pure Embedded Swift image decoder leveraging `ImageCodecs.GIF` / `ImageCodecs.WebP` for multi-frame animations
/// and `Loom.Photo.decoded` (multi-core JPEG/WebP + HEIC `Still` + EXIF orientation uprighting) for stills.
public enum MediaImageDecoder {
    /// Decodes raw image bytes off the main thread into either a `.still(Photo)` or multi-frame `.animated(frames, delays)`.
    @export(interface)
    @concurrent
    public static func decode(_ data: [UInt8], maxFrames: Int = 64) async -> DecodedImageAsset? {
        guard data.count >= 12 else { return nil }
        let s = data.span
        let limit = max(2, maxFrames)

        // Multi-frame GIF87a / GIF89a
        if s[0] == 0x47 && s[1] == 0x49 && s[2] == 0x46 && s[3] == 0x38,
           let gif = try? GIF(s), gif.infos.count > 1
        {
            let total = gif.infos.count
            let step = total > limit ? max(1, (total + limit - 1) / limit) : 1
            var frames: [Photo] = []
            var delays: [Double] = []
            frames.reserveCapacity(min(total, limit))
            delays.reserveCapacity(min(total, limit))
            var idx = 0
            while idx < total && frames.count < limit {
                if let bmp = try? gif.frame(idx, s) {
                    frames.append(Photo(bmp))
                    let rawDelay = gif.infos[idx].delay ?? 0.1
                    let eff = (rawDelay < 0.02 ? 0.1 : rawDelay) * Double(step)
                    delays.append(min(max(eff, 0.03), 2.5))
                }
                idx &+= step
            }
            if frames.count > 1 { return .animated(frames: frames, delays: delays) }
            if let single = frames.first { return .still(single) }
        }

        // Multi-frame Animated WebP (RIFF....WEBP)
        if s[0] == 0x52 && s[1] == 0x49 && s[2] == 0x46 && s[3] == 0x46
            && s[8] == 0x57 && s[9] == 0x45 && s[10] == 0x42 && s[11] == 0x50,
           let webp = try? WebP(s), webp.infos.count > 1
        {
            let total = webp.infos.count
            let step = total > limit ? max(1, (total + limit - 1) / limit) : 1
            var frames: [Photo] = []
            var delays: [Double] = []
            frames.reserveCapacity(min(total, limit))
            delays.reserveCapacity(min(total, limit))
            var idx = 0
            while idx < total && frames.count < limit {
                if let bmp = try? webp.frame(idx, s) {
                    frames.append(Photo(bmp))
                    let rawDelay = webp.infos[idx].delay ?? 0.1
                    let eff = (rawDelay < 0.02 ? 0.1 : rawDelay) * Double(step)
                    delays.append(min(max(eff, 0.03), 2.5))
                }
                idx &+= step
            }
            if frames.count > 1 { return .animated(frames: frames, delays: delays) }
            if let single = frames.first { return .still(single) }
        }

        guard let photo = await Photo.decoded(data) else { return nil }
        return .still(photo)
    }
}

/// Pure Embedded Swift media download saver built on `LoomSystem.Files` and `Process.variable("HOME")`.
public enum MediaFileSaver {
    /// Writes raw media bytes into `~/Downloads/<filename>` (falling back to temporary directory)
    /// and returns the destination path on success.
    @export(interface)
    public static func saveToDownloads(bytes: [UInt8], suggestedFilename: String) -> String? {
        guard !bytes.isEmpty else { return nil }
        let cleanName = sanitizeFilename(suggestedFilename)
        let baseFolder: String
        if let home = Process.variable("HOME"), !home.isEmpty {
            baseFolder = home + "/Downloads"
        } else {
            baseFolder = Files.temporaryFolder
        }
        let target = baseFolder.hasSuffix("/") ? (baseFolder + cleanName) : (baseFolder + "/" + cleanName)
        if Files.write(bytes, to: target) {
            return target
        }
        let fallback = Files.temporaryFolder + cleanName
        return Files.write(bytes, to: fallback) ? fallback : nil
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let s = raw.utf8Span.span
        var out: [UInt8] = []
        out.reserveCapacity(min(s.count, 96))
        for i in 0..<min(s.count, 96) {
            let b = s[i]
            let ok = (b >= 0x30 && b <= 0x39)
                || (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || b == 0x2D || b == 0x5F || b == 0x2E
            out.append(ok ? b : 0x5F)
        }
        let name = String(decoding: out, as: UTF8.self)
        return name.isEmpty || name == "." || name == ".." ? "Masthain-media.bin" : name
    }
}
