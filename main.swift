// main.swift - CardSweep entry point: the command line for scripts and tests, otherwise the menu bar app.
// What:    see CardSweep.swift.  Reads/Writes: as CardSweep.swift.  Deploy: compiled into CardSweep.app by build.sh.

import AppKit

let args = CommandLine.arguments
if args.count == 2, args[1] == "mcp" { MCPServer.run() }
if args.count == 2, args[1] == "--version" { print("cardsweep \(appVersion)"); exit(0) }
if args.count == 3, ["--scan", "--clean", "--clean-eject"].contains(args[1]) {
    let root = URL(fileURLWithPath: args[2])
    if let why = Cleaner.refuses(root) { print(why); exit(3) }
    let found = Cleaner.scan(root)
    found.forEach { print($0.path) }
    print("\(found.count) item(s)")
    if args[1] != "--scan" {
        let failed = Cleaner.remove(found, under: root)
        failed.forEach { print("FAILED \($0)") }
        print("removed \(found.count - failed.count), left \(Cleaner.scan(root).count)")
        if args[1] == "--clean-eject" {
            guard let vol = Cleaner.ejectableVolume(for: root) else { print("not ejectable"); exit(1) }
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: vol); print("ejected \(vol.path)") }
            catch { print("eject failed: \(error.localizedDescription)"); exit(1) }
        }
        exit(failed.isEmpty ? 0 : 1)
    }
    exit(0)
}
if args.count > 1 { print("usage: cardsweep [mcp | --version | --scan PATH | --clean PATH | --clean-eject PATH]"); exit(2) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
