import Foundation

public struct UsageWindow: Identifiable, Sendable, Equatable {
    public let id: String
    /// Usage clamped to 0…100, for progress bars.
    public let usedPercent: Double?
    /// Usage as the service reported it, before the clamp.
    public let reportedPercent: Double?
    public let resetsAt: Date?
    public let amountText: String?
    /// The service reports usage over 100 % (for example, Claude extra usage).
    public var exceedsLimit: Bool { (reportedPercent ?? 0) > 100 }

    public init(id: String, usedPercent: Double?, resetsAt: Date?, amountText: String? = nil) throws {
        guard usedPercent.map(\.isFinite) ?? true else {
            throw UsageError.message("The service returned an invalid usage percentage.")
        }
        self.id = id
        // Clamp: Claude can report over 100 % with extra usage, and remaining-fraction math can round below 0.
        self.usedPercent = usedPercent.map { min(max($0, 0), 100) }
        self.reportedPercent = usedPercent
        self.resetsAt = resetsAt
        self.amountText = amountText
    }
}

public enum UsageError: LocalizedError, Sendable {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let message): message }
    }
}

public enum UsageParser {
    private struct CodexLimits: Decodable {
        struct Window: Decodable {
            let usedPercent: Double
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
        struct IndividualLimit: Decodable {
            let limit: String?
            let used: String?
            let remainingPercent: Double
            let resetsAt: Double?
        }
        struct Bucket: Decodable {
            let primary: Window?
            let secondary: Window?
            let individualLimit: IndividualLimit?
        }
        let rateLimits: Bucket?
        let rateLimitsByLimitId: [String: Bucket]?
    }

    public static func codex(_ data: Data) throws -> [UsageWindow] {
        let response = try JSONDecoder().decode(CodexLimits.self, from: data)
        let bucket = response.rateLimitsByLimitId?["codex"] ?? response.rateLimits
        guard let bucket else { throw UsageError.message("Codex returned no subscription limits. Run codex login with your ChatGPT account.") }
        var windows = try [bucket.primary, bucket.secondary].compactMap { window -> UsageWindow? in
            guard let window else { return nil }
            let label: String
            switch window.windowDurationMins {
            case 300: label = "5 hours"
            case 10080: label = "Week"
            case .some(let minutes): label = "\(minutes) minutes"
            case nil: label = "Usage window"
            }
            return try UsageWindow(id: label, usedPercent: window.usedPercent,
                                   resetsAt: window.resetsAt.map(Date.init(timeIntervalSince1970:)))
        }
        if let individual = bucket.individualLimit {
            let amounts = individual.used.flatMap(Double.init).flatMap { used in
                individual.limit.flatMap(Double.init).flatMap { limit in
                    used.isFinite && limit.isFinite ? String(format: "%.0f / %.0f", used, limit) : nil
                }
            }
            let label = amounts.map { "Usage limit · \($0)" } ?? "Usage limit"
            windows.append(try UsageWindow(id: label, usedPercent: 100 - individual.remainingPercent,
                                           resetsAt: individual.resetsAt.map(Date.init(timeIntervalSince1970:))))
        }
        guard !windows.isEmpty else { throw UsageError.message("This Codex account has no usage windows available.") }
        return windows
    }

    private struct ClaudeLimits: Decodable {
        struct Window: Decodable {
            let utilization: Double
            let resets_at: String?
        }
        struct ExtraUsage: Decodable {
            let is_enabled: Bool
            let monthly_limit: Double?
            let used_credits: Double?
            let currency: String?
            let decimal_places: Int?
        }
        /// Newer, open-ended list of limits; model-scoped weekly limits (e.g. Fable) only appear here.
        struct Limit: Decodable {
            struct Scope: Decodable {
                struct Model: Decodable { let display_name: String? }
                let model: Model?
            }
            let kind: String
            let percent: Double?
            let resets_at: String?
            let scope: Scope?
        }
        let five_hour: Window?
        let seven_day: Window?
        let limits: [Limit]?
        let extra_usage: ExtraUsage?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            five_hour = try container.decodeIfPresent(Window.self, forKey: .five_hour)
            seven_day = try container.decodeIfPresent(Window.self, forKey: .seven_day)
            // Undocumented and evolving: an unexpected shape drops the extra rows, not the whole reading.
            limits = try? container.decodeIfPresent([Limit].self, forKey: .limits)
            extra_usage = try? container.decodeIfPresent(ExtraUsage.self, forKey: .extra_usage)
        }
        private enum CodingKeys: String, CodingKey { case five_hour, seven_day, limits, extra_usage }
    }

