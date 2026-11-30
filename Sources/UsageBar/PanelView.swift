import SwiftUI
import UsageCore

struct PanelView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var updater: UpdateStore
    @Binding var shortcut: ShortcutChoice
    let shortcutError: String?

    private var layout: PanelLayout { store.resolvedLayout }
    private var isCompact: Bool { layout.density == .compact }

    private var showUpdateBanner: Bool {
        updater.isConfigured && (
            updater.availableUpdate != nil
                || updater.isUpdating
                || updater.isChecking
                || updater.error != nil
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 12 : 16) {
            header
            if showUpdateBanner {
                updateBanner
            }
            providersView
            if store.showingSettings {
                settingsSection
            } else if let shortcutError {
                Text(shortcutError).font(.caption).foregroundStyle(.red)
            }
            Divider()
            footer
        }
        .padding(isCompact ? 14 : 18)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("UsageBar").font(.headline)
                Text("Your subscription limits").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            layoutMenu
            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh all subscriptions")
                .accessibilityLabel("Refresh all subscriptions")
                .disabled(store.isLoading)
            Button { store.showingSettings.toggle() } label: { Image(systemName: "gearshape") }
                .help("Settings")
                .accessibilityLabel("Settings")
        }
    }

    private var layoutMenu: some View {
        Menu {
            Section("Layout") {
                ForEach(PanelColumnMode.allCases) { mode in
                    Button {
                        store.columnMode = mode
                    } label: {
                        let title = mode == .auto
                            ? "Auto (\(layout.columns) \(layout.columns == 1 ? "col" : "cols"))"
                            : mode.rawValue
                        if store.columnMode == mode {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }
            Section("Density") {
                ForEach(PanelDensity.allCases) { density in
                    Button {
                        store.density = density
                    } label: {
                        if store.density == density {
                            Label(density.rawValue, systemImage: "checkmark")
                        } else {
                            Text(density.rawValue)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: layout.columns > 1 ? "square.grid.2x2" : "rectangle.grid.1x2")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Layout: \(store.columnMode.rawValue) · \(store.density.rawValue)")
        .accessibilityLabel("Layout and density options")
    }

    private var updateBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if updater.isUpdating {
                    ProgressView().controlSize(.small)
                    Text("Updating from main…").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                } else if let update = updater.availableUpdate {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Update available").font(.caption).fontWeight(.medium)
                        Text("main · \(update.shortRemoteCommit)")
                            .font(.caption2).monospaced().foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Update") { updater.applyUpdate() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel("Pull latest main and restart UsageBar")
                } else if updater.isChecking {
                    ProgressView().controlSize(.small)
                    Text("Checking for updates…").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            if let updateError = updater.error {
                HStack(alignment: .top, spacing: 8) {
                    Text(updateError).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Retry") { updater.checkNow() }
                        .controlSize(.small)
                        .disabled(updater.isChecking)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            (updater.availableUpdate != nil ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08)),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    @ViewBuilder
    private var providersView: some View {
        if layout.columns <= 1 {
            VStack(spacing: isCompact ? 8 : 12) {
                ForEach(store.providers) { provider in
                    card(provider, state: store.states[provider.id] ?? UsageState(), compact: isCompact)
                }
            }
        } else {
            let rows = providerRows(columns: layout.columns)
            let gap: CGFloat = isCompact ? 10 : 12
            Grid(alignment: .topLeading, horizontalSpacing: gap, verticalSpacing: gap) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(row) { provider in
                            card(provider, state: store.states[provider.id] ?? UsageState(), compact: isCompact)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        if row.count < layout.columns {
                            ForEach(0..<(layout.columns - row.count), id: \.self) { _ in
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                        }
                    }
                }
            }
        }
    }

    private func providerRows(columns: Int) -> [[Provider]] {
        let providers = store.providers
        guard columns > 1 else { return providers.map { [$0] } }
        return stride(from: 0, to: providers.count, by: columns).map { index in
            Array(providers[index..<min(index + columns, providers.count)])
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Picker("Layout", selection: $store.columnMode) {
                ForEach(PanelColumnMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)
            Picker("Density", selection: $store.density) {
                ForEach(PanelDensity.allCases) { density in Text(density.rawValue).tag(density) }
            }
            .pickerStyle(.segmented)
            Picker("Global shortcut", selection: $shortcut) {
                ForEach(ShortcutChoice.allCases) { choice in Text(choice.rawValue).tag(choice) }
            }
            if updater.isConfigured {
                Toggle("Auto-update from main", isOn: $updater.autoUpdate)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.caption)
            }
            if let shortcutError { Text(shortcutError).font(.caption).foregroundStyle(.red) }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if updater.isConfigured && !showUpdateBanner {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary).font(.caption2)
                    Text(updater.lastCheckedAt != nil ? "Up to date" : "Updates")
                        .font(.caption2).foregroundStyle(.secondary)
                    if let commit = updater.builtCommit {
                        Text(String(commit.prefix(7)))
                            .font(.caption2).monospaced().foregroundStyle(.tertiary)
                            .help("Installed commit")
                    }
                    Text("·").font(.caption2).foregroundStyle(.tertiary)
                    Button("Check") { updater.checkNow() }
                        .buttonStyle(.plain)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .disabled(updater.isChecking)
                        .accessibilityLabel("Check for updates")
                }
            } else {
                Label("Updates only when opened or refreshed", systemImage: "hand.tap")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.font(.caption)
        }
    }

    private func card(_ provider: Provider, state: UsageState, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            HStack {
                HStack(spacing: 6) {
                    Text(provider.name).font(compact ? .subheadline.weight(.semibold) : .headline)
                    if let image = Bundle.module.image(forResource: NSImage.Name(provider.name)) {
                        Image(nsImage: image)
                            .renderingMode(provider.kind == .codex ? .template : .original)
                            .resizable()
                            .scaledToFill()
                            .frame(width: compact ? 16 : 18, height: compact ? 16 : 18)
                            .clipped()
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: compact ? 13 : 15))
                            .foregroundStyle(tint(for: provider))
                            .accessibilityHidden(true)
                    }
                    if let detail = provider.detail {
                        Text(detail)
                            .font(compact ? .caption : .subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 4)
                if state.loading {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading \(provider.label) usage")
                } else if let date = state.updatedAt, state.error == nil {
                    Text(date.formatted(date: .omitted, time: .standard))
                        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        .help("Last checked")
                }
                Link(destination: provider.dashboard) { Image(systemName: "arrow.up.right.square") }
                    .font(compact ? .caption : .body)
                    .help("Open \(provider.name) usage dashboard")
                    .accessibilityLabel("Open \(provider.name) usage dashboard")
            }
            ForEach(state.windows) { window in
                if compact {
                    compactWindowRow(window, provider: provider)
                } else {
                    standardWindowRow(window, provider: provider)
                }
            }
            if let error = state.error {
                Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let date = state.updatedAt, state.error != nil {
                Text("Last successful check \(date.formatted(date: .omitted, time: .standard))")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if state.loading && state.updatedAt == nil {
                Text("Checking subscription…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(compact ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func standardWindowRow(_ window: UsageWindow, provider: Provider) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(window.id).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                Spacer()
                if window.exceedsLimit, let reported = window.reportedPercent {
                    Label {
                        Text("\(reported, specifier: "%.0f")% used").monospacedDigit()
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .help("Usage is over the limit")
                } else if let percent = window.usedPercent {
                    Text("\(percent, specifier: "%.0f")% used").monospacedDigit()
                } else { Text("Unavailable").foregroundStyle(.secondary) }
            }.font(.subheadline)
            if let percent = window.usedPercent {
                ProgressView(value: percent, total: 100)
                    .tint(tint(for: provider))
                    .accessibilityLabel("\(provider.label), \(window.id)")
                    .accessibilityValue(window.exceedsLimit
                        ? "\(Int((window.reportedPercent ?? percent).rounded())) percent used, over the limit"
                        : "\(Int(percent.rounded())) percent used")
            }
            if let reset = window.resetsAt {
                Text("Resets \(reset.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func compactWindowRow(_ window: UsageWindow, provider: Provider) -> some View {
        let resetTooltip = window.resetsAt.map { "Resets \($0.formatted(date: .abbreviated, time: .shortened))" }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(PanelFormatting.compactWindowLabel(window.id))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if let reset = window.resetsAt {
                    Text("↻ \(PanelFormatting.compactResetLabel(reset))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                if window.exceedsLimit, let reported = window.reportedPercent {
                    Label {
                        Text("\(reported, specifier: "%.0f")%").monospacedDigit().fontWeight(.medium)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .help("Usage is over the limit")
                } else if let percent = window.usedPercent {
                    Text("\(percent, specifier: "%.0f")%").monospacedDigit().fontWeight(.medium)
                } else {
                    Text("N/A").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            if let percent = window.usedPercent {
                ProgressView(value: percent, total: 100)
                    .controlSize(.small)
                    .tint(tint(for: provider))
                    .accessibilityLabel("\(provider.label), \(window.id)")
                    .accessibilityValue(window.exceedsLimit
                        ? "\(Int((window.reportedPercent ?? percent).rounded())) percent used, over the limit"
                        : "\(Int(percent.rounded())) percent used")
            }
        }
        .help([window.id, resetTooltip].compactMap { $0 }.joined(separator: " · "))
    }

    private func tint(for provider: Provider) -> Color {
        switch provider.kind {
        case .claude: Color(red: 217.0 / 255, green: 119.0 / 255, blue: 87.0 / 255)
        case .codex: .blue
        case .antigravity: .indigo
        }
    }
}
