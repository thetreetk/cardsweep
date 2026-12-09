// MCP.swift - `cardsweep mcp`: a Model Context Protocol server over stdio (one JSON-RPC message per line).
// What:    the `drives` tool: list removable drives, find/remove macOS hidden files, unmount, mount, eject.
//          Same rules as the app: never touches update_file.tar, never formats, refuses system folders.
//          The MCP server only works on drives under /Volumes. Cleaning is off unless CARDSWEEP_ALLOW_CLEAN=1.
// Reads:   stdin.  Writes: stdout (replies), stderr (log).  Deploy: built into the cardsweep binary; run `cardsweep mcp`.

import AppKit

enum MCPServer {
    static let allowClean = ProcessInfo.processInfo.environment["CARDSWEEP_ALLOW_CLEAN"] == "1"

    static let tools: [[String: Any]] = [
        tool("drives_list", "List the removable drives plugged into this Mac (SD cards, USB sticks): name, path, device, size and format.", [:], [], ro: true),
        tool("drives_find_hidden", "List the macOS hidden files on a drive: ._ files, .DS_Store, .Spotlight-V100, .Trashes, .fseventsd. Deletes nothing.", pathArg, ["path"], ro: true),
        tool("drives_remove_hidden", "Delete the macOS hidden files from a drive (permanently, not to the Trash). Never touches update_file.tar or any other real file, never formats.", pathArg, ["path"], ro: false),
        tool("drives_unmount", "Unmount a drive but keep it powered, so drives_mount can bring it back without unplugging. Returns its device, e.g. disk5.", pathArg, ["path"], ro: false),
        tool("drives_mount", "Mount a drive again after drives_unmount.", ["device": ["type": "string", "description": "Device from drives_list or drives_unmount, e.g. disk5"]], ["device"], ro: false),
        tool("drives_eject", "Eject a drive and power it off. It has to be unplugged and plugged back in to come back; use drives_unmount instead if it should come back.", pathArg, ["path"], ro: false),
    ]
    static let pathArg: [String: Any] = ["path": ["type": "string", "description": "Drive or folder under /Volumes, e.g. /Volumes/NO NAME"]]
    static func tool(_ name: String, _ desc: String, _ props: [String: Any], _ req: [String], ro: Bool) -> [String: Any] {
        ["name": name, "description": desc,
         "inputSchema": ["type": "object", "properties": props, "required": req],
         "annotations": ["readOnlyHint": ro, "destructiveHint": !ro]]
    }

    static func run() -> Never {
        while let line = readLine(strippingNewline: true) {
            guard let data = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                reply(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "parse error"]]); continue
            }
            guard let id = msg["id"], let method = msg["method"] as? String else { continue }  // notifications
            let params = msg["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                reply(["jsonrpc": "2.0", "id": id, "result": [
                    "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                    "capabilities": ["tools": [String: Any]()],
                    "serverInfo": ["name": "drives", "version": appVersion],
                    "instructions": "Removable drives on this Mac (SD cards, USB sticks). drives_list, then drives_find_hidden / drives_remove_hidden for macOS hidden files, drives_unmount / drives_mount / drives_eject. Only paths under /Volumes."]])
            case "ping":
                reply(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])
            case "tools/list":
                reply(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
            case "tools/call":
                let (text, isError) = call(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
                reply(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": text]], "isError": isError]])
            default:
                reply(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "unknown method \(method)"]])
            }
        }
        exit(0)
    }

    static func reply(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        FileHandle.standardOutput.write(d); FileHandle.standardOutput.write(Data([0x0a]))
    }

    static func json(_ obj: Any) -> String {
        let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return d.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Only drives under /Volumes, resolved, and not refused by the app's own rules.
    static func target(_ args: [String: Any]) -> (URL?, String?) {
        guard let p = args["path"] as? String, !p.isEmpty else { return (nil, "path is required") }
        let url = URL(fileURLWithPath: p).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix("/Volumes/"), url.path.count > 9 else { return (nil, "only drives under /Volumes are allowed") }
        if let why = Cleaner.refuses(url) { return (nil, why) }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue else { return (nil, "not found: \(url.path)") }
        return (url, nil)
    }

    static func diskutil(_ args: [String]) -> (Int32, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil"); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (1, error.localizedDescription) }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit(); return (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Whole-disk device (disk5) for a mounted path.
    static func device(_ url: URL) -> String? {
        guard let vol = Cleaner.ejectableVolume(for: url) ?? (try? url.resourceValues(forKeys: [.volumeURLKey]).volume) else { return nil }
        var fs = statfs(); guard statfs(vol.path, &fs) == 0 else { return nil }
        let dev = withUnsafePointer(to: &fs.f_mntfromname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
        guard let r = dev.range(of: #"disk\d+"#, options: .regularExpression) else { return nil }
        return String(dev[r])
    }

    static let off = "Changes are turned off on this server (CARDSWEEP_ALLOW_CLEAN is not 1)."

    static func call(_ name: String, _ args: [String: Any]) -> (String, Bool) {
        if name == "drives_list" {
            let cards = Cleaner.cardVolumes().map { ["name": $0.lastPathComponent, "path": $0.path, "device": device($0) ?? "", "about": Cleaner.describe($0)] }
            return (json(["drives": cards]), false)
        }
        if name == "drives_mount" {
            guard allowClean else { return (off, true) }
            guard let d = args["device"] as? String, d.range(of: #"^disk\d+$"#, options: .regularExpression) != nil else { return ("device must look like disk5", true) }
            let (rc, out) = diskutil(["mountDisk", d]); return (out, rc != 0)
        }
        guard ["drives_find_hidden", "drives_remove_hidden", "drives_unmount", "drives_eject"].contains(name) else { return ("unknown tool \(name)", true) }
        let (u, err) = target(args)
        guard let root = u else { return (err ?? "bad path", true) }
        if name == "drives_find_hidden" {
            let found = Cleaner.scan(root)
            return (json(["path": root.path, "count": found.count, "summary": Cleaner.summary(found), "items": found.prefix(200).map(\.path)]), false)
        }
        guard allowClean else { return (off, true) }
        switch name {
        case "drives_remove_hidden":
            let found = Cleaner.scan(root)
            let failed = Cleaner.remove(found, under: root)
            return (json(["path": root.path, "removed": found.count - failed.count, "failed": failed,
                          "left": Cleaner.scan(root).count, "summary": Cleaner.summary(found)]), !failed.isEmpty)
        case "drives_unmount":
            guard let d = device(root) else { return ("no device found for \(root.path)", true) }
            let (rc, out) = diskutil(["unmountDisk", d]); return (json(["device": d, "result": out]), rc != 0)
        default:
            guard let vol = Cleaner.ejectableVolume(for: root) else { return ("not an ejectable drive", true) }
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: vol); return ("ejected \(vol.path)", false) }
            catch { return ("eject failed: \(error.localizedDescription)", true) }
        }
    }
}
