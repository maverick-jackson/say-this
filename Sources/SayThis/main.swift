import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = SayModel()
    var statusItem: NSStatusItem!
    var panel: NSPanel!
    var muteItem: NSMenuItem!
    var settingsWindow: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = NSHostingView(rootView: SayView(model: model, openSettings: { [weak self] in self?.showSettings() }))
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 424, height: 170),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Say this"
        panel.contentView = host
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.center()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Say this") {
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "Say"
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "About Say This", action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show Say this", action: #selector(showPanel), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Voice settings...", action: #selector(showSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Stop speaking", action: #selector(stopSpeaking), keyEquivalent: "").target = self
        muteItem = menu.addItem(withTitle: "Mute", action: #selector(toggleMute), keyEquivalent: "")
        muteItem.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        showPanel()
    }

    func menuWillOpen(_ menu: NSMenu) {
        muteItem.state = model.muted ? .on : .off
    }

    @objc func showPanel() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 560),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            w.title = "Say this: voice settings"
            w.contentView = NSHostingView(rootView: SettingsView(model: model))
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    @objc func showAbout() {
        let credits = NSAttributedString(
            string: "A voice box for Skydive.\n\nUnofficial and independent. Not affiliated with or endorsed by OpenAI, Skydive, Apple or xAI.",
            attributes: [.font: NSFont.systemFont(ofSize: 11)]
        )
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Say This",
            .credits: credits,
        ])
    }

    @objc func stopSpeaking() { model.stop() }
    @objc func toggleMute() { model.muted.toggle() }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.accessory)
app.run()
