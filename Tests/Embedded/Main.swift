// The app in Embedded Swift, without a window: it asks a server that is in here, shows what that says, and somebody looks around in it.
// `Tools/audit.sh` builds and runs it.

import Executors
import FontLayout
import Loom
import LoomFlow
import LoomSystem
import LoomViews
import MasthainCore
import MasthainUI
import TLS
import TLSCore
import TLSTypes

@main struct Main {
    static let post = #"{"id":"1","created_at":"2026-12-29T14:32:00Z","content":"<p>Hello <b>there</b> &amp; good morning</p>","visibility":"public","favourites_count":3,"account":{"id":"2","username":"ada","acct":"ada","display_name":"Ada"},"poll":{"id":"3","options":[{"title":"Tea","votes_count":2},{"title":"Coffee","votes_count":1}]},"media_attachments":[{"id":"4","type":"image","url":"https://m.example/a.png","blurhash":"LEHV6nWB2yk8pyo0adR*.7kCMdnj"}]}"#

    static func has(_ text: String, _ part: String) -> Bool { !text.isEmpty && containsASCIICaseInsensitive(text.utf8Span.span, part.utf8Span.span) }

    static func main() async {
        guard let path = Process.arguments.last, let bytes = Files.read(path), let font = try? TextFont(data: bytes) else { Process.fail("There is no font") }
        let store = MasthainStore { r throws(TLSError) in
            let body = r.url.hasSuffix("/context") ? #"{"ancestors":[],"descendants":[\#(post)]}"# : r.url.hasSuffix("verify_credentials") ? #"{"id":"9","username":"me"}"# : has(r.url, "/timelines/") ? "[\(post)]" : ""
            if body.isEmpty { throw .connectFailed }
            return HTTPSResponse(statusCode: 200, body: Array(body.utf8), cipherSuite: .aes128GCMSHA256)
        }
        for width: Float in [1100, 390] {
            var ui = UI(fonts: { _ in FontCascade(font) }) { $0.show { MasthainRootView(store: store) } }, time = 0.0
            func shows(_ text: String) async -> Bool {
                for _ in 0..<100 {
                    for _ in 0..<10 { time += 0.05; _ = ui.update(width: width, height: 800, scale: 2, time: time) }
                    if ui.outline().elements.contains(where: { has($0.label, text) }) { return true }
                    _ = await Executors.sleep(seconds: 0.01)
                }
                return false
            }
            func expect(_ text: String) async { if !(await shows(text)) { for e in ui.outline().elements { print(e.label) }; Process.fail("There is no \(text) at a width of \(Int(width))") } }
            await expect("Hello there & good morning")
            await expect("Coffee")
            store.signIn(to: "m.example", token: "secret")
            await expect("Welcome, me")
            var post: MastodonStatus?
            for _ in 0..<200 where post == nil { post = store.feed(.timeline(.home)).value.statuses.first; _ = await Executors.sleep(seconds: 0.01) }
            guard let post else { Process.fail("The home timeline is empty: \(store.feed(.timeline(.home)).problem)") }
            store.openThread(post)
            await expect("Replies (1)")
            store.compose()
            await expect("New Post")
            store.draft = nil
            store.signOut()
            await expect("Signed out")
        }
        print("Masthain in Embedded Swift: right")
    }
}
