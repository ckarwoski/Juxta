#if DEBUG
import AppKit
import JuxtaCore

/// Development aid: `JUXTA_SNAPSHOT=/path/prefix` renders the front window to PNGs
/// (initial state, then after "next change" steps given by JUXTA_STEPS) and quits.
/// `JUXTA_SLOW_COMPARE=<seconds>` keeps the comparison running to capture the progress bar.
/// `JUXTA_ACTIONS=next,swap,reload,prev,bigger,smaller,actual,select,selectall` runs those steps instead
/// of JUXTA_STEPS "next"s (`select` selects characters on the left and the change on the right).
/// `drag`, `word`, `worddrag`, `line`, `shift` and `gutter` send the panes mouse events in the change,
/// like `select` does directly, and print what each pane would copy; `saveReopen` saves the
/// comparison to $TMPDIR the way File › Save Comparison… does (JUXTA_NOTE sets the note) and
/// replaces the window with one opened from that file; `reopenPaste` opens that file again
/// and pastes on the left while it is still loading, then closes the old window, and
/// prints which sides the next paste could fill; `selectFiller` selects the left pane's
/// first filler rows, and `loadBinary` loads a file on the right that can't be opened;
/// `pasteLeft` and `pasteRight` paste a line of text, `newWindow` opens an empty window in front,
/// `close` and `quit` do what ⌘W and ⌘Q do, and `button1` to `button3` press that button of the
/// alert showing, or Save in a save panel (into $TMPDIR); after each of these it prints the
/// windows, whether they're marked edited, and the alert;
/// `exportHTML` exports the page to $TMPDIR as File › Export as HTML… does (JUXTA_EXPORT_ALL=1
/// for all lines, else 3 lines of context; JUXTA_EXPORT_PATHS=1 includes file paths);
/// `JUXTA_HC=1` uses the Increase Contrast appearance (with JUXTA_DARK, the dark one);
/// `JUXTA_AX=1` prints what VoiceOver would see after each capture; `JUXTA_SETTINGS=1` also
/// captures the Settings window.
enum DebugSnapshot {
    private static var actions: [String] = []
    private static var dumpsAccessibility = false

