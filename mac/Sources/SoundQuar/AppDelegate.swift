import AppKit
import WebKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var mainWindow: MainWindowController!
    let discord = DiscordPresence()

    func applicationDidFinishLaunching(_ notification: Notification) {
        SplashOverlay.prepare()                             // the launch video loads while the window is built
        mainWindow = MainWindowController()
        buildMenu()
        let discord = self.discord
        mainWindow.nowPlaying.onChange = { discord.update($0) }
        applyDiscordSettings()
        mainWindow.load()
        mainWindow.show()
        SplashOverlay.show(in: mainWindow.window)          // ASCII hands while the app loads underneath
        ScrollActivity.install()                            // no hover effects while a page scrolls (stage 20)
        LiveBench.start(mainWindow)
        if let i = CommandLine.arguments.firstIndex(of: "--native-spike"), CommandLine.arguments.count > i + 1 {
            let link = CommandLine.arguments[i + 1]
            let api = mainWindow.api
            Task { await NativeSpike.run(link: link, api: api) }
        }
    }

    func applyDiscordSettings() {
        discord.configure(enabled: Prefs.discordEnabled, clientID: Prefs.discordClientID)
    }

    func applicationWillTerminate(_ notification: Notification) { discord.shutdown() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Click on the Dock icon brings the hidden window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.show()
        return true
    }

    // MARK: Menu

    private func item(_ title: String, _ action: Selector?, _ key: String = "",
                      mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = target
        return i
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let root = NSMenuItem(); let m = NSMenu(title: title)
        items.forEach { m.addItem($0) }
        root.submenu = m
        return root
    }

    private func buildMenu() {
        let main = NSMenu()
        let name = "SoundQuar"

        main.addItem(submenu(name, [
            item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(showSettings), ",", target: self),
            .separator(),
            item("Hide \(name)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", mods: [.command, .option]),
            .separator(),
            item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q"),
        ]))

        main.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", mods: [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]))

        main.addItem(submenu("View", [
            item("Reload", #selector(reload), "r", target: self),
            item("Back", #selector(goBack), "[", target: self),
            item("Forward", #selector(goForward), "]", target: self),
            item("Home", #selector(goHome), "h", mods: [.command, .shift], target: self),
            item("Search", #selector(focusSearch), "k", target: self),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", mods: [.command, .control]),
        ]))

        main.addItem(submenu("Playback", [
            item("Play / Pause", #selector(playPause), "p", mods: [.command, .option], target: self),
            item("Next Track", #selector(nextTrack), String(UnicodeScalar(NSRightArrowFunctionKey)!), target: self),
            item("Previous Track", #selector(previousTrack), String(UnicodeScalar(NSLeftArrowFunctionKey)!), target: self),
        ]))

        main.addItem(submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Show SoundQuar", #selector(showMain), "0", target: self),
        ]))

        NSApp.mainMenu = main
        NSApp.windowsMenu = main.items.last?.submenu
    }

    @objc func reload() { mainWindow.navigation.reload() }
    @objc func goBack() { mainWindow.navigation.back() }
    @objc func goForward() { mainWindow.navigation.forward() }
    @objc func goHome() { mainWindow.navigation.open(.home) }
    @objc func showSettings() {
        mainWindow.show()
        mainWindow.navigation.openSettings()
    }

    @objc func playPause() { mainWindow.nowPlaying.send(.toggle) }
    @objc func nextTrack() { mainWindow.nowPlaying.send(.next) }
    @objc func previousTrack() { mainWindow.nowPlaying.send(.previous) }
    @objc func focusSearch() { mainWindow.show(); mainWindow.navigation.focusSearch() }
    @objc func showMain() { mainWindow.show() }
}
