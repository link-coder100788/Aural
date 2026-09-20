import SwiftUI

@main
struct AuralApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView().environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open WAV…") { model.openFilePanel() }.keyboardShortcut("o")
                Button("Export Processed WAV…") { Task { await model.export() } }.keyboardShortcut("e")
            }
            CommandMenu("Audio") {
                Button(model.isLive ? "Stop Processing" : "Process System Audio") {
                    model.source = .system
                    model.toggleLive()
                }.keyboardShortcut("l")
				Button(model.isPaused ? "Resume Live View" : "Pause Live View") { model.togglePause() }
					.keyboardShortcut(.space, modifiers: [])
					.disabled(!model.isLive)
                Button("Toggle Bypass") { model.setBypass(!model.bypass) }.keyboardShortcut("b")
                Button("Reset EQ") { model.resetEQ() }.keyboardShortcut("r")
            }
        }
    }
}
