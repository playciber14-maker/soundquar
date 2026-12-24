import AppKit
import Foundation

AppResources.registerFonts()

// `SoundQuar --selftest` checks the genre logic and exits without opening a window.
if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run()) }
#if UPDATE_TEST
if let code = UpdateE2E.handle(CommandLine.arguments) { exit(code) }    // test builds only (Update/UpdateE2E.swift)
#endif

// `SoundQuar --render-previews <folder>` draws every page in every preset on made-up data and exits.
if CommandLine.arguments.contains("--bench-scroll") { exit(MainActor.assumeIsolated { ScrollBench.run() }) }
if CommandLine.arguments.contains("--bench-xray") { exit(MainActor.assumeIsolated { XRayBench.run() }) }
if CommandLine.arguments.contains("--bench-pages") { exit(MainActor.assumeIsolated { RibsBench.run() }) }
if CommandLine.arguments.contains("--bench-effects") { exit(MainActor.assumeIsolated { PreviewRenderer.bench() }) }
if let i = CommandLine.arguments.firstIndex(of: "--render-previews") {
    let dir = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : "previews"
    // SQ_PREVIEW_PRESETS=y2k,glitch renders only those presets
    let only = ProcessInfo.processInfo.environment["SQ_PREVIEW_PRESETS"]?
        .split(separator: ",").compactMap { DesignPreset(rawValue: String($0)) }
    exit(MainActor.assumeIsolated { PreviewRenderer.run(outDir: dir, presets: only ?? DesignPreset.allCases) })
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
