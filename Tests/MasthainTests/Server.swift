import Foundation
import JSON
import MasthainCore
import Synchronization
import TLS
import TLSCore
import TLSTypes

func account(_ id: String, _ name: String, more: String = "") -> String {
    #"{"id":"\#(id)","username":"\#(name)","acct":"\#(name)","display_name":"\#(name.capitalized)","followers_count":12,"fields":[]\#(more)}"#
}
func post(_ id: String, by name: String = "ada", _ text: String = "Hello", more: String = "") -> String {
    #"{"id":"\#(id)","created_at":"2026-12-29T14:32:00.000Z","content":"<p>\#(text)</p>","account":\#(account("a-" + name, name)),"favourites_count":3,"visibility":"public"\#(more)}"#
}

/// A Mastodon server that lives in a test.
final class Server: Sendable {
    struct Answer { var status = 200, body = "[]", link = "", seconds = 0.0 }
    private let answers = Mutex<[String: Answer]>([:]), log = Mutex<[MastodonRequest]>([])

    /// - Parameter what: Such as "GET timelines/home".
    func say(_ body: String, to what: String, status: Int = 200, link: String = "", after seconds: Double = 0) {
        answers.withLock { $0[what] = Answer(status: status, body: body, link: link, seconds: seconds) }
    }
    var requests: [MastodonRequest] { log.withLock { $0 } }
    func asked(_ what: String) -> [MastodonRequest] { requests.filter { Self.name($0) == what } }

    private static func name(_ r: MastodonRequest) -> String {
        var path = r.url.split(separator: "/", maxSplits: 2).last.map(String.init) ?? ""
        for start in ["api/v1/", "api/v2/"] where path.hasPrefix(start) { path = String(path.dropFirst(start.count)) }
        return "\(r.method) \(path.prefix { $0 != "?" })"
    }
    func answer(_ r: MastodonRequest) throws(TLSError) -> HTTPSResponse {
        log.withLock { $0.append(r) }
        guard let a = answers.withLock({ $0[Self.name(r)] }) else { throw .connectFailed }
        if a.seconds > 0 { Thread.sleep(forTimeInterval: a.seconds) }
        return HTTPSResponse(statusCode: a.status, body: Array(a.body.utf8), cipherSuite: .aes128GCMSHA256, headers: a.link.isEmpty ? [] : [HTTPHeader(name: "Link", value: a.link)])
    }
}
