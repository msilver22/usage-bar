import AppKit
import Combine
import Foundation
import UsageCore

@MainActor
final class UpdateStore: ObservableObject {
    @Published private(set) var availableUpdate: UpdateInfo?
    @Published private(set) var isChecking = false
    @Published private(set) var isUpdating = false
    @Published private(set) var error: String?
    @Published private(set) var lastCheckedAt: Date?
    @Published var autoCheck: Bool {
        didSet {
            UserDefaults.standard.set(autoCheck, forKey: Self.autoCheckKey)
            if autoCheck {
                startMonitoring()
                checkIfStale()
            } else {
                stopMonitoring()
            }
        }
    }

    let remoteURL: String?
    let builtCommit: String?
    let upstreamCommit: String?
    var isConfigured: Bool { remoteURL != nil && upstreamCommit != nil }

    private static let autoCheckKey = "autoCheckUpdates"
    private static let checkInterval: TimeInterval = 3600
    private static let panelStaleInterval: TimeInterval = 900
    private var timer: Timer?
    private var initialCheckTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?

    init(info: [String: Any]? = Bundle.main.infoDictionary) {
        self.remoteURL = info?["UsageBarRemoteURL"] as? String
        self.builtCommit = info?["UsageBarGitCommit"] as? String
        self.upstreamCommit = (info?["UsageBarUpstreamCommit"] as? String) ?? self.builtCommit
        if UserDefaults.standard.object(forKey: Self.autoCheckKey) == nil {
            self.autoCheck = true
        } else {
            self.autoCheck = UserDefaults.standard.bool(forKey: Self.autoCheckKey)
        }
    }

    func startMonitoring() {
        guard isConfigured, autoCheck, timer == nil else { return }
        // Delay the initial check briefly so launch stays instant.
        initialCheckTask?.cancel()
        initialCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, self.autoCheck else { return }
            self.check(userInitiated: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.autoCheck else { return }
                self.check(userInitiated: false)
            }
        }
    }

    func checkIfStale() {
        guard isConfigured, autoCheck, !isChecking, !isUpdating else { return }
        if let lastCheckedAt, Date().timeIntervalSince(lastCheckedAt) < Self.panelStaleInterval { return }
        check(userInitiated: false)
    }

    func checkNow() { check(userInitiated: true) }

    private func check(userInitiated: Bool) {
        guard let remoteURL, let upstreamCommit, !isChecking, !isUpdating else { return }
        isChecking = true
        if userInitiated { error = nil }
        checkTask?.cancel()
        checkTask = Task {
            do {
                let status = try await Task.detached {
                    try AppUpdater.check(remoteURL: remoteURL, upstreamCommit: upstreamCommit)
                }.value
                guard !Task.isCancelled else { return }
                isChecking = false
                lastCheckedAt = Date()
                error = nil
                switch status {
                case .upToDate:
                    availableUpdate = nil
                case .available(let info):
                    availableUpdate = info
                }
            } catch {
                guard !Task.isCancelled else { return }
                isChecking = false
                if userInitiated { self.error = error.localizedDescription }
            }
        }
    }

    func applyUpdate() {
        guard let remoteURL, !isUpdating else { return }
        isUpdating = true
        error = nil
        let targetApp = Bundle.main.bundlePath
        updateTask = Task {
            do {
                let builtApp = try await Task.detached {
                    try AppUpdater.prepareUpdate(remoteURL: remoteURL)
                }.value
                try AppUpdater.relaunch(builtAppPath: builtApp, targetAppPath: targetApp)
                NSApp.terminate(nil)
            } catch {
                isUpdating = false
                self.error = error.localizedDescription
            }
        }
    }

    private func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        initialCheckTask?.cancel()
        initialCheckTask = nil
    }

    func stop() {
        stopMonitoring()
        checkTask?.cancel()
        updateTask?.cancel()
    }
}
