import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Compiled with the production views and model, without AppDelegate or
// Inbox's screenshot-settings code. All files and preferences are isolated;
// copying uses a private pasteboard. Nothing watches the user's screenshots.
enum Inbox {
    static var folder: URL!
    static var privateFolder: URL { folder }
    static func isTemporaryFile(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/")
    }
}

struct CheckFailed: Error { let message: String }

@MainActor final class SelectionChecks {
    let root: URL
    let pasteboard = NSPasteboard.withUniqueName()
    var passed = 0
    var window: NSWindow!

    init(root: URL) { self.root = root }

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    func pump(_ seconds: TimeInterval = 0.1) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func png(_ name: String, in folder: URL? = nil, red: CGFloat = 0.3) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: 240, height: 140, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 140))
        let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write fixture") }
        return url
    }

    func line() -> Line {
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        try! FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 100
        line.revealed = true
        return line
    }

    func show(_ line: Line) {
        window?.orderOut(nil)
        window = NSWindow(contentRect: NSRect(x: 80, y: 200, width: 1100, height: 250),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Tendedero selection checks — synthetic images"
        window.contentView = NSHostingView(rootView: LineView(line: line))
        window.orderFront(nil)
        pump(0.7)
    }

    func grab(_ url: URL) throws -> GrabView {
        func all(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(all)
        }
        guard let view = all(window.contentView!).first(where: { $0.url == url }) else {
            throw CheckFailed(message: "No native card for \(url.lastPathComponent)")
        }
        return view
    }

    func click(_ view: GrabView, shift: Bool = false, count: Int = 1) {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: shift ? [.shift] : [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                                          context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    func fire(_ title: String, in menu: NSMenu) throws {
        guard let item = menu.items.first(where: { $0.title == title }), item.isEnabled, let action = item.action else {
            throw CheckFailed(message: "Missing enabled menu action: \(title)")
        }
        NSApp.sendAction(action, to: item.target, from: item)
        pump()
    }

    var copiedURLs: [URL] {
        (pasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }
    }

    func run() throws {
        Inbox.folder = root.appendingPathComponent("inbox", isDirectory: true)
        try checkWindowReattachment()
        let a = try png("A.png"), b = try png("B.png", red: 0.7), c = try png("C.png", red: 0.9)
        let line = line()
        let aID = line.hang(a, quietly: true)!, bID = line.hang(b, quietly: true)!, cID = line.hang(c, quietly: true)!
        show(line)
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
        let before = pasteboard.changeCount
        click(try grab(c), shift: true)
        click(try grab(a), shift: true)
        pump(0.65)
        try check(line.selectedItems.map(\.id) == [aID, cID], "Shift toggles individual photos in line order and survives release")
        try check(pasteboard.changeCount == before, "Shift selection does not copy or open a long-press editor")
        click(try grab(c), shift: true)
        try check(line.selectedIDs == [aID], "Shift-clicking a selected photo removes it")
        click(try grab(c), shift: true)

        let menu = try grab(a).menuProvider()
        let titles = menu.items.map(\.title)
        // b is not selected: its own menu, which takes everything down too.
        let single = try grab(b).menuProvider().items.map(\.title)
        try check(single.contains("Take everything down"), "A single photo's menu takes everything down")
        try check(titles.contains("2 selected"), "Selection menu states how many photos it affects")
        try check(["Copy", "Open", "Show in Finder", "Share…", "Pin", "Save to Desktop (inbox or Desktop only)", "Take down"].allSatisfy(titles.contains),
                  "Selection menu exposes the requested batch actions")
        try check(["Quick Look", "Hold", "Markup", "Move to Trash", "Take down everything to the left", "Take everything down"].allSatisfy { !titles.contains($0) },
                  "Single-photo editors and unrelated removal actions are absent from the selection menu")
        try check(menu.items.first { $0.title == "Save to Desktop (inbox or Desktop only)" }?.isEnabled == false, "External originals cannot be moved by Save to Desktop")
        line.clearSelection()
        line.toggleSelection(bID)
        try fire("Copy", in: menu)
        try check(copiedURLs == [a, c], "An open menu acts on its captured selection, not later changes")
        try check(pasteboard.pasteboardItems?.allSatisfy { $0.data(forType: .png) != nil } == true,
                  "Every copied photo has both PNG and file representations")
        try check(line.copiedIDs == [aID, cID], "Copy feedback covers every copied photo")
        pump(1.3)
        try check(line.copiedIDs.isEmpty, "Batch copy feedback expires")

        line.clearSelection()
        click(try grab(a))
        click(try grab(c), shift: true)
        let pending = pasteboard.changeCount
        pump(0.65)
        try check(pasteboard.changeCount == pending, "Starting selection cancels a pending copy on another card")
        click(try grab(b))
        pump(0.65)
        try check(line.selectedIDs.isEmpty && copiedURLs == [b], "An ordinary click clears selection and still copies one photo")

        let gestures = GrabView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        var singles = 0, doubles = 0, holds = 0, toggles = 0
        gestures.onClick = { singles += 1 }
        gestures.onDoubleClick = { doubles += 1 }
        gestures.onLongPress = { holds += 1 }
        gestures.onSelect = { toggles += 1 }
        click(gestures, shift: true)
        click(gestures, shift: true, count: 2)
        pump(0.65)
        try check(toggles == 2 && singles == 0 && doubles == 0 && holds == 0, "Rapid Shift clicks never copy, open or mark up")
        click(gestures)
        click(gestures, count: 2)
        pump(0.65)
        try check(doubles == 1 && singles == 0, "Ordinary double-click still opens once without copying")

        line.toggleSelection(cID)
        line.toggleSelection(aID)
        try fire("Pin", in: try grab(a).menuProvider())
        try check(line.items.filter { !$0.falling }.map(\.id) == [aID, cID, bID], "Batch pin keeps the selected photos' relative order")
        try check(!line.canDiscard([aID, cID]), "Pinned screenshots are protected from batch discard")
        let pinnedMenu = try grab(a).menuProvider()
        try check(pinnedMenu.items.first { $0.title == "Take down" }?.isEnabled == false, "Pinned selection disables Take down")
        try fire("Unpin", in: pinnedMenu)
        try check(line.items.map(\.id) == [aID, cID, bID] && line.keptCount == 0, "Batch unpin preserves relative order")
        let d = try png("D.png")
        let savedMenu = try grab(a).menuProvider()
        let dID = line.hang(d, quietly: true)!
        try fire("Take down", in: savedMenu)
        try check(line.items.filter { !$0.falling }.map(\.id) == [bID, dID], "Batch removal does not include new arrivals")
        try check(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: c.path), "Taking down external photos preserves both originals")
        try check(line.selectedIDs.isEmpty, "Removed photos leave the selection immediately")
        line.putBack()
        try check(line.items.filter { !$0.falling }.map(\.url) == [a, c, b, d], "One undo restores the whole batch in its original order")
        try check(line.canPutBack, "Undoing removal leaves the earlier pin actions available")

        let restored = Line(pasteboard: pasteboard)
        try check(restored.selectedIDs.isEmpty && restored.items.map(\.url) == [a, c, b, d], "Order persists but transient selection does not")
        line.putBack()
        try check(line.items.filter(\.kept).map(\.url) == [a, c], "One undo restores the whole batch's pinned state")
        line.putBack()
        try check(line.keptCount == 0 && line.items.filter { !$0.falling }.map(\.url) == [a, b, c, d],
                  "Undoing batch pin restores positions after a later discard and undo")
        try check(!line.canPutBack, "Each batch uses one undo step")
        line.clearSelection()
        line.toggleSelection(bID)
        _ = try grab(d).menuProvider()
        try check(line.selectedIDs.isEmpty, "Right-clicking an unselected photo returns to its single-photo menu")
        line.toggleSelection(bID)
        line.setHeld(bID, true)
        line.toggleSelection(bID)
        try check(line.selectedIDs.isEmpty, "Held photos cannot remain selected or be selected through their faded trace")
        line.copy(bID)
        try check(copiedURLs == [b], "Copy from a held photo still works")

        let trashLine = self.line()
        defer { if trashLine.canPutBack { trashLine.putBack() } }
        let i1 = try png("Inbox 1.png", in: Inbox.folder), i2 = try png("Inbox 2.png", in: Inbox.folder)
        let ids = [trashLine.hang(i1, quietly: true)!, trashLine.hang(i2, quietly: true)!, trashLine.hang(a, quietly: true)!]
        ids.forEach(trashLine.toggleSelection)
        trashLine.copy(ids)
        let originalData = [try Data(contentsOf: i1), try Data(contentsOf: i2)]
        var undoActions = 0
        trashLine.onUndoableAction = { undoActions += 1 }
        trashLine.discard(ids)
        try check(undoActions == 1, "A batch acquires the undo interaction once, not again for each file")
        try check(!FileManager.default.fileExists(atPath: i1.path) && !FileManager.default.fileExists(atPath: i2.path)
                  && FileManager.default.fileExists(atPath: a.path), "Mixed removal trashes inbox copies and preserves external originals")
        try check(copiedURLs.count == 3 && copiedURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
                  "Moving copied photos to Trash keeps every clipboard file URL valid")
        trashLine.putBack()
        try check(try Data(contentsOf: i1) == originalData[0] && Data(contentsOf: i2) == originalData[1], "Undo restores both trashed files byte for byte")
        try check(copiedURLs == [i1, i2, a] && trashLine.items.filter { !$0.falling }.map(\.url) == [i1, i2, a], "Undo restores batch clipboard URLs and order")

        let saveLine = self.line()
        let s1 = try png("Save 1.png", in: Inbox.folder), s2 = try png("Save 2.png", in: Inbox.folder)
        let s1ID = saveLine.hang(s1, quietly: true)!, s2ID = saveLine.hang(s2, quietly: true)!
        _ = saveLine.hang(a, quietly: true)
        saveLine.pin(s1ID)
        let savedBytes = [try Data(contentsOf: s1), try Data(contentsOf: s2)]
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        let saved1 = desktop.appendingPathComponent(s1.lastPathComponent)
        let saved2 = desktop.appendingPathComponent(s2.lastPathComponent)
        // An unrelated namesake on the Desktop must never be overwritten.
        let unrelated = Data("already on Desktop".utf8)
        try unrelated.write(to: saved1)
        let renamed1 = desktop.appendingPathComponent("Save 1 2.png")
        saveLine.copy([s1ID, s2ID])
        saveLine.saveToDesktop([s1ID, s2ID])
        try check(saveLine.liveCount == 1 && copiedURLs == [renamed1, saved2], "Batch save records the actual destinations and updates clipboard URLs")
        try check(try Data(contentsOf: saved1) == unrelated, "Saving never overwrites an existing Desktop file")
        // Simulate the Desktop watcher noticing the moved screenshot.
        _ = saveLine.hang(renamed1, quietly: true)
        saveLine.putBack()
        try check(try Data(contentsOf: s1) == savedBytes[0] && Data(contentsOf: s2) == savedBytes[1],
                  "One undo moves both saved files back byte for byte")
        try check(saveLine.items.filter { !$0.falling }.map(\.url) == [s1, s2, a] && saveLine.keptCount == 1,
                  "Undoing save restores pin state and order without a duplicate Desktop card")
        try check(copiedURLs == [s1, s2] && !FileManager.default.fileExists(atPath: renamed1.path)
                  && !FileManager.default.fileExists(atPath: saved2.path), "Undoing save removes only the moved copies and repairs clipboard URLs")
        saveLine.putBack()
        try check(!saveLine.canPutBack && saveLine.keptCount == 0, "Undo history continues to the pin action before saving")

        let singleID = saveLine.items.first { $0.url == s2 && !$0.falling }!.id
        saveLine.pin(singleID)
        saveLine.saveToDesktop(singleID)
        let replacement = try png("Save 2.png", in: Inbox.folder, red: 0.1)
        let replacementBytes = try Data(contentsOf: replacement)
        saveLine.putBack()
        let restored2 = Inbox.folder.appendingPathComponent("Save 2 2.png")
        try check(try Data(contentsOf: replacement) == replacementBytes && Data(contentsOf: restored2) == savedBytes[1],
                  "Undoing a single save preserves a newer file at the original path")
        try check(saveLine.canPutBack && saveLine.liveCount == 3, "Single save also creates exactly one undo step")
        saveLine.putBack()
        try check(!saveLine.canPutBack && saveLine.keptCount == 0,
                  "Earlier pin undo follows a restored file's new name without touching its namesake")

        let noChange = self.line()
        let noChangeID = noChange.hang(a, quietly: true)!
        noChange.unpin([noChangeID])
        noChange.saveToDesktop([noChangeID])
        try check(!noChange.canPutBack, "Disabled and no-op batch actions do not create undo records")

        let mixed = self.line()
        let m1 = try png("Mixed inbox 1.png", in: Inbox.folder)
        let m2 = try png("Mixed inbox 2.png", in: Inbox.folder)
        let alreadySaved = try png("Already on Desktop.png", in: desktop)
        let mixedURLs = [m1, alreadySaved, m2, b]
        let mixedBytes = try mixedURLs.map { try Data(contentsOf: $0) }
        let mixedIDs = mixedURLs.map { mixed.hang($0, quietly: true)! }
        mixedIDs.forEach(mixed.toggleSelection)
        show(mixed)
        let mixedMenu = try grab(m1).menuProvider()
        try check(mixedMenu.items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "Desktop and external photos do not disable saving selected inbox photos")
        mixed.copy(mixedIDs)
        try fire("Save to Desktop", in: mixedMenu)
        let moved1 = desktop.appendingPathComponent(m1.lastPathComponent)
        let moved2 = desktop.appendingPathComponent(m2.lastPathComponent)
        let desktopCopy = desktop.appendingPathComponent("Already on Desktop 2.png")
        try check(mixed.items.filter { !$0.falling }.map(\.url) == [b]
                  && copiedURLs == [moved1, alreadySaved, moved2, b],
                  "Mixed save moves inbox files, copies Desktop files, and keeps clipboard URLs on the Desktop originals")
        try check(try Data(contentsOf: alreadySaved) == mixedBytes[1] && Data(contentsOf: b) == mixedBytes[3]
                  && Data(contentsOf: desktopCopy) == mixedBytes[1],
                  "Mixed save creates a numbered Desktop copy without changing either external original")
        mixed.putBack()
        try check(try mixedURLs.map { try Data(contentsOf: $0) } == mixedBytes
                  && mixed.items.filter { !$0.falling }.map(\.url) == mixedURLs && !mixed.canPutBack
                  && !FileManager.default.fileExists(atPath: desktopCopy.path),
                  "One undo restores the moved files and order, removes the new copy, and preserves the Desktop original")
        mixed.clearSelection()
        show(mixed)
        let savedID = mixed.items.first { $0.url == alreadySaved && !$0.falling }!.id
        mixed.toggleSelection(savedID)
        mixed.toggleSelection(mixedIDs[3])
        let savedOnlyMenu = try grab(alreadySaved).menuProvider()
        try fire("Save to Desktop", in: savedOnlyMenu)
        try check(mixed.canPutBack && copiedURLs == mixedURLs
                  && FileManager.default.fileExists(atPath: desktopCopy.path),
                  "A selection containing Desktop files can save again even without any inbox files")
        mixed.putBack()
        mixed.clearSelection()
        // A fresh host avoids outgoing cards left by the synchronous runner.
        show(mixed)
        try check(try grab(alreadySaved).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "A single Desktop photo offers an enabled Save to Desktop action")
        try check(try grab(b).menuProvider().items.first { $0.title == "Save to Desktop (inbox or Desktop only)" }?.isEnabled == false,
                  "A photo outside the inbox and Desktop keeps its original location rule")
        try check(try grab(m1).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "A single inbox photo still offers Save to Desktop")
        mixed.toggleSelection(mixed.items.first { $0.url == alreadySaved && !$0.falling }!.id)
        try check(try grab(alreadySaved).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "Single-photo and selection menus both allow another Desktop copy")
        mixed.clearSelection()
        let heldInboxID = mixed.items.first { $0.url == m1 && !$0.falling }!.id
        mixed.setHeld(heldInboxID, true)
        show(mixed)
        try fire("Save to Desktop", in: try grab(m1).menuProvider())
        try check(FileManager.default.fileExists(atPath: moved1.path) && !FileManager.default.fileExists(atPath: m1.path),
                  "The existing single-photo save still works for an inbox photo held in hand")
        mixed.putBack()

        let handLine = self.line()
        _ = handLine.hangKept(a)
        let hand = handLine.items[0].id
        handLine.toggleSelection(hand)
        handLine.unpin([hand])
        try check(handLine.items[0].kept, "Photos hung by hand remain pinned when unpinning a batch")
        handLine.discard([hand])
        try check(FileManager.default.fileExists(atPath: a.path) && handLine.liveCount == 0, "Taking down a manually hung photo preserves its file")
        handLine.putBack()

        let eviction = self.line()
        eviction.maxItems = 2
        let oldest = eviction.hang(a, quietly: true)!
        _ = eviction.hang(b, quietly: true)
        eviction.toggleSelection(oldest)
        _ = eviction.hang(c, quietly: true)
        try check(eviction.selectedIDs.isEmpty && FileManager.default.fileExists(atPath: a.path), "Capacity eviction clears stale selection without deleting an external file")

        // Keep on line reads what earlier versions saved the same way: 0 is as
        // many as fit, and 25, 50 and 100 stay themselves. Any number up to
        // 100 is a choice now; anything else falls back to as many as fit.
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "keepOnLine")
        var readings: [Int?] = []
        for stored in [0, 25, 50, 100, 1, 37, 101, -3] {
            defaults.set(stored, forKey: "keepOnLine")
            readings.append(Line.keepOnLine)
        }
        defaults.set(saved, forKey: "keepOnLine")
        try check(readings == [nil, 25, 50, 100, 1, 37, nil, nil], "Keep on line reads earlier settings unchanged and any number from 1 to 100")

        // A full line lets its oldest screenshot go, but out of the box the
        // file stays in Tendedero's folder.
        let overflow = self.line()
        overflow.maxItems = 2
        let first = try png("Overflow 1.png", in: Inbox.folder)
        let firstID = overflow.hang(first, quietly: true)!
        _ = overflow.hang(try png("Overflow 2.png", in: Inbox.folder), quietly: true)
        _ = overflow.hang(try png("Overflow 3.png", in: Inbox.folder), quietly: true)
        try check(!overflow.items.contains { $0.id == firstID && !$0.falling } && FileManager.default.fileExists(atPath: first.path),
                  "A full line keeps the file of the screenshot it lets go")

        // A screenshot stays in the folder macOS saved it to, whichever way
        // it leaves the line.
        let downloads = root.appendingPathComponent("downloads", isDirectory: true)
        let mine = self.line()
        mine.maxItems = 2
        let c1 = try png("Shot 1.png", in: downloads), c2 = try png("Shot 2.png", in: downloads)
        let c3 = try png("Shot 3.png", in: downloads)
        let c1ID = mine.hang(c1, quietly: true)!, c2ID = mine.hang(c2, quietly: true)!
        try check(mine.corner(of: c1ID) == .hide, "The cross only takes a screenshot off the line")
        mine.discard(c2ID)
        try check(mine.liveCount == 1 && FileManager.default.fileExists(atPath: c2.path), "Taking a screenshot down leaves its file")
        mine.putBack()
        try check(mine.liveCount == 2, "Put back hangs it again")
        _ = mine.hang(c3, quietly: true)
        try check(!mine.items.contains { $0.id == c1ID && !$0.falling } && FileManager.default.fileExists(atPath: c1.path),
                  "A full line keeps the file of a screenshot it lets go")

        // A copied image is private: off a full line, it goes to the Trash.
        let copies = self.line()
        copies.maxItems = 1
        let copied = try png("Clipboard 2026-12-08 at 00.00.00.png", in: Inbox.folder)
        _ = copies.hang(copied, quietly: true)
        _ = copies.hang(try png("Overflow 4.png", in: Inbox.folder), quietly: true)
        try check(!FileManager.default.fileExists(atPath: copied.path), "A full line sends a copied image it lets go to the Trash")

        // As many pinned as the line keeps: what comes next still hangs.
        let pinnedFull = self.line()
        pinnedFull.maxItems = 1
        let pinnedID = pinnedFull.hang(try png("Pinned 1.png"), quietly: true)!
        pinnedFull.pin(pinnedID, quietly: true)
        let newID = pinnedFull.hang(try png("New on a pinned line.png"), quietly: true)!
        try check(pinnedFull.items.contains { $0.id == newID && !$0.falling },
                  "A photo that just came never falls off a line full of pinned ones")
        try check(pinnedFull.hangKept(try png("Hung by hand.png")) && pinnedFull.items.filter { !$0.falling && $0.byHand }.count == 1,
                  "Hang on Tendedero pins a photo even on a full line")
        try checkKeyboard()
        try checkHandingOver()
        try checkLastCopy()
        try checkFit()
        try checkPasteKeys()
        try checkHEICCopies()
        try checkDesktopCopies()
        try checkEditedElsewhere()
    }

    /// Preview saves over a file by writing a new one and renaming it into
    /// place. The card on the line has to show the new picture.
    func checkEditedElsewhere() throws {
        let fm = FileManager.default
        let original = try png("Edited.png")
        let line = self.line()
        let id = line.hang(original, quietly: true)!
        let before = line.items.first { $0.id == id }!.thumb
        line.refreshEdited(); pump(0.4)
        try check(line.items.first { $0.id == id }!.thumb === before, "An untouched photo keeps its card")
        let context = CGContext(data: nil, width: 140, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 140, height: 240))
        let temporary = root.appendingPathComponent(".Edited.png.sb-temp")
        let output = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write fixture") }
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: temporary.path)
        _ = try fm.replaceItemAt(original, withItemAt: temporary)
        line.refreshEdited(); pump(0.4)
        let after = line.items.first { $0.id == id }!.thumb
        try check(after !== before && after.size.height > after.size.width, "A photo saved over in another app shows the new picture")
        line.refreshEdited(); pump(0.4)
        try check(line.items.first { $0.id == id }!.thumb === after, "A photo is read again only once per edit")
    }

    func checkDesktopCopies() throws {
        let fm = FileManager.default
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        let original = try png("Repeat.png", in: desktop)
        let namesake = try png("Repeat 2.png", in: desktop, red: 0.9)
        let bytes = try Data(contentsOf: original)
        let namesakeBytes = try Data(contentsOf: namesake)
        let copy = desktop.appendingPathComponent("Repeat 3.png")
        let nextCopy = desktop.appendingPathComponent("Repeat 4.png")
        let line = self.line()
        let id = line.hang(original, quietly: true)!
        line.pin(id)
        line.copy(id)
        show(line)
        try fire("Save to Desktop", in: try grab(original).menuProvider())
        try check(try Data(contentsOf: copy) == bytes && Data(contentsOf: original) == bytes
                  && Data(contentsOf: namesake) == namesakeBytes,
                  "Single save creates the next available numbered copy without overwriting Desktop originals")
        try check(line.liveCount == 0 && line.isDesktopSave(copy) && copiedURLs == [original],
                  "A copied Desktop photo leaves the line, suppresses re-hang, and keeps the original clipboard URL")
        // A user may hang the copy by hand before undoing its creation.
        let copyID = line.hang(copy, quietly: true)!
        line.copy(copyID)
        line.putBack()
        try check(!fm.fileExists(atPath: copy.path) && line.liveCount == 1 && line.keptCount == 1
                  && line.items.first(where: { !$0.falling })?.url == original,
                  "Undo removes only the new copy and its card, restoring the original photo and pin state")
        try check(try copiedURLs.count == 1 && copiedURLs[0] != original && Data(contentsOf: copiedURLs[0]) == bytes,
                  "An undone copy remains recoverable in Trash and its copied file URL stays valid")
        line.putBack()
        try check(!line.canPutBack && line.keptCount == 0, "Undo continues to an earlier pin after undoing a Desktop copy")

        let firstID = line.items.first { !$0.falling }!.id
        line.saveToDesktop(firstID)
        let secondID = line.hang(original, quietly: true)!
        line.saveToDesktop(secondID)
        try check(try Data(contentsOf: copy) == bytes && Data(contentsOf: nextCopy) == bytes,
                  "Saving the same Desktop original again allocates another free numbered filename")
        line.putBack()
        try check(fm.fileExists(atPath: copy.path) && !fm.fileExists(atPath: nextCopy.path),
                  "One undo removes only the most recent copy")
        line.putBack()
        try check(!fm.fileExists(atPath: copy.path) && line.liveCount == 1 && !line.canPutBack,
                  "A second undo removes the earlier copy without duplicating an original already back on the line")

        line.saveToDesktop(line.items.first { !$0.falling }!.id)
        let parked = root.appendingPathComponent("Moved Desktop copy.png")
        try fm.moveItem(at: copy, to: parked)
        let replacement = try png(copy.lastPathComponent, in: desktop, red: 0.1)
        let replacementBytes = try Data(contentsOf: replacement)
        _ = line.hang(replacement, quietly: true)
        line.putBack()
        try check(try Data(contentsOf: replacement) == replacementBytes && Data(contentsOf: parked) == bytes
                  && Data(contentsOf: original) == bytes && line.liveCount == 2,
                  "Undo preserves a different file now using the copy's name and the copy moved elsewhere")

        line.saveToDesktop(line.items.first { $0.url == original && !$0.falling }!.id)
        let changedOriginal = try png(original.lastPathComponent, in: desktop, red: 0.6)
        let changedBytes = try Data(contentsOf: changedOriginal)
        line.putBack()
        try check(try Data(contentsOf: original) == changedBytes && !fm.fileExists(atPath: nextCopy.path)
                  && Data(contentsOf: replacement) == replacementBytes,
                  "Undo never overwrites later edits to the Desktop original or touches a namesake")
    }

    /// Exercise real directory events, delayed file checks, and overlapping
    /// watchers. The earlier menu-only checks could not catch a saved image
    /// being picked up again by the Desktop safety watcher.
    func checkDesktopWatchers() async throws {
        // Folder listings can use /private/var where the test root uses
        // /var. Compare standardized URLs, as the production gate does.
        func canonical(_ url: URL) -> URL { url.standardizedFileURL }
        let fm = FileManager.default
        let desktop = root.appendingPathComponent("watched-desktop", isDirectory: true)
        try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
        UserDefaults.standard.removeObject(forKey: "pegged")
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 100
        let first = try png("Watched 1.png", in: Inbox.folder)
        let second = try png("Watched 2.png", in: Inbox.folder)
        let bytes = try [first, second].map { try Data(contentsOf: $0) }
        let ids = [line.hang(first, quietly: true)!, line.hang(second, quietly: true)!]
        var reports: [URL] = []
        var changes = 0
        let watchers = (0..<2).map { _ in
            ScreenshotWatcher(folder: desktop, anyImage: true, onNew: { url in
                reports.append(url)
                // The same gate used by AppDelegate.hangCapture, before
                // either hanging the photo or starting its flight.
                guard !line.isDesktopSave(url) else { return }
                _ = line.hang(url, quietly: true)
            }, onChange: { changes += 1; line.prune() })
        }
        defer { watchers.forEach { $0.stop() } }
        watchers.forEach { $0.start() }
        try await Task.sleep(nanoseconds: 800_000_000)
        line.saveToDesktop(ids)
        let targets = [first, second].map { desktop.appendingPathComponent($0.lastPathComponent) }
        let deadline = Date().addingTimeInterval(5)
        while reports.count < 4 && Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(targets.allSatisfy { target in reports.filter { canonical($0) == canonical(target) }.count >= 2 },
                  "Both live folder watchers observe both exported screenshots")
        try check(line.liveCount == 0 && targets.allSatisfy(line.isDesktopSave),
                  "Saved screenshots stay off the line after asynchronous and overlapping watcher callbacks")
        try check(try targets.map { try Data(contentsOf: $0) } == bytes,
                  "Suppressing re-hang preserves both saved files byte for byte")

        let newCapture = try png("New capture.png", in: desktop)
        let newDeadline = Date().addingTimeInterval(5)
        while line.liveCount == 0 && Date() < newDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(line.items.filter { !$0.falling }.map { canonical($0.url) } == [canonical(newCapture)],
                  "A genuine new image is still picked up exactly once by overlapping watchers")
        line.putBack()
        try await Task.sleep(nanoseconds: 800_000_000)
        try check(try [first, second].map { try Data(contentsOf: $0) } == bytes,
                  "Undo after watcher callbacks restores the exported files byte for byte")
        try check(line.items.filter { !$0.falling }.map { canonical($0.url) } == [first, second, newCapture].map(canonical)
                  && targets.allSatisfy { !line.isDesktopSave($0) },
                  "Undo clears export suppression and restores the original order beside new arrivals")

        let firstID = line.items.first { canonical($0.url) == canonical(first) && !$0.falling }!.id
        line.saveToDesktop(firstID)
        try await Task.sleep(nanoseconds: 800_000_000)
        let changeCount = changes
        let parked = root.appendingPathComponent("Previously exported.png")
        try fm.moveItem(at: targets[0], to: parked)
        let removedDeadline = Date().addingTimeInterval(5)
        while changes == changeCount && Date() < removedDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
        let replacement = try png(first.lastPathComponent, in: desktop, red: 0.9)
        let replacedDeadline = Date().addingTimeInterval(5)
        while !line.items.contains(where: { canonical($0.url) == canonical(replacement) && !$0.falling }) && Date() < replacedDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(line.items.contains { canonical($0.url) == canonical(replacement) && !$0.falling } && !line.isDesktopSave(replacement),
                  "A different file reusing an exported filename is accepted as a new image")
        try check(try Data(contentsOf: parked) == bytes[0],
                  "A later namesake never changes the earlier exported file")

        let secondID = line.items.first { canonical($0.url) == canonical(second) && !$0.falling }!.id
        line.saveToDesktop(secondID)
        let newID = line.items.first { canonical($0.url) == canonical(newCapture) && !$0.falling }!.id
        for _ in 0..<11 { line.pin(newID); line.unpin(newID) }
        try await Task.sleep(nanoseconds: 800_000_000)
        try check(line.isDesktopSave(targets[1]) && !line.items.contains { canonical($0.url) == canonical(targets[1]) && !$0.falling },
                  "Saved files remain suppressed after their bounded undo history expires")

        let originalBytes = try Data(contentsOf: newCapture)
        let desktopCopy = desktop.appendingPathComponent("New capture 2.png")
        line.saveToDesktop(newID)
        let copiedDeadline = Date().addingTimeInterval(5)
        while reports.filter({ canonical($0) == canonical(desktopCopy) }).count < 2 && Date() < copiedDeadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try check(reports.filter { canonical($0) == canonical(desktopCopy) }.count >= 2
                  && !line.items.contains { canonical($0.url) == canonical(desktopCopy) && !$0.falling }
                  && line.isDesktopSave(desktopCopy),
                  "Both watchers observe a numbered Desktop copy without hanging it again")
        line.putBack()
        try await Task.sleep(nanoseconds: 600_000_000)
        try check(try Data(contentsOf: newCapture) == originalBytes && !fm.fileExists(atPath: desktopCopy.path)
                  && line.items.filter { canonical($0.url) == canonical(newCapture) && !$0.falling }.count == 1,
                  "Undo after copy watcher callbacks preserves the original and restores exactly one card")
    }

    /// Arrows from the newest through every photo, pinned ones included;
    /// Command and a number counts only the loose ones, from the newest.
    /// A HEIC photo goes on the clipboard as a JPEG file, or a PNG one when
    /// it has see-through parts, with its own name; any other photo as itself.
    func checkHEICCopies() throws {
        func heic(_ name: String, clear: Bool) throws -> URL {
            let url = root.appendingPathComponent("heic", isDirectory: true).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let context = CGContext(data: nil, width: 240, height: 140, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
            context.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: clear ? 120 : 240, height: 140))
            let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(output, context.makeImage()!, nil)
            guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write HEIC fixture") }
            return url
        }
        let line = line()
        let photo = try heic("IMG_0001.heic", clear: false), cutOut = try heic("Sticker.heic", clear: true)
        let plain = try png("Plain.png")
        let photoID = line.hang(photo, quietly: true)!, cutOutID = line.hang(cutOut, quietly: true)!
        let plainID = line.hang(plain, quietly: true)!
        let copies = Line.clipboardCopies.standardizedFileURL.path

        line.copy(photoID)
        let jpeg = copiedURLs.first
        try check(jpeg?.lastPathComponent == "IMG_0001.jpg" && jpeg?.standardizedFileURL.path.hasPrefix(copies) == true
                  && UTType(filenameExtension: jpeg!.pathExtension) == .jpeg
                  && CGImageSourceCreateWithURL(jpeg! as CFURL, nil).flatMap { CGImageSourceGetType($0) } as String? == UTType.jpeg.identifier
                  && pasteboard.pasteboardItems?.first?.data(forType: .png) != nil,
                  "A HEIC photo is copied as a JPEG file with its own name, with its picture as PNG")
        try check(FileManager.default.fileExists(atPath: photo.path), "The HEIC photo itself stays as it is")

        line.copy(cutOutID)
        let png = copiedURLs.first
        let props = png.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        try check(png?.lastPathComponent == "Sticker.png" && props?[kCGImagePropertyHasAlpha] as? Bool == true,
                  "A HEIC with see-through parts is copied as a PNG file that keeps them")
        try check(jpeg.map { !FileManager.default.fileExists(atPath: $0.path) } == true,
                  "The last copy makes way for the new one")

        line.copy([photoID, cutOutID, plainID])
        try check(copiedURLs.map(\.lastPathComponent) == ["IMG_0001.jpg", "Sticker.png", "Plain.png"]
                  && copiedURLs.last?.standardizedFileURL == plain.standardizedFileURL,
                  "Several photos copy together, and a PNG goes as itself")
        try? FileManager.default.removeItem(at: Line.clipboardCopies)
    }

    func checkKeyboard() throws {
        let line = line()
        Line.keepOnLine = 100
        var ids: [UUID] = []
        for i in 0..<12 { ids.append(line.hang(try png("Key-\(i).png"), quietly: true)!) }
        line.pin(ids[0], quietly: true)
        line.pin(ids[1], quietly: true)
        let order = line.items.map(\.id)
        try check(line.highlighted == nil && line.numbered(1) == ids[11] && line.numbered(9) == ids[3] && line.numbered(10) == nil,
                  "Command and a number counts the loose photos from the newest, up to nine")
        try check(line.number(of: ids[11]) == 1 && line.number(of: ids[0]) == nil && line.number(of: ids[2]) == nil,
                  "Pinned photos and those past the ninth carry no number")
        line.moveHighlight(by: -1)
        try check(line.highlighted == ids[11], "The first arrow lands on the newest photo")
        for _ in 0..<9 { line.moveHighlight(by: -1) }
        try check(line.highlighted == order[2], "The arrows reach older photos")
        line.moveHighlight(by: -1)
        line.moveHighlight(by: -1)
        try check(line.highlighted == order[0], "The arrows stop at the first pinned photo")
        for _ in 0..<20 { line.moveHighlight(by: 1) }
        try check(line.highlighted == ids[11], "Moving right stops at the newest")
        line.discard(ids[11])
        try check(line.highlighted == nil, "A photo taken down is no longer highlighted")
        line.moveHighlight(by: -1)
        try check(line.highlighted == ids[10], "The next arrow starts again from the newest")
        Line.keepOnLine = nil
    }

    /// What is pasted or dropped somewhere leaves the line; its file stays.
    func checkHandingOver() throws {
        let fm = FileManager.default
        func live(_ line: Line) -> [URL] { line.items.filter { !$0.falling }.map(\.url) }
        let a = try png("Paste A.png"), b = try png("Paste B.png"), c = try png("Paste C.png")

        let line = self.line()
        _ = line.hang(a, quietly: true)
        _ = line.hang(b, quietly: true)
        let cID = line.hang(c, quietly: true)!
        line.copy(cID)
        line.pasted()
        try check(live(line) == [a, b] && fm.fileExists(atPath: c.path), "Pasting takes the photo down and leaves its file")
        try check(copiedURLs == [c], "It stays on the clipboard, to paste again")
        line.pasted()
        try check(live(line) == [a, b], "Pasting it a second time takes nothing else down")
        line.putBack()
        try check(live(line) == [a, b, c], "Put back hangs a pasted photo again")

        pasteboard.clearContents()
        pasteboard.setString("from another app", forType: .string)
        line.pasted()
        try check(live(line) == [a, b, c], "Pasting something that does not hang leaves the line alone")
        line.cameFromClipboard(b, change: pasteboard.changeCount)
        line.pasted()
        try check(live(line) == [a, c] && pasteboard.string(forType: .string) == "from another app",
                  "Pasting what was copied elsewhere takes it down and leaves the clipboard as it was")
        line.putBack()

        let again = line.items.first { $0.url == c && !$0.falling }!.id
        line.copy(again)
        line.discard(again)
        try check(copiedURLs == [b], "Taking down what would be pasted moves on to the newest left")
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
        line.discard(line.items.first { $0.url == b && !$0.falling }!.id)
        try check(pasteboard.string(forType: .string) == "untouched", "Taking down anything else leaves the clipboard alone")

        // Copied in Finder, or put back by an app that typed through the clipboard.
        let known = self.line()
        _ = known.hang(a, quietly: true)
        _ = known.hang(b, quietly: true)
        pasteboard.clearContents()
        pasteboard.writeObjects([a as NSURL])
        known.pasted()
        try check(live(known) == [b], "Pasting a file that hangs takes it down, wherever it was copied")
        known.putBack()
        let bID = known.items.first { $0.url == b }!.id
        known.copy(bID)
        known.trash([bID])
        try check(copiedURLs == [a], "After the Trash too, the newest one left is what pastes")
        known.putBack()

        let pinned = self.line()
        let pinnedID = pinned.hang(a, quietly: true)!
        pinned.pin(pinnedID, quietly: true)
        pinned.copy(pinnedID)
        pinned.pasted()
        pinned.dropped([pinnedID], moved: false)
        try check(live(pinned) == [a], "A pinned photo stays after pasting and dropping it")

        // Drags, as AppKit ends them.
        let drag = self.line()
        let one = drag.hang(a, quietly: true)!, two = drag.hang(b, quietly: true)!
        _ = drag.hang(c, quietly: true)
        show(drag)
        var dropped: [([UUID], Bool)] = []
        let view = try grab(a)
        let real = view.onDropped
        view.onDropped = { dropped.append(($0, $1)); real($0, $1) }
        try check(view.dragIDs() == [one], "A photo on its own drags alone")
        drag.toggleSelection(one); drag.toggleSelection(two)
        pump()
        try check(try grab(a).dragIDs() == [one, two], "Selected photos drag together")
        drag.dropped([one, two], moved: false)
        try check(live(drag) == [c] && fm.fileExists(atPath: a.path) && fm.fileExists(atPath: b.path),
                  "Dropped in an app, they leave the line and their files stay")
        drag.putBack()
        try check(live(drag) == [a, b, c], "Put back hangs a dropped group again in its order")

        // Double click takes a photo down.
        show(drag)
        click(try grab(b), count: 2)
        pump()
        try check(live(drag) == [a, c] && fm.fileExists(atPath: b.path), "A double click takes a photo down and leaves its file")

        // Pulled off by hand it leaves without a fall; taken down it falls.
        let pull = self.line()
        let first = pull.hang(a, quietly: true)!, second = pull.hang(b, quietly: true)!, third = pull.hang(c, quietly: true)!
        pull.revealed = true
        show(pull)
        var fell: [UUID] = []
        pull.onFall = { fell.append($0.id) }
        let pulled = try grab(a)
        pulled.onDragStart()
        pulled.onDragEnd()
        pulled.onDropped([first], false)
        pulled.onDragDone()
        pump(0.3)
        try check(fell.isEmpty && pull.items.map(\.id) == [second, third], "Dragged off, a photo leaves without a fall and the rest close up")
        let returned = try grab(b)
        returned.onDragStart()
        returned.onDragEnd()
        returned.onDragDone()
        pull.discard(second)
        try check(fell == [second], "Taken down after a drag that came back, it falls as ever")

        // A copied image waits a day after pasting, then goes to the Trash.
        let own = self.line()
        let copied = try png("Clipboard 2026-12-23 at 00.00.00.png", in: Inbox.folder)
        own.copy(own.hang(copied, quietly: true)!)
        own.pasted()
        own.trashRetired(now: Date().addingTimeInterval(25 * 60 * 60))
        try check(own.liveCount == 0 && fm.fileExists(atPath: copied.path), "A pasted copy keeps its file while it is on the clipboard")
        pasteboard.clearContents()
        own.trashRetired(now: Date().addingTimeInterval(23 * 60 * 60))
        try check(fm.fileExists(atPath: copied.path), "and for a day after")
        own.trashRetired(now: Date().addingTimeInterval(25 * 60 * 60))
        try check(!fm.fileExists(atPath: copied.path), "Then it goes to the Trash")
    }

    /// Of what is copied in other apps only the last hangs. Screenshots stay.
    func checkLastCopy() throws {
        let notes = NoteFolder.url
        NoteFolder.url = root.appendingPathComponent("notes", isDirectory: true)
        defer { NoteFolder.url = notes }
        func live(_ line: Line) -> [URL] { line.items.filter { !$0.falling }.map(\.url) }
        func put(_ text: String, _ marks: String...) {
            let entry = NSPasteboardItem()
            entry.setString(text, forType: .string)
            for mark in marks { entry.setData(Data(), forType: .init(mark)) }
            pasteboard.clearContents()
            pasteboard.writeObjects([entry])
        }
        let shot = try png("Shot 1.png"), later = try png("Shot 2.png")
        let line = self.line()
        for key in ["clipboardEnabled", "clipboardTextEnabled", "clipboardLinksEnabled"] { UserDefaults.standard.set(true, forKey: key) }
        // Wired as in AppDelegate.
        let watcher = ClipboardWatcher(pasteboard: pasteboard) { url, change in
            line.forgetCopies(except: url)
            line.hang(url, quietly: true)
            line.cameFromClipboard(url, change: change)
        }
        watcher.isNewest = { line.newest?.url == $0 }
        watcher.onOther = { line.forgetCopies() }
        watcher.isOwn = { line.wroteClipboard(change: $0) }
        watcher.start()
        defer { watcher.stop() }
        var copies: [URL] { live(line).filter { $0 != shot && $0 != later } }
        func words() -> [String] { copies.compactMap { try? String(contentsOf: $0, encoding: .utf8) } }

        _ = line.hang(shot, quietly: true)
        put("one"); watcher.check()
        let one = copies.first
        try check(words() == ["one"], "Copied text hangs beside the screenshot")
        put("two"); watcher.check()
        try check(words() == ["two"] && live(line).contains(shot), "The next copy replaces it, and the screenshot stays")
        try check(one.map { FileManager.default.fileExists(atPath: $0.path) } == true, "Its file waits a day, as after a paste")
        let two = copies
        put("two"); watcher.check()
        try check(copies == two, "The same text copied again hangs once, as it was")

        // A new screenshot, copied by itself, as by AppDelegate.
        line.copy(line.hang(later, quietly: true)!); watcher.check()
        try check(words() == ["two"] && live(line).contains(shot) && live(line).contains(later),
                  "A new screenshot leaves the older one and the copied text hanging")
        put("dictated", "org.nspasteboard.TransientType"); watcher.check()
        try check(words() == ["two"], "What an app puts there for a moment replaces nothing")

        put("three"); watcher.check()
        watcher.willPaste(); line.pasted()
        try check(live(line) == [shot, later], "Pasted once, the copy is gone and both screenshots stay")

        put("four"); watcher.check()
        pasteboard.clearContents()
        pasteboard.writeObjects([root as NSURL]); watcher.check()
        try check(live(line) == [shot, later], "A file copied in Finder takes the old copy down too")

        func putPicture(_ url: URL) throws {
            pasteboard.clearContents()
            pasteboard.setData(try Data(contentsOf: url), forType: .png)
            watcher.check()
            for _ in 0..<40 where !copies.contains(where: { $0.pathExtension == "png" }) { pump(0.05) }
        }
        put("five"); watcher.check()
        try putPicture(shot)
        try check(copies.count == 1 && copies[0].pathExtension == "png", "A copied picture replaces copied text")
        line.pin(line.items.first { $0.url == copies[0] && !$0.falling }!.id, quietly: true)
        put("six"); watcher.check()
        put("seven"); watcher.check()
        try check(copies.count == 2 && copies.last.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "seven",
                  "A pinned copy stays, beside the last one")

        let old = self.line()
        let first = try png("Clipboard 1.png", in: Inbox.folder), second = try png("Clipboard 2.png", in: Inbox.folder)
        for url in [first, shot, second, later] { _ = old.hang(url, quietly: true) }
        old.keepLastCopy()
        try check(live(old) == [shot, second, later], "At launch only the newest copy is kept")
    }

    /// From one photo to a hundred: all in view, never bigger with more of
    /// them, and none over another.
    func checkFit() throws {
        for width: CGFloat in [1280, 1470, 1920, 2560] {
            var before = Layout.fit(count: 1, width: width)
            var good = true
            for count in 1...100 {
                let fit = Layout.fit(count: count, width: width)
                good = good && fit.scale <= before.scale && fit.rows >= before.rows
                before = fit
                let places = (0..<count).map { Layout.place(index: $0, count: count, width: width, fit: fit) }
                let half = Layout.cardWidth * fit.scale / 2
                good = good && places.allSatisfy { $0.x - half > 0 && $0.x + half < width && $0.y < Layout.panelHeight(fit) }
                for (left, right) in zip(places, places.dropFirst()) {
                    good = good && (right.x - left.x > 2 * half || right.y - left.y > (Layout.photoMaxHeight + 14) * fit.scale - 20)
                }
            }
            try check(good, "Every count up to 100 fits a screen \(Int(width)) points wide")
        }
        let laptop = [8, 9, 25, 26, 100].map { Layout.fit(count: $0, width: 1470) }
        try check(laptop.map(\.rows) == [1, 1, 1, 2, 4] && laptop[0].scale == 1 && laptop[1].scale < 1,
                  "On a MacBook eight hang at full size, 25 on one line and 100 on four")

        let line = line()
        let photo = try png("Crowd.png")
        for i in 0..<100 {
            let copy = root.appendingPathComponent("Crowd \(i).png")
            try FileManager.default.copyItem(at: photo, to: copy)
            _ = line.hang(copy, quietly: true)
        }
        show(line)
        try check(line.hitRects.count == 100, "A hundred photos can all be reached with the pointer")
    }

    func checkPasteKeys() throws {
        try check(Paste.kind(of: .command, key: "v") == .paste && Paste.kind(of: [.command, .shift, .option], key: "V") == .paste,
                  "Command and V is a paste, with or without style")
        try check(Paste.kind(of: .control, key: "v") == .terminal && Paste.kind(of: [], key: "v") == nil
                  && Paste.kind(of: .command, key: "c") == nil && Paste.kind(of: [.command, .control], key: "v") == nil,
                  "Typing a V, copying and other shortcuts are not")
    }

    /// A replacement Space window attaches the hosting view before restoring
    /// its width. A pinned knot may then sit beyond the temporary right edge.
    func checkWindowReattachment() throws {
        let line = line()
        Line.keepOnLine = 100
        for i in 0..<9 {
            let id = line.hang(try png("Reattach-\(i).png"), quietly: true)!
            if i < 6 { line.pin(id, quietly: true) }
        }
        show(line)
        let onScreen = line.hitRects.count
        let content = window.contentView!
        window.contentView = NSView()
        let replacement = LinePanel(content: content)
        replacement.setFrame(window.frame, display: false)
        replacement.orderFrontRegardless()
        pump(0.3)
        try check(line.items.count == 9 && line.pinnedLead == 6,
                  "Reattaching a crowded line preserves all photos and pins without crashing")
        try check(onScreen == 9 && line.hitRects.count == 9,
                  "All cards fit, and regain hit regions after the window width is restored")
        replacement.orderOut(nil)
    }

    func cleanUp() {
        window?.orderOut(nil)
        pasteboard.releaseGlobally()
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
    }
}

@main struct RunSelectionChecks {
    @MainActor static func main() {
        guard Bundle.main.bundleIdentifier == "local.tendedero.selection-checks", CommandLine.arguments.count == 2 else {
            fatalError("Run with scripts/test-selection.sh")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let checks = SelectionChecks(root: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
        defer { checks.cleanUp() }
        do { try checks.run() }
        catch {
            print("FAIL: \(error)")
            checks.cleanUp()
            exit(1)
        }
        // Watcher callbacks arrive on DispatchQueue.main. Yield between
        // checks inside the application loop so delivery does not depend
        // on reentrant RunLoop draining in a synchronous main-actor call.
        Task { @MainActor in
            do {
                try await checks.checkDesktopWatchers()
                print("\(checks.passed) selection checks passed")
                checks.cleanUp()
                exit(0)
            } catch {
                print("FAIL: \(error)")
                checks.cleanUp()
                exit(1)
            }
        }
        NSApp.run()
    }
}
