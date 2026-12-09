// MCP.swift - `cardsweep mcp`: a Model Context Protocol server over stdio (one JSON-RPC message per line).
// What:    lets an AI agent list SD cards, see what CardSweep would remove, and clean (and optionally eject) a card.
//          Same rules as the app: never touches update_file.tar, never formats, refuses system folders.
//          The MCP server only works on drives under /Volumes. Cleaning is off unless CARDSWEEP_ALLOW_CLEAN=1.
// Reads:   stdin.  Writes: stdout (replies), stderr (log).  Deploy: built into the cardsweep binary; run `cardsweep mcp`.

import AppKit

enum MCPServer {
    static let allowClean = ProcessInfo.processInfo.environment["CARDSWEEP_ALLOW_CLEAN"] == "1"

    static let tools: [[String: Any]] = [
        ["name": "cardsweep_list_cards",
         "description": "List the SD cards and USB drives that are plugged in, with name, path, size and format. Read-only.",
         "inputSchema": ["type": "object", "properties": [String: Any]()],
         "annotations": ["readOnlyHint": true]],
        ["name": "cardsweep_scan",
         "description": "Show the macOS hidden files CardSweep would remove from a drive (._ files, .DS_Store, .Spotlight-V100, .Trashes, .fseventsd). Read-only: nothing is deleted.",
         "inputSchema": ["type": "object", "required": ["path"],
                         "properties": ["path": ["type": "string", "description": "Drive or folder under /Volumes, e.g. /Volumes/NO NAME"]]],
         "annotations": ["readOnlyHint": true]],
        ["name": "cardsweep_clean",
         "description": "Delete the macOS hidden files from a drive under /Volumes (permanently, not to the Trash). Never touches update_file.tar or any other real file and never formats. Set eject to true to eject the card afterwards; an ejected card has to be unplugged and plugged back in to come back.",
         "inputSchema": ["type": "object", "required": ["path"],
                         "properties": ["path": ["type": "string", "description": "Drive or folder under /Volumes"],
                                        "eject": ["type": "boolean", "description": "Eject the card when done (default false)"]]],
         "annotations": ["readOnlyHint": false, "destructiveHint": true, "idempotentHint": true]],
    ]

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
                    "serverInfo": ["name": "cardsweep", "version": appVersion],
                    "instructions": "CardSweep removes macOS hidden files from SD cards (for the SAM unit). Use cardsweep_list_cards, then cardsweep_scan, then cardsweep_clean."]])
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

    static func call(_ name: String, _ args: [String: Any]) -> (String, Bool) {
        switch name {
        case "cardsweep_list_cards":
            let cards = Cleaner.cardVolumes().map { ["name": $0.lastPathComponent, "path": $0.path, "about": Cleaner.describe($0)] }
            return (json(["cards": cards]), false)
        case "cardsweep_scan", "cardsweep_clean":
            let (u, err) = target(args)
            guard let root = u else { return (err ?? "bad path", true) }
            let found = Cleaner.scan(root)
            if name == "cardsweep_scan" {
                return (json(["path": root.path, "count": found.count, "summary": Cleaner.summary(found),
                              "items": found.prefix(200).map(\.path)]), false)
            }
            guard allowClean else { return ("Cleaning is turned off on this server (CARDSWEEP_ALLOW_CLEAN is not 1).", true) }
            let failed = Cleaner.remove(found, under: root)
            var out: [String: Any] = ["path": root.path, "removed": found.count - failed.count, "failed": failed,
                                      "left": Cleaner.scan(root).count, "summary": Cleaner.summary(found)]
            if args["eject"] as? Bool == true {
                if let vol = Cleaner.ejectableVolume(for: root) {
                    do { try NSWorkspace.shared.unmountAndEjectDevice(at: vol); out["ejected"] = vol.path }
                    catch { out["eject_error"] = error.localizedDescription }
                } else { out["eject_error"] = "not an ejectable drive" }
            }
            return (json(out), !failed.isEmpty)
        default:
            return ("unknown tool \(name)", true)
        }
    }
}
