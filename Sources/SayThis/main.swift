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
        if let img = NSImage(systemSymbolName: "ellipsis.bubble.fill", accessibilityDescription: "Say This") {
            img.isTemplate = true
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "Say"
        }
        statusItem.button?.setAccessibilityLabel("Say This")
        statusItem.button?.toolTip = "Say This"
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

        installMainMenu()
        showPanel()
    }

    /// Standard main menu so Cmd+V, Cmd+C, Cmd+X, Cmd+A and Cmd+Z reach text fields
    /// (an accessory app has none by default, which makes Cmd+V beep).
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Say This")
        appMenu.addItem(withTitle: "About Say This", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Say This", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
        main.addItem(windowItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    func menuWillOpen(_ menu: NSMenu) {
        muteItem.state = model.muted ? .on : .off
    }

    @objc func showPanel() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.focusTick += 1
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let screenH = NSScreen.main?.visibleFrame.height ?? 700
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: min(560, screenH - 60)),
                styleMask: [.titled, .closable, .resizable],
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
            string: "A voice box for Skydive.\n\nUnofficial and independent. Not affiliated with or endorsed by OpenAI, Skydive, Apple.",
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
