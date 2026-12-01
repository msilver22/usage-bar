import SwiftUI
import UsageCore

struct PanelView: View {
    @ObservedObject var store: UsageStore
    let hover: HoverState
    @ObservedObject var updater: UpdateStore
    @Binding var shortcut: ShortcutChoice
    let shortcutError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if updater.isConfigured && (updater.isUpdating || updater.availableUpdate != nil) {
                updateBanner
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            }

            ForEach(store.providers) { provider in
                HairlineDivider()
                ProviderSectionView(
                    provider: provider,
                    state: store.states[provider.id] ?? UsageState(),
                    tint: tint(for: provider),
                    hover: hover
                )
            }

            if !store.showingSettings, let shortcutError {
                Text(shortcutError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }

            HairlineDivider()
            footerMenu
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            headerAppIcon
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("UsageBar")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(headerSubtitle)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HeaderIconButton(
                hoverID: "header.refresh",
                systemName: "arrow.clockwise",
                isLoading: store.isLoading,
                help: "Refresh all subscriptions (⌘R)",
                accessibilityLabel: "Refresh all subscriptions",
                hover: hover
            ) {
                store.refresh()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var headerAppIcon: some View {
        if let image = Bundle.module.image(forResource: NSImage.Name("AppIcon")) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .shadow(color: .black.opacity(0.24), radius: 2.5, y: 1)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.indigo],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .strokeBorder(.white.opacity(0.25), lineWidth: 0.75)
                    )
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
    }

    private var headerSubtitle: String {
        if store.isLoading { return "Refreshing…" }
        if let latest = store.latestUpdatedAt {
            return "Updated \(latest.formatted(date: .omitted, time: .shortened))"
        }
        return "Subscription limits"
    }

    // MARK: - Conditional Top Update Banner

