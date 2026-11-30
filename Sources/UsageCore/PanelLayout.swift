import Foundation

public enum PanelColumnMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case one = "1 Col"
    case two = "2 Col"

    public var id: String { rawValue }
}

public enum PanelDensity: String, CaseIterable, Identifiable, Sendable {
    case compact = "Compact"
    case standard = "Standard"

    public var id: String { rawValue }
}

public struct PanelLayout: Equatable, Sendable {
    public let columns: Int
    public let width: Double
    public let density: PanelDensity

    public init(columns: Int, width: Double, density: PanelDensity) {
        self.columns = columns
        self.width = width
        self.density = density
    }

    public static func preferredWidth(columns: Int, density: PanelDensity) -> Double {
        switch (columns, density) {
        case (1, _): 380
        case (2, .compact): 620
        case (2, .standard): 660
        case (_, .compact): 860
        case (_, .standard): 920
        }
    }

    /// Resolves the optimal column count and panel width for the active screen and providers.
    public static func resolve(
        columnMode: PanelColumnMode,
        density: PanelDensity,
        providerCount: Int,
        windowCounts: [Int],
        availableHeight: Double,
        availableWidth: Double
    ) -> PanelLayout {
        let safeProviders = max(providerCount, 1)
        let safeWidth = max(availableWidth, 380)
        let safeHeight = max(availableHeight, 400)
        let maxUsableWidth = max(360, safeWidth - 16)

        func fitsWidth(_ cols: Int) -> Bool {
            preferredWidth(columns: cols, density: density) <= maxUsableWidth
        }

        let desiredColumns: Int
        switch columnMode {
        case .one:
            desiredColumns = 1
        case .two:
            desiredColumns = safeProviders >= 2 && fitsWidth(2) ? 2 : 1
        case .auto:
            desiredColumns = resolveAutoColumns(
                providerCount: safeProviders,
                windowCounts: windowCounts,
                density: density,
                availableHeight: safeHeight,
                fitsWidth: fitsWidth
            )
        }

        let width = min(preferredWidth(columns: desiredColumns, density: density), maxUsableWidth)
        return PanelLayout(columns: desiredColumns, width: width, density: density)
    }

    private static func resolveAutoColumns(
        providerCount: Int,
        windowCounts: [Int],
        density: PanelDensity,
        availableHeight: Double,
        fitsWidth: (Int) -> Bool
    ) -> Int {
        guard providerCount >= 3, fitsWidth(2) else { return 1 }

        // While a provider is still loading (0 windows reported), assume 2 windows so the panel
        // opens at a stable column count instead of jumping mid-refresh.
        let cardHeights: [Double] = (0..<providerCount).map { index in
            let count = index < windowCounts.count && windowCounts[index] > 0 ? windowCounts[index] : 2
            return switch density {
            case .compact: 46 + Double(count) * 30
            case .standard: 54 + Double(count) * 54
            }
        }

        let chromeHeight: Double = 135
        let gap: Double = density == .compact ? 10 : 14
        let singleColHeight = chromeHeight
            + cardHeights.reduce(0, +)
            + Double(max(0, providerCount - 1)) * gap

        guard singleColHeight > availableHeight * 0.68 else { return 1 }

        if providerCount >= 5, fitsWidth(3) {
            let twoColRows = stride(from: 0, to: cardHeights.count, by: 2).map { idx in
                cardHeights[idx..<min(idx + 2, cardHeights.count)].max() ?? 0
            }
            let twoColHeight = chromeHeight
                + twoColRows.reduce(0, +)
                + Double(max(0, twoColRows.count - 1)) * gap
            if twoColHeight > availableHeight * 0.72 {
                return 3
            }
        }

        return 2
    }
}

public enum PanelFormatting {
    /// Shortens verbose usage window labels for compact rows while preserving meaning.
    public static func compactWindowLabel(_ id: String) -> String {
        var text = id
        if text == "5 hours" { return "5h" }
        text = text.replacingOccurrences(of: " · 5 hours", with: " · 5h")
        text = text.replacingOccurrences(of: "Claude and GPT", with: "Claude & GPT")
        if text.hasPrefix("Usage limit · ") {
            text = String(text.dropFirst("Usage limit · ".count))
        }
        return text
    }

    /// Formats a reset timestamp compactly: time-only for today, short month+day for this year.
    public static func compactResetLabel(
        _ date: Date,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day())
        }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }
}
