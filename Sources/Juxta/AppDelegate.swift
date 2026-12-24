import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var controllers: [CompareWindowController] = []
    /// Quitting is waiting for answers about pasted text.
    private var isReviewingPastes = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let files = Self.fileArguments()
        if !files.isEmpty { openFiles(files) }
        // Files passed via Finder / `open` arrive through application(_:open:); only
        // show an empty window if nothing else opened one.
        DispatchQueue.main.async {
            if self.controllers.isEmpty { self.newComparison(nil) }
        }
        NSApp.activate()
        ScrollBench.runIfRequested()
        #if DEBUG
        DebugSnapshot.runIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Asks about pasted text that isn't saved: in its window when there is one, else once
    /// for all of them, with the choice to go through them one by one.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isReviewingPastes else { return .terminateLater }
        let unsaved = controllers.filter(\.hasUnsavedPaste)
        guard !unsaved.isEmpty else { return .terminateNow }
        if unsaved.count > 1 {
            let alert = NSAlert()
            alert.messageText = "\(unsaved.count) comparisons have pasted text that will be lost."
            alert.informativeText = "Pasted text is only kept in its window until you save it."
            alert.addButton(withTitle: "Review…")
            alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: return .terminateNow
            default: return .terminateCancel
            }
        }
        isReviewingPastes = true
        // The reply can't come before this method returns.
        DispatchQueue.main.async { self.reviewPastes(in: unsaved[...]) }
        return .terminateLater
    }

    /// Asks in each window in turn, then quits. Cancelling in one keeps the app open.
    private func reviewPastes(in remaining: ArraySlice<CompareWindowController>) {
        guard let controller = remaining.first else { return finishReview(quits: true) }
        controller.confirmClose { closed in
            if closed { self.reviewPastes(in: remaining.dropFirst()) } else { self.finishReview(quits: false) }
        }
    }

    private func finishReview(quits: Bool) {
        isReviewingPastes = false
        NSApp.reply(toApplicationShouldTerminate: quits)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { newComparison(nil) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        openFiles(urls)
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "New Comparison", action: #selector(newComparison(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "New Comparison from Clipboard",
                     action: #selector(newComparisonFromClipboard(_:)), keyEquivalent: "")
        for item in menu.items { item.target = self }
        return menu
    }

    /// Paths given on the command line (skipping AppKit's `-Key value` arguments).
    private static func fileArguments() -> [URL] {
        var urls: [URL] = []
        var arguments = CommandLine.arguments.dropFirst().makeIterator()
        while let argument = arguments.next() {
            if argument.hasPrefix("-") {
                _ = arguments.next()
                continue
            }
            if FileManager.default.fileExists(atPath: argument) {
                urls.append(URL(fileURLWithPath: argument).standardizedFileURL)
            }
        }
        return urls
    }

    private var frontController: CompareWindowController? {
        (NSApp.keyWindow?.windowController ?? NSApp.mainWindow?.windowController)
            as? CompareWindowController
    }

    func openFiles(_ urls: [URL]) {
        // A saved comparison always gets its own window, never one side of another.
        for url in urls where CompareWindowController.isSavedComparison(url) {
            makeController().open(savedAt: url)
        }
        var queue = urls.filter { !CompareWindowController.isSavedComparison($0) }[...]
        // Fill an empty frontmost window before opening new ones. A side still loading
        // isn't empty, or a second open in quick succession would replace the first.
        if let front = frontController, front.freeSides.count == 2, queue.count >= 2 {
            front.load(left: queue.popFirst(), right: queue.popFirst())
        } else if let front = frontController, let side = front.freeSides.first, queue.count == 1 {
            front.load(queue.removeFirst(), into: side)
        }
        while !queue.isEmpty {
            let controller = makeController()
            controller.load(left: queue.popFirst(), right: queue.popFirst())
        }
    }

    @discardableResult
    private func makeController() -> CompareWindowController {
        let controller = CompareWindowController()
        controller.onClose = { [weak self] closed in
            self?.controllers.removeAll { $0 === closed }
        }
        if let previous = frontController?.window ?? controllers.last?.window {
            controller.window?.setFrame(previous.frame, display: false)
            controller.window?.cascadeTopLeft(from: NSPoint(x: previous.frame.minX, y: previous.frame.maxY))
        } else {
            controller.window?.center()
        }
        controllers.append(controller)
        controller.showWindow(nil)
        return controller
    }

    @objc func newComparison(_ sender: Any?) {
        makeController()
    }

    /// Always opens a new window, since the front one is usually already full. Copied
    /// files open like dropped ones; Finder also puts their names on the clipboard as text.
    @objc func newComparisonFromClipboard(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let urls = pasteboard.fileURLs
        if !urls.isEmpty {
            makeController().load(left: urls.first, right: urls.dropFirst().first)
        } else if let text = pasteboard.text {
            makeController().paste(text, into: .left)
        } else {
            NSSound.beep()
        }
    }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.showWindow(sender)
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose two files to compare"
        panel.prompt = "Compare"
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            self?.openFiles(panel.urls)
        }
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openFiles([url])
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(newComparisonFromClipboard(_:)) {
            let pasteboard = NSPasteboard.general
            return pasteboard.text != nil || !pasteboard.fileURLs.isEmpty
        }
        return true
    }
}
