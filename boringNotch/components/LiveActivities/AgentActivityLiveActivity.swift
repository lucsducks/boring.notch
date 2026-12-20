//
//  AgentActivityLiveActivity.swift
//  boringNotch
//
//  SPDX-License-Identifier: GPL-3.0-only
//
//  Closed-notch pill for the agent activity feed: the agent on the left, the
//  state and project folder on the right, e.g. "Claude · ⏳ iagonex".
//

import SwiftUI

struct AgentActivityLiveActivity: View {
    @EnvironmentObject private var vm: BoringViewModel
    let activity: AgentActivity

    /// Width of the project label next to the state icon.
    static let labelWidth: CGFloat = 64

    /// Width of each side of the pill, so ContentView can size the chin.
    static func sideWidth(closedNotchHeight: CGFloat) -> CGFloat {
        max(0, closedNotchHeight - 12) + labelWidth
    }

    private var itemSize: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }
    private var sideWidth: CGFloat { Self.sideWidth(closedNotchHeight: vm.effectiveClosedNotchHeight) }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: Self.sourceSymbol(for: activity.source))
                .font(.system(size: itemSize * 0.6, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: itemSize, height: itemSize)
                .frame(width: sideWidth, alignment: .leading)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)

            HStack(spacing: 4) {
                Image(systemName: Self.stateSymbol(for: activity.state))
                    .font(.system(size: itemSize * 0.55, weight: .semibold))
                    .foregroundStyle(Self.stateColor(for: activity.state))
                    .symbolEffect(.pulse, isActive: activity.state == .waiting)
                Text(activity.project)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .frame(height: vm.effectiveClosedNotchHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(for: activity))
        .help(Self.accessibilityText(for: activity))
    }

    static func sourceSymbol(for source: String) -> String {
        switch source.lowercased() {
        case "claude-code", "claude": return "sparkles"
        case "codex": return "curlybraces"
        case "github", "gitlab": return "arrow.triangle.pull"
        default: return "cpu"
        }
    }

    static func stateSymbol(for state: AgentActivityState) -> String {
        switch state {
        case .waiting: return "hourglass"
        case .done: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .running: return "ellipsis.circle"
        }
    }

    static func stateColor(for state: AgentActivityState) -> Color {
        switch state {
        case .waiting: return .orange
        case .done: return .green
        case .error: return .red
        case .running: return .secondary
        }
    }

    static func accessibilityText(for activity: AgentActivity) -> String {
        let name = activity.sourceDisplayName
        switch activity.state {
        case .waiting: return String(localized: "\(name) is waiting for you in \(activity.project)")
        case .done: return String(localized: "\(name) finished in \(activity.project)")
        case .error: return String(localized: "\(name) stopped with an error in \(activity.project)")
        case .running: return String(localized: "\(name) is working in \(activity.project)")
        }
    }
}

// MARK: - Approval

/// Closed-notch pill for a pending approval: "Claude · ✋ my-app".
struct ApprovalLiveActivity: View {
    @EnvironmentObject private var vm: BoringViewModel
    let request: ApprovalRequest

    private var itemSize: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }
    private var sideWidth: CGFloat { AgentActivityLiveActivity.sideWidth(closedNotchHeight: vm.effectiveClosedNotchHeight) }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: AgentActivityLiveActivity.sourceSymbol(for: request.source))
                .font(.system(size: itemSize * 0.6, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: itemSize, height: itemSize)
                .frame(width: sideWidth, alignment: .leading)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)

            HStack(spacing: 4) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: itemSize * 0.55, weight: .semibold))
                    .foregroundStyle(.orange)
                    .symbolEffect(.pulse)
                Text(request.project)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .frame(height: vm.effectiveClosedNotchHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Approval requested in \(request.project): \(request.summary)"))
    }
}

/// Open-notch card with Allow / Deny. Deny is the safe default: nothing is
/// allowed unless the user clicks Allow before the request expires.
struct ApprovalExpandedView: View {
    @ObservedObject private var monitor = AgentActivityFeedMonitor.shared
    let request: ApprovalRequest

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: AgentActivityLiveActivity.sourceSymbol(for: request.source))
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 46, height: 46)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(localized: "\(AgentActivity.displayName(for: request.source)) asks to continue"))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(request.expiresAt, style: .timer)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
                Text(request.summary)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(request.project)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: 280, alignment: .leading)

            VStack(spacing: 6) {
                Button(String(localized: "Allow")) {
                    monitor.answer(request, with: .allow)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                Button(String(localized: "Deny"), role: .cancel) {
                    monitor.answer(request, with: .deny)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Quota

/// Closed-notch warning when a plan limit is nearly used up: "Codex · 86 %".
struct QuotaLiveActivity: View {
    @EnvironmentObject private var vm: BoringViewModel
    let quota: QuotaReading

    private var itemSize: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }
    private var sideWidth: CGFloat { AgentActivityLiveActivity.sideWidth(closedNotchHeight: vm.effectiveClosedNotchHeight) }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: AgentActivityLiveActivity.sourceSymbol(for: quota.source))
                .font(.system(size: itemSize * 0.6, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: itemSize, height: itemSize)
                .frame(width: sideWidth, alignment: .leading)

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)

            HStack(spacing: 4) {
                Gauge(value: quota.usedPercent, in: 0...100) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(QuotaLiveActivity.color(for: quota.usedPercent))
                    .scaleEffect(0.42)
                    .frame(width: itemSize, height: itemSize)
                Text("\(Int(quota.usedPercent.rounded()))%")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .frame(height: vm.effectiveClosedNotchHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(AgentActivity.displayName(for: quota.source)) \(QuotaLiveActivity.localizedLabel(quota.label)) limit \(Int(quota.usedPercent.rounded())) percent used"))
        .help(QuotaLiveActivity.helpText(for: quota))
    }

    static func color(for percent: Double) -> Color {
        switch percent {
        case ..<70: return .green
        case ..<90: return .orange
        default: return .red
        }
    }

    /// Modules write English labels; the common ones are shown translated.
    static func localizedLabel(_ label: String) -> String {
        switch label.lowercased() {
        case "session": return String(localized: "Session", comment: "A 5-hour plan limit window")
        case "weekly": return String(localized: "Weekly", comment: "A 7-day plan limit window")
        case "limit": return String(localized: "Limit", comment: "A plan limit with no known window")
        default: return label
        }
    }

    static func helpText(for quota: QuotaReading) -> String {
        let name = AgentActivity.displayName(for: quota.source)
        let label = localizedLabel(quota.label)
        let used = Int(quota.usedPercent.rounded())
        guard let resetsAt = quota.resetsAt else {
            return String(localized: "\(name) · \(label): \(used)% used")
        }
        let reset = resetsAt.formatted(.relative(presentation: .named))
        return String(localized: "\(name) · \(label): \(used)% used, resets \(reset)")
    }
}
