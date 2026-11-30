import Foundation
import Combine
import UsageCore

/// One usage card: a Claude login (one per organization/config directory), Codex, or Antigravity.
struct Provider: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case claude(ClaudeAccount)
        case codex
        case antigravity
    }
    let kind: Kind

    var id: String {
        switch kind {
        case .claude(let account): "claude:\(account.id)"
        case .codex: "codex"
        case .antigravity: "antigravity"
        }
    }
    var name: String {
        switch kind {
        case .claude: "Claude"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }
    /// Organization name for Claude logins, shown next to the provider name.
    var detail: String? {
        if case .claude(let account) = kind { return account.organization }
        return nil
    }
    var label: String { [name, detail].compactMap { $0 }.joined(separator: " · ") }
    var dashboard: URL {
        switch kind {
        case .claude: URL(string: "https://claude.ai/settings/usage")!
        case .codex: URL(string: "https://chatgpt.com/codex/settings/usage")!
        case .antigravity: URL(string: "https://antigravity.google")!
        }
    }

    func fetch() async throws -> [UsageWindow] {
        switch kind {
        case .claude(let account): try await ClaudeUsage.fetch(account: account)
        case .codex: try await CodexUsage.fetch()
        case .antigravity: try await AntigravityUsage.fetch()
        }
    }

    /// Every Claude login found on this Mac, then Codex and Antigravity. With no Claude login at all,
    /// the default account is still listed so its card can explain how to sign in.
    static func discover() -> [Provider] {
        var accounts = ClaudeAccount.discover()
        if accounts.isEmpty {
            accounts = [ClaudeAccount(keychainService: ClaudeAccount.keychainService(configDir: nil), organization: nil)]
        }
        return accounts.map { Provider(kind: .claude($0)) } + [Provider(kind: .codex), Provider(kind: .antigravity)]
    }
}

struct UsageState {
    var windows: [UsageWindow] = []
    var updatedAt: Date?
    var error: String?
    var loading = false
}

/// Separate observable for hover tracking so moving the pointer across controls never re-renders the entire panel.
@MainActor
final class HoverState: ObservableObject {
    @Published var hoveredID: String?

    func set(_ id: String, _ hovering: Bool) {
        if hovering {
            if hoveredID != id { hoveredID = id }
        } else if hoveredID == id {
            hoveredID = nil
        }
    }

    func clear() { hoveredID = nil }
}

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var providers = Provider.discover()
    @Published var states: [String: UsageState] = [:]
    @Published var showingSettings = false
    @Published var showingUpdates = false
    private var discovery: Task<Void, Never>?
    private var tasks: [String: Task<Void, Never>] = [:]
    private var lastDiscoveryAt: Date?

    var isLoading: Bool { states.values.contains { $0.loading } }

    var latestUpdatedAt: Date? {
        states.values.compactMap(\.updatedAt).max()
    }

    func toggleSettings() {
        showingSettings.toggle()
        if showingSettings { showingUpdates = false }
    }

    func toggleUpdates() {
        showingUpdates.toggle()
        if showingUpdates { showingSettings = false }
    }

    func collapseDrawers() {
        showingSettings = false
        showingUpdates = false
    }

    /// Refreshes only providers whose data is missing, errored, or older than `minAge`,
    /// avoiding burst requests (such as Claude HTTP 429 rate limits) when opening and closing the panel.
    func refreshIfStale(minAge: TimeInterval = 60) {
        let now = Date()
        let needsDiscovery = lastDiscoveryAt.map { now.timeIntervalSince($0) >= minAge } ?? true
        if !needsDiscovery {
            let stale = providers.filter { isStale($0, now: now, minAge: minAge) }
            guard !stale.isEmpty else { return }
            for provider in stale where tasks[provider.id] == nil {
                start(provider)
            }
            return
        }

        discovery?.cancel()
        for provider in providers where isStale(provider, now: now, minAge: minAge) {
            states[provider.id, default: UsageState()].loading = true
        }
        discovery = Task {
            let found = await Task.detached { Provider.discover() }.value
            guard !Task.isCancelled else { return }
            lastDiscoveryAt = Date()
            providers = found
            states = states.filter { key, _ in found.contains { $0.id == key } }
            let checkNow = Date()
            for provider in found where isStale(provider, now: checkNow, minAge: minAge) {
                start(provider)
            }
        }
    }

    /// Re-discovers logins (so a new `claude /login` in another config directory shows up), then
    /// checks every provider in parallel.
    func refresh() {
        cancel()
        for provider in providers { states[provider.id, default: UsageState()].loading = true }
        discovery = Task {
            let found = await Task.detached { Provider.discover() }.value
            guard !Task.isCancelled else { return }
            lastDiscoveryAt = Date()
            providers = found
            states = states.filter { key, _ in found.contains { $0.id == key } }
            for provider in found { start(provider) }
        }
    }

    private func isStale(_ provider: Provider, now: Date, minAge: TimeInterval) -> Bool {
        guard let state = states[provider.id] else { return true }
        if state.error != nil { return true }
        guard let updatedAt = state.updatedAt else { return true }
        return now.timeIntervalSince(updatedAt) >= minAge
    }

    private func start(_ provider: Provider) {
        tasks[provider.id]?.cancel()
        states[provider.id, default: UsageState()].loading = true
        states[provider.id]?.error = nil
        tasks[provider.id] = Task {
            defer { tasks[provider.id] = nil }
            do {
                let windows = try await provider.fetch()
                guard !Task.isCancelled else { return }
                states[provider.id] = UsageState(windows: windows, updatedAt: Date())
            } catch {
                guard !Task.isCancelled else { return }
                states[provider.id]?.loading = false
                states[provider.id]?.error = error is DecodingError
                    ? "The service returned an unsupported usage format."
                    : error.localizedDescription
            }
        }
    }

    func cancel() {
        discovery?.cancel()
        discovery = nil
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        for key in states.keys { states[key]?.loading = false }
    }
}
