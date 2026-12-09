// CardSweep.swift - menu bar app that removes macOS hidden files from an SD card (or any folder) and ejects it.
// What:    pure AppKit status item (no SwiftUI, no window kept open) so idle memory stays as low as an app can go.
//          The icon fills in when a card is plugged in (mount notifications, no polling). Menu: pick a card or
//          "Choose Folder or Drive...", review what will be removed, press Remove, then it ejects the card.
//          Removes only: ._* files, .DS_Store, .Spotlight-V100, .Trashes, .fseventsd. Never formats, never touches
//          update_file.tar (or any other name), deletes nothing outside the chosen folder, follows no symlinks.
// Reads:   the folder or volume the user picks.
// Writes:  deletes the matching hidden files in it; ejects the volume afterwards when it is removable.
// Logs:    none (results are shown in the menu and alerts).
// Deploy:  brew install thetreetk/tap/cardsweep, then brew services start cardsweep (starts it at login). See README.md.
// CLI:     cardsweep --version | --scan <path> | --clean <path> | --clean-eject <path>   (no arguments: the menu bar app)

import AppKit

let appVersion = "1.1.1"

// MARK: - The rules (one place, shared by the menu and the command line)

enum Cleaner {
    static let dirNames: Set<String> = [".Spotlight-V100", ".Trashes", ".fseventsd"]
    static let fileNames: Set<String> = [".DS_Store"]
    /// Names that are never removed, whatever the rules above say.
    static let neverRemove: Set<String> = ["update_file.tar"]

    static func isJunk(_ name: String) -> Bool {
        if neverRemove.contains(name.lowercased()) { return false }
        return name.hasPrefix("._") || fileNames.contains(name) || dirNames.contains(name)
    }

    /// Paths it refuses to work on: the whole disk, system folders and the home folder.
    static func refuses(_ root: URL) -> String? {
        let p = root.standardizedFileURL.path
        if ["/", "/System", "/Users", "/Applications", "/Library"].contains(p) { return "CardSweep does not clean \(p)." }
        if p == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path { return "CardSweep does not clean your home folder." }
        return nil
    }

    /// Every hidden item under root that the rules match. Does not descend into matches or follow symlinks.
    /// Uses readdir, not FileManager: Foundation hides "._" files on FAT/exFAT cards, so it would miss them.
    static func scan(_ root: URL) -> [URL] {
        var found: [URL] = []
        func walk(_ dir: String) {
            guard let d = opendir(dir) else { return }
            defer { closedir(d) }
            while let e = readdir(d) {
                let name = withUnsafePointer(to: e.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
                }
                if name == "." || name == ".." { continue }
                let path = dir == "/" ? "/" + name : dir + "/" + name
                if isJunk(name) { found.append(URL(fileURLWithPath: path)); continue }
                var st = stat()
                if lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR { walk(path) }   // lstat: symlinks are not followed
            }
        }
        walk(root.standardizedFileURL.path)
        return found
    }

    /// Deletes the items (permanently: the Trash would put them back on the card in .Trashes). Returns failures.
    static func remove(_ items: [URL], under root: URL) -> [String] {
        let rootPath = root.standardizedFileURL.path
        let base = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var failed: [String] = []
        // Spotlight holds its index open while it indexes the card, so the delete fails. Turn indexing off for this
        // volume first (mdutil -i off needs no admin for a removable drive); the setting lives in the index we delete.
        if items.contains(where: { $0.lastPathComponent == ".Spotlight-V100" }), let vol = volumeRoot(root) {
            stopSpotlight(vol)
        }
        for item in items {
            let p = item.standardizedFileURL.path
            guard p.hasPrefix(base), isJunk(item.lastPathComponent) else { failed.append("\(p): outside the chosen folder"); continue }
            do { try FileManager.default.removeItem(at: item) }
            catch { if FileManager.default.fileExists(atPath: p) { failed.append("\(p): \(error.localizedDescription)") } }
        }
        return failed
    }

    static func volumeRoot(_ url: URL) -> URL? {
        (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume
    }

    static func stopSpotlight(_ vol: URL) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/mdutil"); p.arguments = ["-i", "off", vol.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil { p.waitUntilExit(); Thread.sleep(forTimeInterval: 1) }
    }