    static func runIfRequested() {
        guard let prefix = ProcessInfo.processInfo.environment["JUXTA_SNAPSHOT"] else { return }
        let env = ProcessInfo.processInfo.environment
        actions = env["JUXTA_ACTIONS"]?.split(separator: ",").map(String.init)
            ?? Array(repeating: "next", count: Int(env["JUXTA_STEPS"] ?? "0") ?? 0)
        dumpsAccessibility = env["JUXTA_AX"] != nil
        let steps = actions.count
        NSApp.appearance = NSAppearance(named: env["JUXTA_DARK"] != nil ? .darkAqua : .aqua)
        // Only Juxta's own colors; system colors follow the real setting.
        Theme.forcesHighContrast = env["JUXTA_HC"] != nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard let window = NSApp.windows.first(where: { $0.windowController is CompareWindowController }),
                  let controller = window.windowController as? CompareWindowController else { exit(1) }
            print("title:", window.title, "subtitle:", window.subtitle)
            capture(window, "\(prefix)-0.png")
            // JUXTA_SETTINGS: also capture the Settings window.
            if ProcessInfo.processInfo.environment["JUXTA_SETTINGS"] != nil {
                SettingsWindowController.shared.showWindow(nil)
                if let settings = SettingsWindowController.shared.window {
                    settings.contentView?.wantsLayer = true
                    capture(settings, "\(prefix)-settings.png")
                }
            }
            // JUXTA_CANCEL: cancel what is running (with JUXTA_SLOW_COMPARE) and capture that.
            guard ProcessInfo.processInfo.environment["JUXTA_CANCEL"] != nil else {
                return step(1, of: steps, controller, window, prefix)
            }
            controller.cancelOperation(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                print("subtitle:", window.subtitle)
                capture(window, "\(prefix)-cancelled.png")
                step(1, of: steps, controller, window, prefix)
            }
        }
    }

    /// Captures a while after each step, so background work it starts (long-line
    /// highlights, and the scrolling that waits on them) shows up.
    private static func step(_ n: Int, of steps: Int, _ controller: CompareWindowController,
                             _ window: NSWindow, _ prefix: String) {
        guard n <= steps else { exit(0) }
        let action = actions[n - 1]
        controller.lastAnnouncement = nil
        switch action {
        case "prev": controller.goToPreviousChange(nil)
        case "swap": controller.swapSides(nil)
        case "reload": controller.reloadDocuments(nil)
        case "bigger": controller.increaseFontSize(nil)
        case "smaller": controller.decreaseFontSize(nil)
        case "actual": controller.resetFontSize(nil)
        case "select": select(controller)
        case "selectall": controller.debugPanes[0].selectAll(nil)
        case "drag", "word", "worddrag", "line", "shift", "gutter": mouse(action, controller)
        case "selectFiller": selectFiller(controller)
        case "loadBinary": loadBinary(controller)
        case "saveReopen": saveReopen(controller)
        case "reopenPaste": reopenPaste(controller)
        case "pasteLeft": controller.paste("Pasted on the left\n", into: .left)
        case "pasteRight": controller.paste("Pasted on the right\n", into: .right)
        case "newWindow": (NSApp.delegate as? AppDelegate)?.newComparison(nil)
        // On the run loop, since an alert run inside a main queue block would hold up the
        // queue, and with it the next step.
        case "close": RunLoop.main.perform { window.performClose(nil) }
        case "quit": RunLoop.main.perform { NSApp.terminate(nil) }
        case "button1", "button2", "button3": press(Int(action.suffix(1))! - 1)
        case "exportHTML":
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Juxta export.html")
            let all = ProcessInfo.processInfo.environment["JUXTA_EXPORT_ALL"] != nil
            let paths = ProcessInfo.processInfo.environment["JUXTA_EXPORT_PATHS"] != nil
            controller.exportHTML(to: url, extent: all ? .all : .context(3), includesPaths: paths) { error in
                print(error.map { "exportHTML failed: \($0.localizedDescription)" } ?? "exportHTML wrote \(url.path)")
            }
        default: controller.goToNextChange(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            // saveReopen replaced the window; the later steps use the new one.
            let window = NSApp.orderedWindows.first { $0.isVisible && $0.windowController is CompareWindowController } ?? window
            let controller = window.windowController as? CompareWindowController ?? controller
            print("step \(n) \(action) title:", window.title, "subtitle:", window.subtitle)
            if dumpsAccessibility {
                print("announcement:", controller.lastAnnouncement ?? "none")
            }
            if ["select", "selectall", "selectFiller", "loadBinary"].contains(action) || mouseActions.contains(action) {
                let copyItem = NSMenuItem(title: "Copy", action: #selector(DiffPaneView.copy(_:)), keyEquivalent: "")
                for (pane, side) in zip(controller.debugPanes, ["left", "right"]) {
                    print("  \(side) copies:", pane.accessibilitySelectedText().map { String(reflecting: String($0.prefix(200))) } ?? "nothing",
                          pane.validateMenuItem(copyItem) ? "" : "(Copy is disabled)")
                }
            }
            if closingActions.contains(action) { printClosing() }
            capture(window, "\(prefix)-\(n).png")
            step(n + 1, of: steps, controller, window, prefix)
        }
    }

    private static let closingActions: Set = ["pasteLeft", "pasteRight", "newWindow", "close", "quit",
                                              "button1", "button2", "button3"]

    /// The alert or panel waiting for an answer: a sheet, or the app's modal alert.
    private static var question: NSWindow? {
        NSApp.modalWindow ?? NSApp.windows.first { $0.isVisible && $0.attachedSheet != nil }?.attachedSheet
    }

    private static func buttons(in view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        return ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    private static let alertTitles = ["Save Pasted Text…", "Review…", "Close", "Quit Anyway", "Cancel"]

    /// The alert's buttons in the order they were added.
    private static func alertButtons(_ window: NSWindow) -> [NSButton] {
        let all = buttons(in: window.contentView)
        return alertTitles.compactMap { title in all.first { $0.title == title } }
    }

    private static func press(_ index: Int) {
        guard let question else { return print("press: no alert") }
        if let panel = question as? NSSavePanel {
            // Setting the panel's folder once it's showing does nothing, and it opens in the
            // last one used, so the save itself is sent to $TMPDIR.
            CompareWindowController.debugSaveDirectory = FileManager.default.temporaryDirectory
            print("press: saving", panel.nameFieldStringValue, "to $TMPDIR")
            // The panel's own Save button is in another process.
            panel.sheetParent?.endSheet(panel, returnCode: .OK)
            return
        }
        let buttons = alertButtons(question)
        guard buttons.indices.contains(index) else { return print("press: no button \(index + 1)") }
        print("press:", buttons[index].title)
        RunLoop.main.perform(inModes: [.common]) { buttons[index].performClick(nil) }
    }

    private static func printClosing() {
        let windows = NSApp.windows.filter { $0.isVisible && $0.windowController is CompareWindowController }
        print("  windows:", windows.map { "\($0.title)\($0.isDocumentEdited ? " (edited)" : "")" })
        guard let question else { return print("  no alert") }
        guard !(question is NSSavePanel) else { return print("  save panel") }
        func texts(_ view: NSView) -> [String] {
            ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts)
        }
        print("  alert:", question.contentView.map(texts) ?? [], alertButtons(question).map(\.title))
    }

    /// In the change navigated to (or the first), characters from the first row to two
    /// rows on in the left pane, and the whole change in the right one.
    private static func select(_ controller: CompareWindowController) {
        let p = controller.presentation
        guard let hunk = p.currentHunk ?? (p.result.hunks.isEmpty ? nil : 0),
              let right = p.right else { return }
        let rows = p.result.hunks[hunk].rows
        let panes = controller.debugPanes
        panes[0].selection = TextSelection(anchor: .init(row: rows.lowerBound, offset: 3),
                                           head: .init(row: rows.lowerBound + 2, offset: 9))
        panes[1].selection = TextSelection(rows: rows.lowerBound, to: rows.upperBound - 1, in: p.result,
                                           on: \.right, lines: right.lines)
    }

    private static func selectFiller(_ controller: CompareWindowController) {
        let p = controller.presentation
        guard let left = p.left, let first = p.result.rows.firstIndex(where: { $0.left < 0 }) else { return }
        let last = p.result.rows[first...].firstIndex { $0.left >= 0 } ?? p.result.rows.count
        controller.debugPanes[0].selection = TextSelection(rows: first, to: last - 1, in: p.result,
                                                           on: \.left, lines: left.lines)
    }

    private static func loadBinary(_ controller: CompareWindowController) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Juxta loadBinary.bin")
        try? Data([0x61, 0, 0, 0, 0x62]).write(to: url)
        controller.load(url, into: .right)
    }

    private static func saveReopen(_ controller: CompareWindowController) {
        let p = controller.presentation
        guard let left = p.left, let right = p.right else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Juxta saveReopen.juxta")
        let note = ProcessInfo.processInfo.environment["JUXTA_NOTE"] ?? "Saved by saveReopen"
        controller.write(to: url, leftName: left.name, rightName: right.name, note: note) { error in
            if let error {
                print("saveReopen failed:", error.localizedDescription)
                return
            }
            print("saveReopen wrote", url.path)
            print("recent:", NSDocumentController.shared.recentDocumentURLs.map(\.lastPathComponent))
            (NSApp.delegate as? AppDelegate)?.openFiles([url])
            controller.close()
        }
    }

    private static func reopenPaste(_ controller: CompareWindowController) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Juxta saveReopen.juxta")
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        (NSApp.delegate as? AppDelegate)?.openFiles([url])
        guard let opened = NSApp.windows.first(where: { !before.contains(ObjectIdentifier($0)) })?.windowController
                as? CompareWindowController else { return }
        opened.paste("Pasted by reopenPaste\n", into: .left)
        print("reopenPaste free sides:", opened.freeSides)
        controller.close()
    }

    private static let mouseActions: Set = ["drag", "word", "worddrag", "line", "shift", "gutter"]

    /// Clicks and drags in the change navigated to (or the first), through the panes'
    /// own mouse handling, to check what hit testing selects. On the left: `drag` from
    /// column 3 of the first row to column 9 two rows on (what `select` selects),
    /// `word` double-clicks column 14, `worddrag` drags from there onto the next row,
    /// `line` triple-clicks the first row, and `shift` shift-clicks column 5 of the next
    /// row after any of those. `gutter` double-clicks the right pane's gutter.
    private static func mouse(_ action: String, _ controller: CompareWindowController) {
        let p = controller.presentation
        guard let hunk = p.currentHunk ?? (p.result.hunks.isEmpty ? nil : 0) else { return }
        let row = p.result.hunks[hunk].rows.lowerBound
        let panes = controller.debugPanes
        // A third of the way into the column, so rounding to the nearer edge picks its start.
        func point(_ row: Int, _ column: Int) -> NSPoint {
            NSPoint(x: p.textInset + (CGFloat(column) + 0.3) * p.charWidth, y: (CGFloat(row) + 0.5) * p.lineHeight)
        }
        func event(_ type: NSEvent.EventType, _ point: NSPoint, in view: NSView, clicks: Int = 1,
                   shift: Bool = false) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: shift ? .shift : [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                               context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        let left = panes[0]
        switch action {
        case "drag":
            left.mouseDown(with: event(.leftMouseDown, point(row, 3), in: left))
            left.mouseDragged(with: event(.leftMouseDragged, point(row + 1, 6), in: left))
            left.mouseDragged(with: event(.leftMouseDragged, point(row + 2, 9), in: left))
        case "word", "worddrag":
            left.mouseDown(with: event(.leftMouseDown, point(row, 14), in: left))
            left.mouseDown(with: event(.leftMouseDown, point(row, 14), in: left, clicks: 2))
            if action == "worddrag" { left.mouseDragged(with: event(.leftMouseDragged, point(row + 1, 2), in: left)) }
        case "line":
            for clicks in 1...3 { left.mouseDown(with: event(.leftMouseDown, point(row, 4), in: left, clicks: clicks)) }
        case "shift":
            left.mouseDown(with: event(.leftMouseDown, point(row + 1, 5), in: left, shift: true))
        default:
            // The gutter isn't in the pane's scroll view, but it sends the pane's own
            // coordinates, and only the row matters.
            let right = panes[1]
            right.gutterMouseDown(with: event(.leftMouseDown, point(row, -3), in: right))
            right.gutterMouseDown(with: event(.leftMouseDown, point(row, -3), in: right, clicks: 2))
        }
    }

    /// Labels of the panes' visible rows and the change map, as VoiceOver gets them.
    private static func dumpAccessibility(_ window: NSWindow) {
        guard dumpsAccessibility, let content = window.contentView else { return }
        func walk(_ view: NSView) {
            if view.isAccessibilityElement() {
                if let pane = view as? DiffPaneView {
                    let rows = pane.accessibilityChildren() ?? []
                    print("ax \(pane.accessibilityRole()!.rawValue) \"\(pane.accessibilityLabel() ?? "")\" \(rows.count) rows")
                    for case let row as NSAccessibilityElement in rows.prefix(14) {
                        print("  \(row.accessibilityRole()!.rawValue) \(row.accessibilityFrame()) \(row.accessibilityLabel() ?? "")")
                    }
                } else if view is ChangeMapView {
                    print("ax \(view.accessibilityRole()!.rawValue) \"\(view.accessibilityLabel() ?? "")\"",
                          "value: \(view.accessibilityValueDescription() ?? "")")
                }
            }
            view.subviews.forEach(walk)
        }
        walk(content)
    }

    private static func dump(_ view: NSView, _ depth: Int) {
        guard depth < 5 else { return }
        print(String(repeating: "  ", count: depth), type(of: view), view.frame, view.isHidden ? "hidden" : "")
        view.subviews.forEach { dump($0, depth + 1) }
    }

    private static func captureView(_ view: NSView, _ path: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.visibleRect) else { return }
        view.cacheDisplay(in: view.visibleRect, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// Renders the composited layer tree (what is actually on screen), not the views'
    /// draw methods in isolation — the latter hides views painting over each other.
    private static func capture(_ window: NSWindow, _ path: String) {
        guard let view = window.contentView, let layer = view.layer else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush()
        let scale = window.backingScaleFactor
        guard let ctx = CGContext(
            data: nil, width: Int(view.bounds.width * scale), height: Int(view.bounds.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        layer.render(in: ctx)
        guard let image = ctx.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
        dumpAccessibility(window)
    }
}
#endif
