// MasthainApp/main.swift — Thin macOS Metal launcher hosting MasthainRootView via LoomApple.

import Loom
import LoomApple
import LoomViews
import MasthainUI

Program.run("Masthain", agents: .allowed) { app in
    app.window("Masthain", width: 1120, height: 780) { ui in
        ui.setAccent(Color(0x5E5CE6))
        ui.show { MasthainRootView() }
    }
}
