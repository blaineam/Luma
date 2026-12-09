//
//  LumaDiagnostics.swift
//  Luma
//
//  A log file in the shared container.
//
//  An app extension's `os_log` output is not reachable without Console on a
//  connected Mac, and the Photos extension's failures have all been silent
//  ones — a black sheet, a save Photos refuses. A file in the App Group
//  container can be pulled straight off the device:
//
//      xcrun devicectl device copy from --device <udid> \
//        --domain-type appGroupDataContainer \
//        --domain-identifier group.com.blainemiller.Luma \
//        --source diagnostics.log --destination .
//

import Foundation
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "Diagnostics")

enum LumaDiagnostics {

    /// Kept small on purpose — this is a breadcrumb trail for the last few
    /// operations, not a record of everything the app has ever done.
    static let maximumBytes = 64 * 1024
    private static let queue = DispatchQueue(label: "com.blainemiller.Luma.diagnostics")

    /// Inside `Library/`, not at the container root: `devicectl` will only
    /// read from `Library`, `Documents` and `tmp` inside a container, and a
    /// log you cannot pull off the device is not a diagnostic.
    static var fileURL: URL {
        LumaStorage.root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("diagnostics.log")
    }

    /// Waits for every queued write to reach the file.
    static func flush() {
        queue.sync {}
    }

    /// Longest single entry. Messages can carry text a caller chose (a recipe
    /// name, a rejected field), and the file is a 64 KB breadcrumb trail.
    static let maximumMessageLength = 400

    /// One line, bounded: a newline in a caller's text would otherwise start
    /// a forged log entry, and control characters have no place in the file.
    static func cleaned(_ message: String) -> String {
        let flat = String(message.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : Character($0) })
        return flat.count > maximumMessageLength ? String(flat.prefix(maximumMessageLength)) + "…" : flat
    }

    static func log(_ message: String, category: String = "save") {
        let message = cleaned(message)
        logger.log("\(category, privacy: .public): \(message, privacy: .public)")
        let process = ProcessInfo.processInfo.processName
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) [\(process)] \(category): \(message)\n"

        queue.async {
            let url = fileURL
            guard let data = line.data(using: .utf8) else { return }
            let manager = FileManager.default
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: [.completeFileProtectionUntilFirstUserAuthentication])
            }
            // Trim from the front once it grows past the cap.
            if let size = try? manager.attributesOfItem(atPath: url.path)[.size] as? Int, size > maximumBytes,
               let contents = try? String(contentsOf: url, encoding: .utf8) {
                let kept = contents.suffix(maximumBytes / 2)
                try? Data(kept.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }
}
