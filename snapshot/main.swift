// snapshot/main.swift - draws CardSweep's dialogs to PNG files so they can be checked without running the app or a card.
// What:    builds the review, done and error alerts from CardSweep.swift with sample data and renders them offscreen.
// Reads:   nothing.  Writes: the PNGs in the folder given as the first argument.
// Deploy:  not deployed; run by hand:
//          swiftc CardSweep.swift snapshot/main.swift -o /tmp/snap && /tmp/snap /tmp/shots
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)

func save(_ a: NSAlert, _ name: String) {
    a.layout()
    a.window.orderFrontRegardless()
    a.window.displayIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    defer { a.window.orderOut(nil) }
    let v = a.window.contentView!.superview!
    v.wantsLayer = true
    v.layoutSubtreeIfNeeded(); v.display()
    let scale: CGFloat = 2
    let size = v.bounds.size
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
    NSColor.windowBackgroundColor.setFill(); NSRect(origin: .zero, size: size).fill()
    ctx.cgContext.scaleBy(x: scale / 2, y: scale / 2)   // the context already maps points to pixels; this undoes the double scale
    v.layer!.render(in: ctx.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}

let root = URL(fileURLWithPath: "/Volumes/SAMCARD")
let found = (1...23).map { root.appendingPathComponent("._file\($0)") }
    + [root.appendingPathComponent(".DS_Store"), root.appendingPathComponent("logs/.DS_Store"),
       root.appendingPathComponent(".Spotlight-V100"), root.appendingPathComponent(".Trashes"), root.appendingPathComponent(".fseventsd")]
let (review, _) = Dialogs.review(name: "SAMCARD", found: found, root: root, vol: nil)
review.informativeText = review.informativeText.replacingOccurrences(of: "/Volumes/SAMCARD", with: "7.9 GB · MS-DOS (FAT32)")
let box = review.accessoryView as! NSButton
box.state = .on; box.isEnabled = true
save(review, "1-review")
save(Dialogs.alert("SAMCARD is clean and ejected", "Removed 28 hidden items. You can take the card out.", symbol: "checkmark.circle.fill", tint: .systemGreen), "2-done")
save(Dialogs.alert("SAMCARD is clean, but not ejected", "The disk is in use.\nClose any window using the card, then eject it in Finder.",
                   symbol: "exclamationmark.triangle.fill", tint: .systemOrange), "3-not-ejected")
print("wrote \(out.path)")
