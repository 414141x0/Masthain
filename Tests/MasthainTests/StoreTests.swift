import FontLayout
import Foundation
import Loom
import LoomViews
import MasthainCore
@testable import MasthainUI
import Testing
import TLSCore

private let arial = FontCascade(try! TextFont(data: Array(Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/Arial.ttf")))))

@MainActor struct StoreTests {
    let server = Server(), store: MasthainStore

    init() {
        store = MasthainStore { [server] r throws(TLSError) in try server.answer(r) }
        server.say(account("me", "me"), to: "GET accounts/verify_credentials")
        server.say("[\(post("1")),\(post("2", by: "bob", "World"))]", to: "GET timelines/home", link: #"<https://m.example/api/v1/timelines/home?max_id=2>; rel="next""#)
        server.say("[\(post("5", "In public"))]", to: "GET timelines/public")
        server.say("[]", to: "GET notifications")
    }
    /// Waits until something is so, for two seconds at most.
    private func wait(_ what: String = "", for isSo: () -> Bool) async {
        for _ in 0..<400 { if isSo() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        Issue.record("It didn't happen: \(what)")
    }
    private func signIn() async {
        store.signIn(to: "m.example", token: "secret")
        await wait("signing in") { !store.feed(.timeline(.home)).value.statuses.isEmpty }
    }
    private var home: [MastodonStatus] { store.feed(.timeline(.home)).value.statuses }

    @Test func `Signing in, and older posts`() async {
        await signIn()
        #expect(store.destination == .home && store.signedInAccount?.username == "me" && home.map(\.id) == ["1", "2"])
        #expect(server.requests.allSatisfy { $0.url.hasPrefix("https://m.example/") && $0.accessToken == "secret" })
        server.say("[\(post("2")),\(post("3"))]", to: "GET timelines/home")
        await store.load(.timeline(.home), older: true)
        #expect(server.requests.last?.url == "https://m.example/api/v1/timelines/home?max_id=2" && home.map(\.id) == ["1", "2", "3"])
        // Another server never sees the token.
        await store.browse("other.example")
        #expect(server.requests.filter { $0.url.contains("other.example") }.allSatisfy { $0.accessToken.isEmpty } && store.feed(store.currentFeed).value.statuses.first?.id == "5" && home.isEmpty)
    }

    @Test func `What the server doesn't want is taken back`() async {
        await signIn()
        server.say(#"{"error":"Slow down"}"#, to: "POST statuses/1/favourite", status: 429)
        server.say(post("1", more: #","reblogged":true"#), to: "POST statuses/1/reblog")
        store.toggle(.favourite, home[0]); store.toggle(.reblog, home[0])
        #expect(store.latest(home[0]).favourited && store.latest(home[0]).favouritesCount == 4 && store.latest(home[0]).reblogged)
        await wait("the server has said no") { !store.latest(home[0]).favourited }
        await wait("both are done") { server.asked("POST statuses/1/reblog").count == 1 }
        #expect(store.latest(home[0]).favouritesCount == 3 && store.latest(home[0]).reblogged && store.toasts.last?.text == "Slow down")
    }

    @Test func `A post that fails is still there`() async {
        await signIn()
        store.compose(PostDraft(text: "Long thoughts"))
        #expect(await store.post(store.draft!) == false)
        #expect(store.draft?.text == "Long thoughts" && !store.postProblem.isEmpty)
        server.say(post("8", by: "me", "Long thoughts"), to: "POST statuses")
        #expect(await store.post(store.draft!))
        #expect(store.draft == nil && home.first?.id == "8")
        // The server is told that it is the same one.
        let keys = server.asked("POST statuses").map { $0.headers.first?.value }
        #expect(keys.count == 2 && keys[0] == keys[1] && keys[0] != nil)
    }

    @Test func `Late answers stay where they belong`() async {
        await signIn()
        server.say(#"{"ancestors":[],"descendants":[\#(post("11", "to one"))]}"#, to: "GET statuses/1/context", after: 0.15)
        server.say(#"{"ancestors":[],"descendants":[\#(post("22", "to two"))]}"#, to: "GET statuses/2/context")
        let (one, two) = (home[0], home[1])
        store.openThread(one); store.openThread(two)
        await wait("both") { !store.thread(one).value.descendants.isEmpty && !store.thread(two).value.descendants.isEmpty }
        #expect(store.thread(two).value.descendants.map(\.id) == ["22"] && store.thread(one).value.descendants.map(\.id) == ["11"])
        store.popDetail()
        #expect(store.detailStack == [.thread(one)])
        // What a server says after somebody has left it is of no interest.
        server.say("[\(post("99"))]", to: "GET bookmarks", after: 0.1)
        store.go(to: .bookmarks)
        await store.browse("other.example")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(store.feed(.timeline(.bookmarks)).value.statuses.isEmpty)
    }

    @Test func `Guests are asked to sign in`() async {
        await store.begin()
        store.toggle(.favourite, store.feed(store.currentFeed).value.statuses[0])
        #expect(store.showAccountSheet && !store.latest(store.feed(store.currentFeed).value.statuses[0]).favourited)
        store.compose()
        #expect(store.draft == nil && !server.requests.contains { $0.method == "POST" })
    }

    @Test func `Problems have words`() async {
        server.say(#"{"error":"This method requires an authenticated user"}"#, to: "GET timelines/public", status: 422)
        await store.load(.timeline(.local))
        #expect(store.feed(.timeline(.local)).problem == "This method requires an authenticated user")
        server.say("<html>", to: "GET timelines/public")
        await store.load(.timeline(.local))
        #expect(store.feed(.timeline(.local)).problem == MasthainError.unreadable.message)
    }

    @Test(arguments: [1100 as Float, 390]) func `The whole app, wide and narrow`(_ width: Float) async {
        let store = store
        var ui = UI(fonts: { _ in arial }) { ui in ui.show { MasthainRootView(store: store) } }, time = 0.0
        func frames() { for _ in 0..<30 { time += 0.05; _ = ui.update(width: width, height: 800, scale: 2, time: time) } }
        func sees(_ s: String) -> Bool { frames(); return ui.outline().elements.contains { $0.label.contains(s) || $0.value.contains(s) } }
        func press(_ s: String) { frames(); if let e = ui.outline().elements.last(where: { $0.label == s && !$0.actions.isEmpty }) { _ = ui.apply(Command(e.id, .press, by: .person)) } else { Issue.record("There is no \(s)") }; frames() }
        frames()
        await wait("posts") { !store.feed(store.currentFeed).value.statuses.isEmpty }
        #expect(sees("In public"))
        await signIn()
        #expect(sees("World"))
        server.say(#"{"ancestors":[],"descendants":[\#(post("11", "An answer"))]}"#, to: "GET statuses/2/context")
        store.openThread(home[1])
        await wait("the thread") { !store.thread(home[1]).value.descendants.isEmpty }
        #expect(sees("An answer") && sees("Replies (1)"))
        press("Back")
        press("New Post")
        #expect(sees("What's on your mind?"))
        store.draft = nil
        press("Explore")
        #expect(store.destination == .explore && sees("Hashtags"))
    }
}