    private static func iso8601Date(_ value: String?, provider: String) throws -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
            throw UsageError.message("\(provider) returned an invalid reset time.")
        }
        return date
    }

    public static func claude(_ data: Data) throws -> [UsageWindow] {
        let response = try JSONDecoder().decode(ClaudeLimits.self, from: data)
        let hasSubscriptionWindows = response.five_hour != nil || response.seven_day != nil
        guard hasSubscriptionWindows || response.extra_usage?.is_enabled == true else {
            throw UsageError.message("Claude returned no supported subscription usage windows.")
        }
        let subscriptionWindows = [("5 hours", response.five_hour), ("Week", response.seven_day)]
        let overall = try (hasSubscriptionWindows ? subscriptionWindows : []).map { label, window in
            try UsageWindow(id: label, usedPercent: window?.utilization, resetsAt: iso8601Date(window?.resets_at, provider: "Claude"))
        }
        let modelWeeks = try (response.limits ?? []).compactMap { limit -> UsageWindow? in
            guard limit.kind == "weekly_scoped", let model = limit.scope?.model?.display_name, !model.isEmpty else { return nil }
            return try UsageWindow(id: "\(model) · Week", usedPercent: limit.percent, resetsAt: iso8601Date(limit.resets_at, provider: "Claude"))
        }
        var windows = overall + modelWeeks
        if let extra = response.extra_usage, extra.is_enabled {
            let used = extra.used_credits.flatMap { $0 >= 0 ? $0 : nil }
            let limit = extra.monthly_limit.flatMap { $0 >= 0 ? $0 : nil }
            let percent = limit.flatMap { cap in cap > 0 ? used.map { $0 / cap * 100 } : nil }

            let decimalPlaces = extra.decimal_places ?? 2
            let scale = (0...9).contains(decimalPlaces) ? pow(10.0, Double(decimalPlaces)) : nil
            let amounts = scale.flatMap { divisor -> String? in
                let currency = FloatingPointFormatStyle<Double>.Currency(code: extra.currency ?? "USD")
                let usedText = used.map { ($0 / divisor).formatted(currency) }
                let limitText = limit.map { ($0 / divisor).formatted(currency) }
                return limitText.map { "\(usedText ?? "—") / \($0)" } ?? usedText.map { "\($0) used" }
            }
            windows.append(try UsageWindow(id: "Extra Usage", usedPercent: percent?.isFinite == true ? percent : nil,
                                           resetsAt: nil, amountText: amounts))
        }
        return windows
    }

    private struct AntigravityLimits: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                struct Group: Decodable {
                    struct Bucket: Decodable {
                        let id: String?
                        let name: String?
                        let window: String?
                        let remaining_fraction: Double?
                        let reset_time: String?
                    }
                    let name: String
                    let buckets: [Bucket]
                }
                let groups: [Group]?
            }
            let name: String?
            let data: Payload?
        }
        let status: String?
        let command: Command?
    }

    public static func antigravity(_ data: Data) throws -> [UsageWindow] {
        let response = try JSONDecoder().decode(AntigravityLimits.self, from: data)
        guard response.status == "SUCCESS", response.command?.name == "usage" else {
            throw UsageError.message("Antigravity could not read usage limits. Run agy in a terminal to check your login, then retry.")
        }
        let groups = response.command?.data?.groups ?? []
        var windows: [UsageWindow] = []
        for group in groups {
            var groupLabel = group.name
            for suffix in [" Models", " models"] where groupLabel.hasSuffix(suffix) {
                groupLabel = String(groupLabel.dropLast(suffix.count))
                break
            }
            // Antigravity's CLI still labels the third-party bucket "Claude and GPT models" after dropping GPT.
            if groupLabel == "Claude and GPT" || groupLabel == "Claude & GPT" {
                groupLabel = "Claude"
            }
            let ordered = group.buckets.filter { $0.window == "5h" } + group.buckets.filter { $0.window != "5h" }
            for bucket in ordered {
                let windowLabel: String
                switch bucket.window {
                case "5h": windowLabel = "5 hours"
                case "weekly": windowLabel = "Week"
                default: windowLabel = bucket.name ?? bucket.id ?? "Usage window"
                }
                let used = bucket.remaining_fraction.map { (1 - $0) * 100 }
                windows.append(try UsageWindow(
                    id: "\(groupLabel) · \(windowLabel)",
                    usedPercent: used,
                    resetsAt: iso8601Date(bucket.reset_time, provider: "Antigravity")
                ))
            }
        }
        guard !windows.isEmpty else {
            throw UsageError.message("Antigravity returned no subscription usage windows.")
        }
        return windows
    }
}