    /// "23 ._ files, 4 .DS_Store files, the Spotlight index" - what a list of matches is, in words.
    static func summary(_ items: [URL]) -> [String] {
        let names = items.map(\.lastPathComponent)
        var lines: [String] = []
        let dot = names.filter { $0.hasPrefix("._") }.count
        let ds = names.filter { $0 == ".DS_Store" }.count
        func n(_ c: Int, _ one: String, _ many: String) -> String { "\(c) \(c == 1 ? one : many)" }
        if dot > 0 { lines.append(n(dot, "Mac shadow file (._)", "Mac shadow files (._)")) }
        if ds > 0 { lines.append(n(ds, "Finder file (.DS_Store)", "Finder files (.DS_Store)")) }
        if names.contains(".Spotlight-V100") { lines.append("Spotlight index (.Spotlight-V100)") }
        if names.contains(".Trashes") { lines.append("Trash (.Trashes)") }
        if names.contains(".fseventsd") { lines.append("File change log (.fseventsd)") }
        return lines
    }

    /// The volume holding url, if it can be ejected (SD card, USB stick, disk image).
    static func ejectableVolume(for url: URL) -> URL? {
        guard let vol = (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume else { return nil }
        let r = try? vol.resourceValues(forKeys: [.volumeIsEjectableKey, .volumeIsRemovableKey])
        return (r?.volumeIsEjectable == true || r?.volumeIsRemovable == true) ? vol : nil
    }

    static func cardVolumes() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey]
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return vols.filter { v in
            let r = try? v.resourceValues(forKeys: Set(keys))
            return (r?.volumeIsEjectable == true || r?.volumeIsRemovable == true) && v.path != "/"
        }
    }

    /// "7.9 GB · MS-DOS (FAT32)"
    static func describe(_ vol: URL) -> String {
        let r = try? vol.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeLocalizedFormatDescriptionKey])
        var parts: [String] = []
        if let t = r?.volumeTotalCapacity { parts.append(ByteCountFormatter.string(fromByteCount: Int64(t), countStyle: .file)) }
        if let f = r?.volumeLocalizedFormatDescription { parts.append(f) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu.delegate = self
        item.menu = menu
        updateIcon()
        // Mount and unmount notifications: no timers, nothing runs while idle.
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.updateIcon() }
        }
    }

    /// Outline icon with no card in; filled icon when a card is plugged in.
    private func updateIcon() {
        let cards = Cleaner.cardVolumes()
        let img = NSImage(systemSymbolName: cards.isEmpty ? "sdcard" : "sdcard.fill", accessibilityDescription: "CardSweep")
        img?.isTemplate = true
        item.button?.image = img
        item.button?.toolTip = cards.isEmpty ? "CardSweep: no card" : "CardSweep: " + cards.map(\.lastPathComponent).joined(separator: ", ")
    }

    /// The menu is rebuilt each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let cards = Cleaner.cardVolumes()
        if cards.isEmpty {
            let none = NSMenuItem(title: "Insert an SD card to clean it", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            let header = NSMenuItem(title: "Clean and Eject", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for v in cards {
                let mi = NSMenuItem(title: v.lastPathComponent, action: #selector(pickCard(_:)), keyEquivalent: "")
                mi.representedObject = v
                mi.target = self
                mi.image = NSImage(systemSymbolName: "sdcard.fill", accessibilityDescription: nil)
                let info = Cleaner.describe(v)
                if !info.isEmpty {
                    let t = NSMutableAttributedString(string: v.lastPathComponent, attributes: [.font: NSFont.menuFont(ofSize: 0)])
                    t.append(NSAttributedString(string: "  " + info, attributes: [.font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                                                                                  .foregroundColor: NSColor.secondaryLabelColor]))
                    mi.attributedTitle = t
                }
                menu.addItem(mi)
            }
        }
        menu.addItem(.separator())
        let choose = menu.addItem(withTitle: "Choose Folder or Drive…", action: #selector(choose), keyEquivalent: "o")
        choose.target = self
        choose.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        menu.addItem(.separator())
        menu.addItem(withTitle: "About CardSweep", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit CardSweep", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func pickCard(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { review(url) }
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(string: "Removes the hidden files macOS leaves on SD cards, then ejects them.\nNever formats the card and never touches update_file.tar.",
                                         attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                      .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "CardSweep", .applicationVersion: appVersion,
                                                     .version: "", .credits: credits])
    }

    @objc private func choose() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.prompt = "Choose"
        panel.message = "Choose the SD card or folder to clean"
        if panel.runModal() == .OK, let url = panel.url { review(url) }
    }

    /// Shows what will be removed, with a Remove button; then removes, checks and ejects.
    private func review(_ root: URL) {
        NSApp.activate(ignoringOtherApps: true)
        if let why = Cleaner.refuses(root) { return say("Not cleaned", why, symbol: "xmark.octagon.fill", tint: .systemRed) }
        let found = Cleaner.scan(root)
        let vol = Cleaner.ejectableVolume(for: root)
        let name = root.lastPathComponent
        if found.isEmpty {
            let a = alert("\(name) is already clean", "No macOS hidden files on it.", symbol: "checkmark.circle.fill", tint: .systemGreen)
            a.addButton(withTitle: vol == nil ? "OK" : "Eject")
            if vol != nil { a.addButton(withTitle: "Keep Mounted") }
            if a.runModal() == .alertFirstButtonReturn, let vol { eject(vol, removed: 0) }
            return
        }
        let (a, ejectBox) = Dialogs.review(name: name, found: found, root: root, vol: vol)
        guard a.runModal() == .alertFirstButtonReturn else { return }

        var failed = Cleaner.remove(found, under: root)
        let left = Cleaner.scan(root)                     // check: anything left (or put back by macOS)?
        if !left.isEmpty { failed += Cleaner.remove(left, under: root) }
        let stillLeft = Cleaner.scan(root)
        if !failed.isEmpty || !stillLeft.isEmpty {
            return say("Some items could not be removed", (failed + stillLeft.map(\.path)).prefix(12).joined(separator: "\n"),
                       symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
        }
        if ejectBox.state == .on, let vol { eject(vol, removed: found.count) }
        else { say("\(name) is clean", "Removed \(found.count) hidden item\(found.count == 1 ? "" : "s").", symbol: "checkmark.circle.fill", tint: .systemGreen) }
    }

    private func eject(_ vol: URL, removed: Int) {
        let name = vol.lastPathComponent
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: vol)
            let what = removed > 0 ? "Removed \(removed) hidden item\(removed == 1 ? "" : "s"). " : ""
            say(removed > 0 ? "\(name) is clean and ejected" : "\(name) is ejected", what + "You can take the card out.",
                symbol: "checkmark.circle.fill", tint: .systemGreen)
        } catch {
            say("\(name) is clean, but not ejected", "\(error.localizedDescription)\nClose any window using the card, then eject it in Finder.",
                symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
        }
        updateIcon()
    }

    private func alert(_ title: String, _ text: String, symbol: String, tint: NSColor) -> NSAlert {
        Dialogs.alert(title, text, symbol: symbol, tint: tint)
    }

    private func say(_ title: String, _ text: String, symbol: String, tint: NSColor) {
        alert(title, text, symbol: symbol, tint: tint).runModal()
    }
}

// MARK: - Dialogs (built here so snapshot/main.swift can draw them for review without running the app)

enum Dialogs {
    static func alert(_ title: String, _ text: String, symbol: String, tint: NSColor) -> NSAlert {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        // .fill symbols get a white mark on the coloured shape; outline symbols are drawn in the colour.
        let colors: [NSColor] = symbol.hasSuffix(".fill") ? [.white, tint] : [tint]
        let cfg = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular).applying(.init(paletteColors: colors))
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) { a.icon = img }
        return a
    }

    /// "Clean SAMCARD?" with what will be removed, Remove / Cancel and the eject checkbox.
    static func review(name: String, found: [URL], root: URL, vol: URL?) -> (NSAlert, NSButton) {
        let info = vol.map { Cleaner.describe($0) } ?? root.path
        let a = alert("Clean \(name)?",
                      info + "\n\nCardSweep will remove:\n" + Cleaner.summary(found).map { "•  " + $0 }.joined(separator: "\n")
                        + "\n\nYour files, including update_file.tar, are not touched.",
                      symbol: "sparkles", tint: .systemBlue)
        a.addButton(withTitle: "Remove")
        a.addButton(withTitle: "Cancel")
        let ejectBox = NSButton(checkboxWithTitle: "Eject the card when done", target: nil, action: nil)
        ejectBox.state = vol == nil ? .off : .on
        ejectBox.isEnabled = vol != nil
        ejectBox.sizeToFit()
        a.accessoryView = ejectBox
        return (a, ejectBox)
    }
}