    private var updateBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if updater.isUpdating {
                    ProgressView().controlSize(.small)
                    Text("Updating from main…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                } else if let update = updater.availableUpdate {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Update available")
                            .font(.system(size: 12, weight: .semibold))
                        Text("main · \(update.shortRemoteCommit)")
                            .font(.system(size: 10.5).monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Update") { updater.applyUpdate() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel("Pull latest main and restart UsageBar")
                }
            }
            if let updateError = updater.error {
                Text(updateError)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            Color.accentColor.opacity(0.14),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.75)
        )
    }

    // MARK: - Rex-Style Native Menu Footer

    private var footerMenu: some View {
        VStack(alignment: .leading, spacing: 1) {
            if updater.isConfigured {
                MenuActionRow(
                    hoverID: "menu.updates",
                    title: "Check for Updates…",
                    isExpanded: store.showingUpdates,
                    hover: hover
                ) {
                    if updater.isChecking {
                        ProgressView().controlSize(.mini)
                    } else if updater.availableUpdate != nil {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                            Text("Available")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    } else if let commit = updater.builtCommit {
                        Text(String(commit.prefix(7)))
                            .font(.system(size: 11).monospaced())
                            .foregroundStyle(.tertiary)
                    }
                } action: {
                    let willOpen = !store.showingUpdates
                    store.toggleUpdates()
                    if willOpen && !updater.isChecking && !updater.isUpdating {
                        updater.checkNow()
                    }
                }

                if store.showingUpdates {
                    updatesDrawer
                }
            }

            MenuActionRow(
                hoverID: "menu.settings",
                title: "Settings…",
                isExpanded: store.showingSettings,
                hover: hover
            ) {
                Text("⌘,")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            } action: {
                store.toggleSettings()
            }

            if store.showingSettings {
                settingsDrawer
            }

            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(height: 0.75)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            MenuActionRow(
                hoverID: "menu.quit",
                title: "Quit UsageBar",
                hover: hover
            ) {
                Text("⌘Q")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            } action: {
                NSApp.terminate(nil)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
    }

    private var updatesDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if updater.isUpdating {
                    ProgressView().controlSize(.mini)
                    Text("Updating from main…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                } else if updater.isChecking {
                    ProgressView().controlSize(.mini)
                    Text("Checking main…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                } else if let update = updater.availableUpdate {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                    Text("main · \(update.shortRemoteCommit)")
                        .font(.system(size: 11.5).monospaced())
                    Spacer()
                    Button("Update") { updater.applyUpdate() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("Up to date")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    if let commit = updater.builtCommit {
                        Text(String(commit.prefix(7)))
                            .font(.system(size: 10.5).monospaced())
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button("Check Now") { updater.checkNow() }
                        .controlSize(.small)
                        .disabled(updater.isChecking)
                }
            }

            if let updateError = updater.error {
                Text(updateError)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle(isOn: $updater.autoCheck) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto-check for updates")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Shows a 1-click update banner when main changes")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Color.primary.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
    }

    private var settingsDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Global shortcut")
                    .font(.system(size: 11.5, weight: .medium))
                Text(ShortcutChoice.commandShiftU.rawValue)
                    .font(.system(size: 10.5, weight: .medium).monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        Color.primary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                Spacer()
                Toggle("", isOn: Binding(
                    get: { shortcut == .commandShiftU },
                    set: { shortcut = $0 ? .commandShiftU : .disabled }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel("Global shortcut ⌘⇧U")
            }
            if let shortcutError {
                Text(shortcutError)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Usage refreshes automatically when stale, or anytime with ⌘R.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Color.primary.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
    }

    private func tint(for provider: Provider) -> Color {
        switch provider.kind {
        case .claude: Color(red: 217.0 / 255, green: 119.0 / 255, blue: 87.0 / 255)
        case .codex: .blue
        case .antigravity: .indigo
        }
    }
}

// MARK: - Provider Section

private struct ProviderSectionView: View {
    let provider: Provider
    let state: UsageState
    let tint: Color
    let hover: HoverState

    private var headerDetail: String? {
        if let detail = provider.detail { return detail }
        if provider.kind == .codex,
           state.windows.count == 1,
           let id = state.windows.first?.id,
           id.hasPrefix("Usage limit · ") {
            return String(id.dropFirst("Usage limit · ".count))
        }
        return nil
    }

    private var windowRows: [[UsageWindow]] {
        stride(from: 0, to: state.windows.count, by: 2).map { index in
            Array(state.windows[index..<min(index + 2, state.windows.count)])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                providerIcon
                Text(provider.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                if let detail = headerDetail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                if state.loading && state.windows.isEmpty {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityLabel("Loading \(provider.label) usage")
                }
                DashboardLinkButton(
                    hoverID: "link.\(provider.id)",
                    url: provider.dashboard,
                    providerName: provider.name,
                    hover: hover
                )
            }

            if !windowRows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(windowRows.enumerated()), id: \.offset) { _, row in
                        if row.count == 2 {
                            HStack(alignment: .top, spacing: 12) {
                                UsageMetricBar(
                                    hoverID: "bar.\(provider.id).\(row[0].id)",
                                    window: row[0],
                                    providerLabel: provider.label,
                                    displayLabel: displayLabel(for: row[0], paired: true),
                                    tint: tint,
                                    hover: hover
                                )
                                UsageMetricBar(
                                    hoverID: "bar.\(provider.id).\(row[1].id)",
                                    window: row[1],
                                    providerLabel: provider.label,
                                    displayLabel: displayLabel(for: row[1], paired: true),
                                    tint: tint,
                                    hover: hover
                                )
                            }
                        } else if let only = row.first {
                            UsageMetricBar(
                                hoverID: "bar.\(provider.id).\(only.id)",
                                window: only,
                                providerLabel: provider.label,
                                displayLabel: displayLabel(for: only, paired: false),
                                tint: tint,
                                hover: hover
                            )
                        }
                    }
                }
            }

            if let error = state.error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if let date = state.updatedAt {
                    Text("Last successful check \(date.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            } else if state.loading && state.updatedAt == nil {
                Text("Checking subscription…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var providerIcon: some View {
        if let image = Bundle.module.image(forResource: NSImage.Name(provider.name)) {
            Image(nsImage: image)
                .renderingMode(provider.kind == .codex ? .template : .original)
                .resizable()
                .scaledToFit()
                .frame(width: 15, height: 15)
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: 13))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        }
    }

    private func displayLabel(for window: UsageWindow, paired: Bool) -> String {
        if provider.kind == .codex, window.id.hasPrefix("Usage limit · ") {
            return "Usage limit"
        }
        if window.id == "5 hours" { return "5h" }
        if !paired { return window.id }
        return window.id
            .replacingOccurrences(of: "Claude and GPT · 5 hours", with: "Claude/GPT 5h")
            .replacingOccurrences(of: "Claude and GPT · Week", with: "Claude/GPT Wk")
            .replacingOccurrences(of: " · 5 hours", with: " 5h")
            .replacingOccurrences(of: " · Week", with: " Wk")
    }
}

// MARK: - Compact Metric Bar

private struct UsageMetricBar: View {
    let hoverID: String
    let window: UsageWindow
    let providerLabel: String
    let displayLabel: String
    let tint: Color
    @ObservedObject var hover: HoverState

    private var isHovered: Bool { hover.hoveredID == hoverID }

    private var barColor: Color {
        window.exceedsLimit ? .orange : tint
    }

    private var compactResetText: String? {
        guard let reset = window.resetsAt else { return nil }
        let seconds = reset.timeIntervalSinceNow
        if seconds <= 60 { return "now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        if hours < 6 {
            return remMinutes > 0 ? "\(hours)h \(remMinutes)m" : "\(hours)h"
        }
        if hours < 24 {
            return "\(hours)h"
        }
        return reset.formatted(.dateTime.day().month(.abbreviated))
    }

    private var tooltipText: String {
        var parts = ["\(providerLabel) — \(window.id)"]
        if window.exceedsLimit, let reported = window.reportedPercent {
            parts.append("\(Int(reported.rounded()))% used (over the limit)")
        } else if let percent = window.usedPercent {
            parts.append("\(Int(percent.rounded()))% used")
        } else {
            parts.append("Unavailable")
        }
        if let reset = window.resetsAt {
            parts.append("Resets \(reset.formatted(date: .abbreviated, time: .shortened))")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(displayLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let compactResetText {
                    Text(compactResetText)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(isHovered ? .secondary : .tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 2)
                valueLabel
                    .layoutPriority(1)
            }

            if let percent = window.usedPercent {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(isHovered ? 0.16 : 0.11))
                        if percent > 0 {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [barColor, barColor.opacity(0.82)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(4, proxy.size.width * CGFloat(percent / 100)))
                        }
                    }
                }
                .frame(height: 4.5)
                .accessibilityLabel("\(providerLabel), \(window.id)")
                .accessibilityValue(window.exceedsLimit
                    ? "\(Int((window.reportedPercent ?? percent).rounded())) percent used, over the limit"
                    : "\(Int(percent.rounded())) percent used")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hover.set(hoverID, $0) }
        .help(tooltipText)
    }

    @ViewBuilder
    private var valueLabel: some View {
        if window.exceedsLimit, let reported = window.reportedPercent {
            HStack(spacing: 2) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
                Text("\(reported, specifier: "%.0f")%")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.orange)
            }
        } else if let percent = window.usedPercent {
            Text("\(percent, specifier: "%.0f")%")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(percent > 0 ? .primary : .secondary)
        } else {
            Text("—")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Shared Controls

private struct HairlineDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(height: 0.75)
            .padding(.horizontal, 12)
    }
}

private struct HeaderIconButton: View {
    let hoverID: String
    let systemName: String
    let isLoading: Bool
    let help: String
    let accessibilityLabel: String
    @ObservedObject var hover: HoverState
    let action: () -> Void

    private var isHovered: Bool { hover.hoveredID == hoverID }

    var body: some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isHovered ? .primary : .secondary)
                }
            }
            .frame(width: 26, height: 26)
            .background(
                Color.primary.opacity(isHovered ? 0.11 : 0),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .onHover { hover.set(hoverID, $0) }
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct DashboardLinkButton: View {
    let hoverID: String
    let url: URL
    let providerName: String
    @ObservedObject var hover: HoverState

    private var isHovered: Bool { hover.hoveredID == hoverID }

    var body: some View {
        Link(destination: url) {
            Image(systemName: "arrow.up.right")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isHovered ? .primary : .tertiary)
                .frame(width: 20, height: 20)
                .background(
                    Color.primary.opacity(isHovered ? 0.10 : 0),
                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover.set(hoverID, $0) }
        .help("Open \(providerName) usage dashboard")
        .accessibilityLabel("Open \(providerName) usage dashboard")
    }
}

private struct MenuActionRow<Trailing: View>: View {
    let hoverID: String
    let title: String
    var isExpanded: Bool = false
    @ObservedObject var hover: HoverState
    @ViewBuilder let trailing: () -> Trailing
    let action: () -> Void

    private var isHovered: Bool { hover.hoveredID == hoverID }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                trailing()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(isHovered ? 0.11 : (isExpanded ? 0.06 : 0)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover.set(hoverID, $0) }
    }
}
