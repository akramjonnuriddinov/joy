import Combine
import JoyCore
import SwiftUI

@main
enum Joy {
    @MainActor static func main() {
        // Claude Code starts Joy like this to ask about the disk. No window, and it can only read.
        if CommandLine.arguments.contains("--mcp") {
            return Ask.serve(version: App.version, history: UserDefaults.standard.data(forKey: "history"))
        }
        let delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }
}

/// Owns the menu bar button and the panel under it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = Model()
    private lazy var tools = ToolsWindow(model: model)
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var changes: AnyCancellable?
    private var monitors: [Any] = []
    /// Set by the probe to check how the panel looks on a small MacBook.
    private var smallScreen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // menu bar only, no Dock icon

        let panel = NSHostingController(rootView: PanelView(model: model, openTools: { [weak self] in
            self?.popover.close()
            self?.tools.show()
        }))
        panel.sizingOptions = .preferredContentSize // the popover grows and shrinks with its content
        popover.contentViewController = panel
        // Joy closes the panel itself. With .transient, macOS closes it on mouse-down
        // and the same click on the icon then opens it again.
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.animates = false

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item?.button?.target = self
        item?.button?.action = #selector(togglePanel)
        // objectWillChange fires just before the change, so update on the next turn.
        changes = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
            MainActor.assumeIsolated { self?.updateButton() }
        }
        updateButton()
        model.notifier.onClick = { [weak self] caught in
            guard let self else { return }
            if !popover.isShown { togglePanel() }
            if caught, !model.showsCase { model.toggleCase() }
        }
        model.start()
        Task { await Count.installOnce() }
        #if !SHARE
        if CommandLine.arguments.contains("--example") { model.showExample() }
        #endif
        #if DEBUG
        if CommandLine.arguments.contains("--probe") { probe() }
        #endif
    }

    @objc private func togglePanel() {
        if popover.isShown { return popover.close() }
        guard let button = item?.button else { return }
        model.panelIsOpen = true
        model.refreshLimits()
        // Without room for the arrow and a gap, macOS puts the panel beside the icon instead of under it.
        if let screen = button.window?.screen { model.maxHeight = (smallScreen ? 700 : screen.visibleFrame.height) - 48 }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Clicks in other apps, the desktop or the menu bar.
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            #if DEBUG
            print("real click at", NSEvent.mouseLocation)
            #endif
            MainActor.assumeIsolated { self?.closeIfOutside(NSEvent.mouseLocation) }
        }
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { self?.popover.close() }
            return nil
        }
        monitors = [outside, escape].compactMap { $0 }
    }

    /// The icon's own click is left to togglePanel.
    private func closeIfOutside(_ point: NSPoint) {
        if let button = item?.button, let window = button.window {
            let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
            // No upper limit: a click on the screen's top edge lands exactly on maxY, which contains() leaves out.
            if point.x >= icon.minX, point.x <= icon.maxX, point.y >= icon.minY { return }
        }
        popover.close()
    }

    func popoverDidClose(_ notification: Notification) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        model.panelIsOpen = false
        model.reset()
    }

    private func updateButton() {
        guard let button = item?.button else { return }
        let text = model.space?.free.asSize ?? "–"
        let image = NSImage(systemSymbolName: model.isLow ? "exclamationmark.triangle.fill" : "internaldrive",
                            accessibilityDescription: model.isLow ? String(localized: "Low disk space") : String(localized: "Free disk space"))
        button.image = model.isLow ? image?.withSymbolConfiguration(.init(paletteColors: [.systemRed])) : image
        button.imagePosition = .imageLeading
        button.attributedTitle = NSAttributedString(string: " " + text, attributes: [
            .font: NSFont.menuBarFont(ofSize: 0),
            .foregroundColor: model.isLow ? NSColor.systemRed : NSColor.controlTextColor,
        ])
    }

    #if DEBUG
    /// Opens the real panel, changes its content and prints the window height next to the height it needs.
    private func probe() {
        if CommandLine.arguments.contains("list") {
            let start = Date()
            for c in (try? Choices.list(.nodeModules)) ?? [] { print(c.id, "|", c.detail, "|", c.size.asSize, "|", c.locked ?? "") }
            print("seconds", Date().timeIntervalSince(start))
            fflush(stdout)
            exit(0)
        }
        Task {
            while model.scanning { try? await Task.sleep(for: .milliseconds(200)) }
            if CommandLine.arguments.contains("limits") {
                if CommandLine.arguments.contains("small") { smallScreen = true }
                while model.codex == nil { try? await Task.sleep(for: .milliseconds(200)) }
                item?.button?.performClick(nil)
                await report("limits-only")
                model.toggleChooser(.nodeModules)
                while model.choices == nil, model.choosing != nil { try? await Task.sleep(for: .milliseconds(100)) }
                await report("limits")
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            if CommandLine.arguments.contains("growth") {
                item?.button?.performClick(nil)
                await report("growth-closed")
                model.toggleGrowth()
                await report("growth")
                if let growth = model.growth { print(GrowthSection.text(growth)) }
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            // Waits for a real drop: run it with CFFIXED_USER_HOME set to a test folder, then write a big file there.
            if CommandLine.arguments.contains("caught") {
                print("watching"); fflush(stdout)
                for _ in 0..<480 where model.caught == nil { try? await Task.sleep(for: .seconds(1)) }
                item?.button?.performClick(nil)
                await report("case-card")
                model.toggleCase()
                await report("case-open")
                if let found = model.caught {
                    print(found.headline, "|", found.crime, "|", found.quote, "|", found.record ?? "")
                    if let i = CommandLine.arguments.firstIndex(of: "--probe"), let png = Poster.picture(found) {
                        try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1] + "/poster.png"))
                    }
                }
                model.followCase()
                await report("case-clean")
                print("confirming", model.confirming?.rawValue ?? "none", "case still open", model.caught != nil)
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            if CommandLine.arguments.contains("posters") {
                for (n, junk) in ([nil] + Junk.allCases.map(Optional.some)).enumerated() {
                    let found = Case(suspect: junk, bytes: 8_400_000_000, since: .now.addingTimeInterval(n < 6 ? -1200 : -90_000), found: .now,
                                     earlier: n % 3 == 0 && n > 0 ? .init(bytes: 12_300_000_000, since: .now.addingTimeInterval(-604_800)) : nil)
                    let i = CommandLine.arguments.firstIndex(of: "--probe") ?? 0
                    try? Poster.picture(found)?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1] + "/poster-\(junk?.rawValue ?? "none").png"))
                }
                return NSApp.terminate(nil)
            }
            if CommandLine.arguments.contains("system") {
                item?.button?.performClick(nil)
                let start = Date()
                model.toggleSystemData()
                await report("system-start")
                while model.measuringSystemData { try? await Task.sleep(for: .milliseconds(200)) }
                print("seconds", Date().timeIntervalSince(start))
                for p in model.systemData { print(p.size.asSize, "|", p.title, "|", p.advice) }
                print("still measuring", model.measuringSystemData, "sources", SystemData.Source.allCases.count)
                if !popover.isShown { item?.button?.performClick(nil) }
                if !model.showsSystemData { model.toggleSystemData() }
                await report("system")
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            if CommandLine.arguments.contains("update") {
                for _ in 0..<50 where model.update == nil { try? await Task.sleep(for: .milliseconds(200)) }
                item?.button?.performClick(nil)
                await report("update")
                model.installUpdate() // restarts Joy if it works
                while model.updating { try? await Task.sleep(for: .milliseconds(200)) }
                print("found", model.update?.version ?? "none", "problem", model.updateProblem ?? "none")
                await report("update-problem")
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            if CommandLine.arguments.contains("tools") {
                await showTools()
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            // Only for a test home: cleans, trashes and puts back for real.
            if CommandLine.arguments.contains("undo"), ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil {
                item?.button?.performClick(nil)
                await report("undo-start")
                for junk in [Junk.xcode, .packages] where model.rows.contains(junk) {
                    model.askToClean(junk); await report("preview-\(junk.rawValue)")
                    print(junk.rawValue, (model.preview ?? []).map { $0.url.path.shortPath + " " + $0.size.asSize })
                }
                model.confirming = nil
                model.clean(.xcode)
                while model.cleaning != nil { try? await Task.sleep(for: .milliseconds(100)) }
                print("cleaned", model.message ?? "", model.journal.entries.map { $0.title + " " + $0.bytes.asSize })
                model.toggleChooser(.nodeModules)
                while model.choices == nil { try? await Task.sleep(for: .milliseconds(100)) }
                model.selectAll(true)
                model.confirming = .nodeModules
                await report("undo-confirm")
                model.deleteSelected()
                while model.cleaning != nil { try? await Task.sleep(for: .milliseconds(100)) }
                await report("undo-trashed")
                let paths = model.journal.entries[0].trashed
                print("trashed", paths.map(\.to.path), "undo", model.undo != nil, "can", model.journal.entries[0].canPutBack)
                if let undo = model.undo { print("problem", model.putBack(undo) ?? "none") }
                await report("undo-back")
                print("back", paths.allSatisfy { FileManager.default.fileExists(atPath: $0.from.path) }, model.journal.total.asSize)
                let t = tools.tools
                @MainActor func wait(_ busy: @MainActor () -> Bool) async { while busy() { try? await Task.sleep(for: .milliseconds(100)) } }
                @MainActor func check(_ name: String) {
                    let gone = t.undo.flatMap { id in model.journal.entries.first { $0.id == id } }?.trashed ?? []
                    print(name, t.message ?? "", gone.map(\.from.path.shortPath), "gone", gone.allSatisfy { !FileManager.default.fileExists(atPath: $0.from.path) })
                    if let id = t.undo { t.putBack(id) }
                    print(name, "back", t.message ?? "", !gone.isEmpty && gone.allSatisfy { FileManager.default.fileExists(atPath: $0.from.path) })
                }
                t.startScan(); await wait { t.scanning }
                t.findDuplicates(); await wait { t.finding }
                t.chooseCopies(true); t.deleteCopies(); await wait { t.deleting }
                check("copies")
                t.loadApps(); await wait { t.measuringApps }
                if let app = t.apps.first(where: { !$0.url.path.hasPrefix("/Applications/") }) {
                    t.show(app); await wait { t.leftovers == nil }
                    print("leftovers", (t.leftovers ?? []).map { ($0.isSure ? "sure " : "check ") + $0.id.shortPath })
                    t.removeApp(); await wait { t.deleting }
                    check("app")
                }
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            if CommandLine.arguments.contains("closing") {
                await checkClosing()
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            if CommandLine.arguments.contains("place") {
                // Run it with --example, so the panel is as tall as it gets.
                for withWindow in [false, true] {
                    if withWindow { tools.show(.access) }
                    for _ in 1...2 {
                        if !popover.isShown { item?.button?.performClick(nil) }
                        await report("place-opened")
                        model.toggleChooser(.emulators); await report("place-tall")
                        popover.close()
                    }
                }
                fflush(stdout)
                return NSApp.terminate(nil)
            }
            item?.button?.performClick(nil)
            await report("opened")
            model.showsSettings = true; await report("settings-open")
            model.showsSettings = false; await report("settings-closed")
            for junk in Junk.allCases where !junk.isSafe {
                model.toggleChooser(junk); await report("choose-\(junk.rawValue)")
                model.toggleChooser(junk)
            }
            await report("chooser-closed")
            await checkClosing()
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }

    /// Opens every page of the window and takes a picture of it.
    private func showTools() async {
        let t = tools.tools, arguments = CommandLine.arguments
        func picture(_ name: String) async {
            try? await Task.sleep(for: .seconds(1.2))
            guard let view = tools.shown?.contentView?.superview, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds),
                  let i = arguments.firstIndex(of: "--probe") else { return print(name, "no window") }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arguments[i + 1] + "/\(name).png"))
        }
        if arguments.contains("light") { NSApp.appearance = NSAppearance(named: .aqua) } else { NSApp.appearance = NSAppearance(named: .darkAqua) }
        item?.button?.performClick(nil)
        popover.close()
        tools.show(.map)
        await picture("tools-start")
        var start = Date()
        t.startScan()
        while t.scanning { try? await Task.sleep(for: .milliseconds(100)) }
        print("scan seconds", Date().timeIntervalSince(start), "files", t.scan?.files ?? 0, "size", t.scan?.tree.size.asSize ?? "", "blocked", t.scan?.blocked.count ?? 0, "candidates", t.scan?.candidates.count ?? 0)
        UserDefaults.standard.set(false, forKey: "mapIsRound"); await picture("tools-map")
        UserDefaults.standard.set(true, forKey: "mapIsRound"); await picture("tools-rings")
        UserDefaults.standard.removeObject(forKey: "mapIsRound")
        if let first = t.opened.last?.children.first(where: { !$0.children.isEmpty }) { t.opened.append(first); await picture("tools-map-inside") }
        t.page = .files; await picture("tools-files")
        t.page = .duplicates; await picture("tools-duplicates-start")
        start = Date()
        t.findDuplicates()
        while t.finding { try? await Task.sleep(for: .milliseconds(100)) }
        print("duplicates seconds", Date().timeIntervalSince(start), "groups", t.groups?.count ?? -1)
        t.chooseCopies(true); await picture("tools-duplicates")
        print("copies", t.chosenCopies.count, "free", t.copiesFree.asSize)
        t.chooseCopies(false)
        t.page = .apps; await picture("tools-apps-start")
        while t.measuringApps { try? await Task.sleep(for: .milliseconds(100)) }
        for app in t.apps { print("app", app.name, app.size.asSize, app.lastUsed?.description ?? "-", app.locked ?? "") }
        if let i = arguments.firstIndex(of: "app"), let app = t.apps.first(where: { $0.name == arguments[i + 1] }) {
            t.show(app)
            while t.leftovers == nil { try? await Task.sleep(for: .milliseconds(100)) }
            for file in t.leftovers ?? [] { print("leftover", file.isSure, file.size?.asSize ?? "hidden", file.id.shortPath) }
            await picture("tools-app")
        }
        t.page = .history; await picture("tools-history")
        t.page = .access; await picture("tools-access")
        print("dock while open", NSApp.activationPolicy() == .regular)
        tools.shown?.performClose(nil)
        try? await Task.sleep(for: .milliseconds(500))
        print("closed", tools.shown == nil, "dock after", NSApp.activationPolicy() == .regular)
    }

    /// Every way of closing must close the panel and also its open sections.
    private func checkClosing() async {
        guard let button = item?.button, let window = button.window else { return }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        func check(_ step: String, open: Bool) async {
            try? await Task.sleep(for: .milliseconds(400))
            let fresh = model.choosing == nil && !model.showsSettings && !model.showsSystemData && !model.showsGrowth && !model.showsCase && model.selected.isEmpty
            print(step, popover.isShown == open && (open || fresh && monitors.isEmpty) ? "ok" : "WRONG")
        }
        if !popover.isShown { button.performClick(nil) }
        model.toggleChooser(.codex)
        closeIfOutside(NSPoint(x: frame.midX, y: frame.midY)); await check("press-on-icon-keeps-open", open: true)
        closeIfOutside(NSPoint(x: frame.midX, y: frame.maxY)); await check("press-on-top-edge-keeps-open", open: true)
        button.performClick(nil); await check("second-click-closes", open: false)
        button.performClick(nil); await check("third-click-opens-fresh", open: true)
        print("sections closed", model.choosing == nil)
        model.toggleSettings()
        closeIfOutside(NSPoint(x: 10, y: 10)); await check("click-outside-closes", open: false)
        button.performClick(nil); model.toggleSettings(); await check("opened-again", open: true)
        if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: 0, context: nil, characters: "\u{1b}",
                                      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            NSApp.postEvent(key, atStart: false)
        }
        await check("escape-closes", open: false)
    }

    private func report(_ step: String) async {
        try? await Task.sleep(for: .seconds(1.5))
        guard let view = popover.contentViewController?.view, let window = view.window else { return print(step, "no window") }
        let needed = NSHostingView(rootView: PanelView(model: model)).fittingSize.height
        if let button = item?.button, let bar = button.window {
            let icon = bar.convertToScreen(button.convert(button.bounds, to: nil))
            print(step, abs(window.frame.midX - icon.midX) < 2 ? "under the icon" : "NOT UNDER THE ICON", window.frame.midX - icon.midX)
        }
        print(step, "shown", popover.isShown, "panel", view.frame.height, "needed", needed, "top", window.frame.maxY)
        if let i = CommandLine.arguments.firstIndex(of: "--probe"), i + 1 < CommandLine.arguments.count,
           let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            NSColor(white: 0.18, alpha: 1).setFill()
            view.bounds.fill()
            NSGraphicsContext.restoreGraphicsState()
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1] + "/\(step).png"))
        }
    }
    #endif
}
