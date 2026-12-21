//
//  AgentFeedModulesView.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  One-click install of the optional agent-feed modules. The sandboxed app
//  asks its XPC helper to run the bundled notch-feed installer, which backs
//  up every file it changes. Nothing is installed until the user clicks.
//

import Defaults
import SwiftUI

struct AgentFeedModule: Identifiable {
    let id: String
    let name: String
    let summary: String
    let symbol: String

    static let catalog: [AgentFeedModule] = [
        AgentFeedModule(
            id: "claude-code",
            name: "Claude Code",
            summary: String(localized: "Shows when Claude Code is waiting for you or has finished."),
            symbol: "sparkles"
        ),
        AgentFeedModule(
            id: "approvals",
            name: String(localized: "Approvals from the notch"),
            summary: String(localized: "Allow or deny Claude Code's tool requests from the notch. Requests you do not answer go back to Claude's own prompt."),
            symbol: "hand.raised"
        ),
        AgentFeedModule(
            id: "codex",
            name: "Codex",
            summary: String(localized: "Shows when a Codex turn finishes. A notify program you already use keeps working."),
            symbol: "curlybraces"
        ),
        AgentFeedModule(
            id: "limits",
            name: String(localized: "Plan limits"),
            summary: String(localized: "Your Claude and Codex session and weekly limits, read from CodexBar every 5 minutes."),
            symbol: "gauge.with.dots.needle.50percent"
        ),
        AgentFeedModule(
            id: "github",
            name: String(localized: "GitHub pull requests"),
            summary: String(localized: "CI results and requested changes on your open pull requests, read-only through the GitHub CLI."),
            symbol: "arrow.triangle.pull"
        ),
    ]
}

@MainActor
final class AgentFeedModuleStore: ObservableObject {
    static let shared = AgentFeedModuleStore()

    struct ModuleState: Equatable {
        var installed: Bool
        /// "ok", or the requirement that is missing on this Mac.
        var requirement: String
    }

    struct Message: Equatable {
        let module: String
        let text: String
        let isError: Bool
    }

    @Published private(set) var states: [String: ModuleState] = [:]
    @Published private(set) var busyModule: String?
    @Published private(set) var message: Message?
    @Published private(set) var helperUnavailable = false

    private init() {}

    var isBusy: Bool { busyModule != nil }

    func reload() async {
        guard let result = await XPCHelperClient.shared.runAgentFeedCommand("status") else {
            helperUnavailable = true
            return
        }
        helperUnavailable = false
        var parsed: [String: ModuleState] = [:]
        for line in result.output.split(separator: "\n") {
            let fields = line.split(separator: "\t").map(String.init)
            guard fields.count == 3 else { continue }
            parsed[fields[0]] = ModuleState(installed: fields[1] == "installed", requirement: fields[2])
        }
        states = parsed
        syncSwitchesOnce()
    }

    /// Modules installed outside this section (terminal, another build) left
    /// the switches off. Match them once; afterwards the user's choice stays.
    private func syncSwitchesOnce() {
        guard !Defaults[.agentFeedModulesSynced], !states.isEmpty else { return }
        Defaults[.agentFeedModulesSynced] = true
        if states.values.contains(where: \.installed) { Defaults[.agentActivityFeedEnabled] = true }
        if states["approvals"]?.installed == true { Defaults[.agentApprovalsEnabled] = true }
    }

    func install(_ module: String) async {
        await run("install", module)
    }

    func uninstall(_ module: String) async {
        await run("uninstall", module)
    }

    /// Installs every module this Mac can run and that is not installed yet.
    func installAvailable() async {
        for module in AgentFeedModule.catalog {
            guard let state = states[module.id], !state.installed, state.requirement == "ok" else { continue }
            await run("install", module.id)
            if message?.isError == true { break }
        }
    }

    private func run(_ command: String, _ module: String) async {
        guard busyModule == nil else { return }
        busyModule = module
        message = nil
        defer { busyModule = nil }

        guard let result = await XPCHelperClient.shared.runAgentFeedCommand(command, module: module) else {
            helperUnavailable = true
            message = Message(module: module, text: String(localized: "Boring Notch's helper is not responding. Restart the app and try again."), isError: true)
            return
        }

        let lines = result.output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Respaldo:") && !$0.hasPrefix("Backup:") }
        let failed = result.status != 0
        let text = failed ? lines.suffix(3).joined(separator: "\n") : (lines.last ?? "")
        message = Message(module: module, text: text, isError: failed)

        if !failed {
            if command == "install" {
                Defaults[.agentActivityFeedEnabled] = true
                if module == "approvals" { Defaults[.agentApprovalsEnabled] = true }
            } else if module == "approvals" {
                Defaults[.agentApprovalsEnabled] = false
            }
            AgentActivityFeedMonitor.shared.refresh()
        }
        await reload()
    }
}

struct AgentFeedModulesSection: View {
    @ObservedObject private var store = AgentFeedModuleStore.shared

    var body: some View {
        Section {
            ForEach(AgentFeedModule.catalog) { module in
                row(for: module)
            }
            if store.helperUnavailable {
                Text("Boring Notch's helper is not responding. Restart the app and try again.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            HStack {
                Text("Modules")
                Spacer()
                Button("Install all available") {
                    Task { await store.installAvailable() }
                }
                .controlSize(.small)
                .disabled(store.isBusy || !hasInstallable)
            }
        } footer: {
            Text("Each module changes only its own entries and keeps a backup next to every file it edits (….bak-notch-feed-…). Remove a module here to undo it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .task { await store.reload() }
    }

    private var hasInstallable: Bool {
        AgentFeedModule.catalog.contains { module in
            guard let state = store.states[module.id] else { return false }
            return !state.installed && state.requirement == "ok"
        }
    }

    @ViewBuilder
    private func row(for module: AgentFeedModule) -> some View {
        let state = store.states[module.id]
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: module.symbol)
                .font(.title3)
                .frame(width: 26)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(module.name)
                Text(module.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let requirement = state?.requirement, requirement != "ok", state?.installed != true {
                    Label(Self.requirementText(requirement), systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let message = store.message, message.module == module.id, !message.text.isEmpty {
                    Text(message.text)
                        .font(.caption)
                        .foregroundStyle(message.isError ? .red : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            controls(for: module, state: state)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func controls(for module: AgentFeedModule, state: AgentFeedModuleStore.ModuleState?) -> some View {
        if store.busyModule == module.id {
            ProgressView().controlSize(.small)
        } else if let state {
            if state.installed {
                HStack(spacing: 8) {
                    Label("Installed", systemImage: "checkmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.green)
                    Button("Remove") { Task { await store.uninstall(module.id) } }
                        .disabled(store.isBusy)
                }
            } else {
                Button("Install") { Task { await store.install(module.id) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy || state.requirement != "ok")
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    static func requirementText(_ requirement: String) -> String {
        switch requirement {
        case "missing-claude": String(localized: "Needs Claude Code on this Mac.")
        case "missing-codex": String(localized: "Needs Codex on this Mac.")
        case "missing-codexbar": String(localized: "Needs the CodexBar app (github.com/steipete/CodexBar).")
        case "missing-gh": String(localized: "Needs the GitHub CLI: brew install gh")
        case "gh-signed-out": String(localized: "Sign in to the GitHub CLI first: gh auth login")
        default: requirement
        }
    }
}
