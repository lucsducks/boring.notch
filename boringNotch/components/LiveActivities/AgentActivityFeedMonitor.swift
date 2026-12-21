//
//  AgentActivityFeedMonitor.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Watches the agent feed folder (see AgentActivityFeed.swift) and publishes
//  the activities worth showing in the closed notch. By default that is
//  ~/.local/state/boring-notch-feed, which the sandbox allows through a
//  narrow entitlement exception; a different folder needs a
//  security-scoped bookmark the user grants in Settings. Nothing outside
//  the folder is read.
//

import AppKit
import Defaults
import Foundation

@MainActor
final class AgentActivityFeedMonitor: ObservableObject {
    static let shared = AgentActivityFeedMonitor()

    /// Waiting / finished / failed activities, most relevant first.
    @Published private(set) var attentionActivities: [AgentActivity] = []
    /// Plan limits reported by a limits module, highest usage first.
    @Published private(set) var quotas: [QuotaReading] = []
    /// Requests waiting for Allow / Deny, oldest first.
    @Published private(set) var pendingApprovals: [ApprovalRequest] = []
    /// The folder currently watched, for display in Settings.
    @Published private(set) var folderURL: URL?
    /// Set when the saved folder can no longer be opened.
    @Published private(set) var folderUnavailable = false

    private var allItems: [FeedItem] = []
    /// Approvals answered in this session, hidden until their file goes away.
    private var answeredApprovalIDs: Set<String> = []
    private var accessedURL: URL?
    /// Set only while a security-scoped bookmark is being accessed.
    private var scopedURL: URL?
    private var directorySource: DispatchSourceFileSystemObject?
    private var expiryTimer: Timer?
    private var pendingReload: Task<Void, Never>?
    private var settingsTasks: [Task<Void, Never>] = []

    private init() {
        settingsTasks.append(Task { [weak self] in
            for await _ in Defaults.updates(.agentActivityFeedEnabled) { self?.restart() }
        })
        settingsTasks.append(Task { [weak self] in
            for await _ in Defaults.updates(.agentActivityFeedBookmark, initial: false) { self?.restart() }
        })
        settingsTasks.append(Task { [weak self] in
            for await _ in Defaults.updates(.agentApprovalsEnabled, initial: false) { self?.updateApprovalHeartbeat() }
        })
        if !Defaults[.agentFeedModulesSynced] {
            // Turns the switches on for modules installed from the terminal.
            Task { await AgentFeedModuleStore.shared.reload() }
        }
    }

    // MARK: - Folder selection

