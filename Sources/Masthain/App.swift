// Starts the app.

import LoomApple
import LoomViews
import MasthainUI

@main struct Masthain: App {
    private let store = MasthainStore()
    static var agents: Program.Agents { .allowed }
    var body: some Scene { WindowGroup("Masthain", width: 1200, height: 820) { [store] in MasthainRootView(store: store) } }
}
