// Where pictures and films come from.

import Loom
import LoomMedia
import MasthainCore
import Parallel
import Raster
import _Concurrency

extension RemoteMedia {
    /// Gets them over the net. While something is loaded, its thread can do nothing else, so some are left for others.
    convenience init(_ transport: @escaping MastodonClient.Transport) {
        self.init(atOnce: min(6, max(Parallel.fastCores, 3))) { url, most in await download(url, maxBytes: most, transport) }
    }
}

/// The bytes of something, from wherever it is. The server is told nothing about who asks.
@concurrent func download(_ url: String, maxBytes: Int, _ transport: @escaping MastodonClient.Transport) async -> [UInt8]? {
    url.hasPrefix("https://") ? try? MastodonClient(SessionCredentials(), transport: transport).download(url, maxBytes: maxBytes) : nil
}

/// The colours of pictures that aren't there yet.
final class Blurs {
    private var all: [String: Photo] = [:]

    subscript(_ hash: String) -> Photo? {
        if let p = all[hash] { return p }
        guard !hash.isEmpty, let p = BlurHash.decode(hash).map({ Photo($0) }) else { return nil }
        // They are small, and made again in no time.
        if all.count > 500 { all = [:] }
        all[hash] = p
        return p
    }
}