    /// Asks the user for the feed folder and stores a bookmark to it.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose the agent activity folder")
        panel.prompt = String(localized: "Use Folder")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = Self.suggestedFolderURL

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            // Read-write: answering an approval writes a `.decision` file.
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            Defaults[.agentActivityFeedBookmark] = bookmark
            Defaults[.agentActivityFeedEnabled] = true
        } catch {
            Log.general.error("Could not save agent feed folder: \(error.localizedDescription)")
        }
    }

    /// Goes back to the default folder.
    func forgetFolder() {
        Defaults[.agentActivityFeedBookmark] = nil
    }

    /// Re-reads the folder, e.g. after a module created it.
    func refresh() {
        restart()
    }

    /// Where the bundled modules write by default.
    static var suggestedFolderURL: URL {
        // NSHomeDirectory() is the sandbox container; the hooks write to
        // the user's real home.
        let realHome = getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) }
        let home = URL(fileURLWithPath: realHome ?? NSHomeDirectory(), isDirectory: true)
        return home.appendingPathComponent(".local/state/boring-notch-feed", isDirectory: true)
    }

    // MARK: - Watching

    private func restart() {
        stopWatching()

        guard Defaults[.agentActivityFeedEnabled] else {
            folderUnavailable = false
            return
        }

        let url: URL
        if let bookmark = Defaults[.agentActivityFeedBookmark] {
            var isStale = false
            guard let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), resolved.startAccessingSecurityScopedResource() else {
                folderUnavailable = true
                Log.general.notice("Agent feed folder is no longer accessible")
                return
            }
            accessedURL = resolved
            scopedURL = resolved
            url = resolved

            if isStale, let refreshed = try? resolved.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                // Triggers one more restart(), which then finds a fresh bookmark.
                Defaults[.agentActivityFeedBookmark] = refreshed
            }
        } else {
            url = Self.suggestedFolderURL
            accessedURL = url
        }

        folderURL = url
        // A missing default folder is not an error: no module is installed
        // yet. The timer below picks it up once a module creates it.
        folderUnavailable = Defaults[.agentActivityFeedBookmark] != nil
            && !FileManager.default.fileExists(atPath: url.path)

        let descriptor = open(url.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .rename, .delete, .extend],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleReload() }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            directorySource = source
        }

        // Expiry needs a clock even when nothing is written: a "done" badge
        // must disappear on its own. Also covers missed file events.
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.directorySource == nil, FileManager.default.fileExists(atPath: url.path) {
                    // The folder appeared (a module was just installed).
                    self.restart()
                    return
                }
                self.scheduleReload()
                self.updateApprovalHeartbeat()
            }
        }

        scheduleReload()
        updateApprovalHeartbeat()
    }

    func stopForTermination() {
        stopWatching()
    }

    private func stopWatching() {
        removeApprovalHeartbeat()
        pendingReload?.cancel()
        pendingReload = nil
        directorySource?.cancel()
        directorySource = nil
        expiryTimer?.invalidate()
        expiryTimer = nil
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
        accessedURL = nil
        folderURL = nil
        allItems = []
        attentionActivities = []
        quotas = []
        pendingApprovals = []
    }

    /// Coalesces bursts of file events (a hook writes, renames, deletes).
    private func scheduleReload() {
        guard pendingReload == nil, let folder = accessedURL else { return }
        pendingReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            let items = await Task.detached(priority: .utility) {
                AgentActivityFeed.readItems(in: folder)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.pendingReload = nil
            self.apply(items)
        }
    }

    private func apply(_ items: [FeedItem]) {
        allItems = items
        let now = Date()
        let activities = items.compactMap { item -> AgentActivity? in
            if case .activity(let activity) = item { return activity }
            return nil
        }

        let attention = AgentActivityFeed.attentionActivities(from: activities, now: now)
        if attention != attentionActivities { attentionActivities = attention }

        let currentQuotas = AgentActivityFeed.currentQuotas(from: items, now: now)
        if currentQuotas != quotas { quotas = currentQuotas }

        let liveIDs = Set(items.compactMap { item -> String? in
            if case .approval(let request) = item { return request.id }
            return nil
        })
        answeredApprovalIDs.formIntersection(liveIDs)
        let approvals = AgentActivityFeed.pendingApprovals(from: items, now: now)
            .filter { !answeredApprovalIDs.contains($0.id) }
        if approvals != pendingApprovals { pendingApprovals = approvals }
    }

    // MARK: - Approvals

    /// Name of the file the approvals module checks before asking. A module
    /// only waits for the notch while this file is fresh (under a minute
    /// old), so with the app closed or approvals off the agent falls back to
    /// its own prompt at once instead of hanging.
    static let approvalHeartbeatName = ".boring-notch-approvals"

    private func updateApprovalHeartbeat() {
        guard Defaults[.agentApprovalsEnabled] else {
            removeApprovalHeartbeat()
            return
        }
        guard let folder = accessedURL else { return }
        let heartbeat = folder.appendingPathComponent(Self.approvalHeartbeatName)
        try? Data("1".utf8).write(to: heartbeat, options: .atomic)
    }

    private func removeApprovalHeartbeat() {
        guard let folder = accessedURL else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.approvalHeartbeatName))
    }

    /// Writes `<id>.decision` next to the request; the module that asked is
    /// polling for it. Expired requests are not answered (the module has
    /// already fallen back to its own prompt).
    func answer(_ request: ApprovalRequest, with decision: ApprovalDecision) {
        guard let folder = accessedURL,
              Defaults[.agentApprovalsEnabled],
              AgentActivityFeed.isSafeIdentifier(request.id),
              request.expiresAt > Date() else { return }

        let target = folder.appendingPathComponent("\(request.id).decision")
        do {
            try Data(decision.rawValue.utf8).write(to: target, options: .atomic)
            answeredApprovalIDs.insert(request.id)
            pendingApprovals.removeAll { $0.id == request.id }
            Log.general.notice("Answered \(request.source, privacy: .public) approval with \(decision.rawValue, privacy: .public)")
        } catch {
            Log.general.error("Could not write approval decision: \(error.localizedDescription)")
        }
    }
}
