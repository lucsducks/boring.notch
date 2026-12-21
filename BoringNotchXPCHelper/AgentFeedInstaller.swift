//
//  AgentFeedInstaller.swift
//  BoringNotchXPCHelper
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Runs the agent-feed installer (AgentFeed/notch-feed, bundled with this
//  helper) for Settings → Notifications → Modules. The app is sandboxed and
//  cannot edit ~/.claude, ~/.codex or LaunchAgents itself; this helper is
//  not, and only the app that embeds it can connect. Only a fixed set of
//  commands and module names is accepted.
//

import Foundation

enum AgentFeedInstaller {
    static let modules: Set<String> = ["claude-code", "codex", "limits", "approvals", "github"]
    private static let commands: Set<String> = ["install", "uninstall", "status"]
    private static let timeout: TimeInterval = 90
    private static let maxOutput = 16 * 1024

    static func run(command: String, module: String, language: String) -> (Int32, String) {
        guard commands.contains(command),
              command == "status" ? module.isEmpty : modules.contains(module) else {
            return (64, "refused: \(command) \(module)")
        }
        guard let script = Bundle.main.url(forResource: "notch-feed", withExtension: nil) else {
            return (69, "notch-feed is missing from the helper bundle")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, command] + (command == "status" ? ["--porcelain"] : [module, "--yes"])
        var environment = ProcessInfo.processInfo.environment
        environment["BORING_NOTCH_LANG"] = language.hasPrefix("es") ? "es" : "en"
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        var output = Data()
        let lock = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            lock.lock()
            if output.count < maxOutput { output.append(chunk.prefix(maxOutput - output.count)) }
            lock.unlock()
        }

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return (70, error.localizedDescription)
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        let rest = pipe.fileHandleForReading.readDataToEndOfFile()
        lock.lock()
        if output.count < maxOutput { output.append(rest.prefix(maxOutput - output.count)) }
        let text = String(decoding: output, as: UTF8.self)
        lock.unlock()
        return (process.terminationStatus, text)
    }
}
