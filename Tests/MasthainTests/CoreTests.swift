import JSON
import Loom
@testable import MasthainCore
import Raster
import Testing
import TLS

private func status(_ json: String) -> MastodonStatus? { var r = JSONReader(json.utf8Span.span); return MastodonStatus(&r) }

@MainActor struct CoreTests {
    @Test func `A post with everything a server can leave out or get wrong`() throws {
        let s = try #require(status(post("1", more: #"""
            ,"in_reply_to_id":null,"language":null,"spoiler_text":"Food","poll":null,"card":null,"reblog":null,"replies_count":"7","reblogs_count":99999999999999999999999,
            "media_attachments":[{"id":"m","type":"video","url":"https://c.example/clip.mp4?v=1","preview_url":null,"description":null,
              "meta":{"original":{"width":1920,"height":1080,"duration":14.6},"small":{"width":400,"height":225}}},{"type":"image"},7],
            "mentions":[{"acct":"bob@b.example"}],"something":{"new":[1,{"deep":[]}]}
            """#)))
        #expect(s.repliesCount == 7 && s.reblogsCount == 0 && s.favouritesCount == 3)
        #expect(s.sensitive && s.language.isEmpty && s.inReplyToId == nil && s.poll == nil)
        #expect(s.attachments.count == 1 && s.attachments[0].width == 1920 && s.attachments[0].formattedDuration == "0:15" && s.attachments[0].suggestedFilename == "Masthain-m.mp4")
        #expect(s.mentions == ["bob@b.example"])
        #expect(s.seconds == 1_798_554_720)
    }

    @Test func `A boost is the post of somebody else`() throws {
        let s = try #require(status(post("2", by: "bob", "", more: #","reblog":\#(post("1", more: #","reblog":\#(post("0"))"#))"#)))
        #expect(s.id == "1" && s.account.username == "ada" && s.rebloggedBy?.username == "bob")
        // However deep they are in each other, nothing breaks.
        let deep = String(repeating: #"{"id":"1","reblog":"#, count: 50_000)
        #expect(status(deep) == nil)
    }

    @Test(arguments: [
        ("<p>One</p><p>Two<br />three</p>", "One\n\nTwo\nthree"),
        ("<p>a &amp; b &lt;c&gt; &#39;d&#39; &#x1F600; AT&T &nope; 5 & 6</p>", "a & b <c> 'd' 😀 AT&T &nope; 5 & 6"),
        ("<ul><li>x</li><li>y</li></ul>end", "• x\n• y\n\nend"),
        (#"<a href="https://e.example/long/way"><span class="invisible">https://</span><span class="ellipsis">e.example/long</span><span class="invisible">/way</span></a>"#, "e.example/long…"),
        ("<script>alert(1)</script>after", "after"),
        (#"<p title="a > b">text"#, "text"),
        ("text <b", "text "),
    ])
    func `Text of HTML`(_ html: String, _ text: String) { #expect(HTMLToRichText.convert(html).string == text) }

    @Test func `Links lead where the server says`() {
        func link(_ a: String) -> String? { HTMLToRichText.convert(a + "x</a>").spans.first?.link }
        #expect(link(#"<a href="https://m.example/@ada" class="u-url mention">"#) == "@ada@m.example")
        #expect(link(#"<a class='mention hashtag' href='https://m.example/tags/gr%C3%BCn'>"#) == "#grün")
        // Neither of these is somebody in the Fediverse.
        #expect(link(#"<a href="https://video.example/@channel/tags/x?a=1&amp;b=2">"#) == "https://video.example/@channel/tags/x?a=1&b=2")
        #expect(link(#"<a data-href="https://no.example" href="https://yes.example">"#) == "https://yes.example")
        // Spans in spans in spans don't leave anything hidden behind.
        let many = String(repeating: "<span>", count: 100) + #"<span class="invisible">no</span>"# + String(repeating: "</span>", count: 100) + "yes"
        #expect(HTMLToRichText.convert(many).string == "yes")
    }

    @Test func `Filters look at what people see`() throws {
        var f = StatusFilter()
        f.add(.words("mention"), .hide); f.add(.words("GRÜN"), .warn)
        #expect(f.decide(try #require(status(post("1", #"<a class=\"mention\" href=\"https://x.example\">you</a>"#)))) == .show)
        #expect(f.decide(try #require(status(post("1", "Alles gr&#252;n")))) == .warn(title: "GRÜN"))
        f.add(.account("ada"), .hide)
        #expect(f.decide(try #require(status(post("1")))) == .hide)
    }

    @Test func `A draft for the server`() throws {
        var d = PostDraft.answer(to: try #require(status(post("9", more: #","visibility":"private","mentions":[{"acct":"bob"},{"acct":"me"}]"#).replacing(#""visibility":"public","#, with: ""))), from: MastodonAccount(id: "m", username: "me", acct: "me"))
        #expect(d.text == "@ada @bob " && d.visibility == .private)
        d.text = "\"Quoted\"\n\u{1}"; d.pollOptions = ["a", "", "b", String(repeating: "c", count: 5000)]
        let json = String(decoding: d.json, as: UTF8.self)
        #expect(json.hasPrefix(#"{"status":"\"Quoted\"\n\u0001","visibility":"private","in_reply_to_id":"9","poll":{"options":["a","b","ccc"#) && json.hasSuffix(#"ccc"],"expires_in":86400,"multiple":false}}"#))
        #expect(PostDraft(text: "Hi @ada@far.example https://e.example/\(String(repeating: "x", count: 99)) 👩‍👩‍👧").length == 3 + 5 + 23 + 1 + 1)
    }

    @Test func `Names of servers, times and pages`() {
        for typed in ["mastodon.social", " https://Mastodon.Social/@me ", "@me@mastodon.social", "http://mastodon.social?x"] { #expect(SessionCredentials.normalizeInstance(typed) == "mastodon.social") }
        let now = 1_798_554_720
        #expect(RelativeTime.format("2026-12-29T14:32:00Z", now: now) == "now")
        #expect(RelativeTime.format("2026-12-29T12:31:00Z", now: now) == "2h" && RelativeTime.format("2024-02-29T00:00:00Z", now: now) == "Feb 29, 2024")
        #expect(RelativeTime.format("yesterday", now: now) == "" && RelativeTime.clock(3723) == "1:02:03" && RelativeTime.clock(.nan) == "0:00")
        let links = #"<https://a.example/api/v1/bookmarks?max_id=5>; rel="next", <https://a.example/x>; rel="prev""#
        #expect(MastodonClient.next(links, on: "a.example") == "https://a.example/api/v1/bookmarks?max_id=5")
        // The token would go along.
        #expect(MastodonClient.next(links, on: "b.example") == "" && MastodonClient.next("", on: "a.example") == "")
    }

    @Test func `Colours in 28 letters`() throws {
        let p = try #require(BlurHash.decode("LEHV6nWB2yk8pyo0adR*.7kCMdnj"))
        for (x, y, color) in [(0, 0, [135, 164, 177]), (31, 0, [137, 166, 181]), (13, 17, [162, 133, 112]), (31, 23, [132, 142, 147])] {
            for k in 0..<3 { #expect(abs(Int(p.pixels[(y * p.width + x) * 4 + k]) - color[k]) <= 1) }
        }
        #expect(BlurHash.decode("00TSUA")?.pixels.allSatisfy { $0 == 255 } == true)
        #expect(BlurHash.decode("") == nil && BlurHash.decode("LEHV6nWB2yk8pyo0adR*.7kCMdn") == nil && BlurHash.decode("ä€HV6nWB2yk8pyo0adR*.7kCMdnj") == nil && BlurHash.decode(String(repeating: "~", count: 184)) == nil)
    }
}
