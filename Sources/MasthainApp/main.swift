// MasthainApp/main.swift — Thin macOS Metal launcher hosting MasthainRootView via LoomApple
// and running Swift Concurrency tasks on our work-stealing `Executors` scheduler.

import Executors
import Loom
import LoomApple
import LoomViews
import MasthainUI

Executors.install()

Program.run("Masthain", agents: .allowed) { app in
    app.window("Masthain", width: 1200, height: 820) { ui in
        ui.show { MasthainRootView() }
    }
}
