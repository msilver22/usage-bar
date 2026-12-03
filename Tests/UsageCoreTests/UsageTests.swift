import Foundation
import Testing
@testable import UsageCore

@Test func codexUsesCorrectBucketAndWindowLengths() throws {
    let windows = try UsageParser.codex(Data(#"{"rateLimits":{"primary":{"usedPercent":99,"windowDurationMins":60}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1800000000},"secondary":{"usedPercent":62,"windowDurationMins":10080}}}}"#.utf8))
    #expect(windows.map(\.id) == ["5 hours", "Week"])
    #expect(windows.map(\.usedPercent) == [25, 62])
    #expect(windows[0].resetsAt == Date(timeIntervalSince1970: 1800000000))
}

@Test func codexDoesNotInventWeeklyData() throws {
    let windows = try UsageParser.codex(Data(#"{"rateLimits":{"primary":{"usedPercent":0,"windowDurationMins":15},"secondary":null}}"#.utf8))
    #expect(windows.count == 1)
    #expect(windows[0].id == "15 minutes")
    #expect(windows[0].usedPercent == 0)
}

@Test func codexParsesBusinessIndividualLimit() throws {
    let windows = try UsageParser.codex(Data(#"""
    {"rateLimits":{"primary":null,"secondary":null,"planType":"business",
     "individualLimit":{"limit":"750","used":"213.56","remainingPercent":72,"resetsAt":1797120000}}}
    """#.utf8))
    #expect(windows.count == 1)
    #expect(windows[0].id == "Usage limit · 214 / 750")
    #expect(windows[0].usedPercent == 28)
    #expect(windows[0].resetsAt == Date(timeIntervalSince1970: 1797120000))
}

@Test func claudeParsesBothTimestampFormats() throws {
    let windows = try UsageParser.claude(Data(#"{"five_hour":{"utilization":12.5,"resets_at":"2026-10-19T18:00:00.123Z"},"seven_day":{"utilization":80,"resets_at":"2026-10-22T12:00:00Z"}}"#.utf8))
    #expect(windows.map(\.usedPercent) == [12.5, 80])
    #expect(windows.allSatisfy { $0.resetsAt != nil })
}

@Test func missingClaudeWindowIsUnavailableRatherThanZero() throws {
    let windows = try UsageParser.claude(Data(#"{"five_hour":null,"seven_day":{"utilization":0,"resets_at":null}}"#.utf8))
    #expect(windows[0].usedPercent == nil)
    #expect(windows[1].usedPercent == 0)
}

@Test func claudeAddsModelScopedWeeklyLimits() throws {
    let windows = try UsageParser.claude(Data(#"""
    {"five_hour":{"utilization":3,"resets_at":null},"seven_day":{"utilization":64,"resets_at":null},
     "limits":[{"kind":"session","percent":3,"resets_at":null,"scope":null},
               {"kind":"weekly_scoped","percent":45,"resets_at":"2026-11-23T08:59:59.843025+00:00",
                "scope":{"model":{"id":null,"display_name":"Fable"},"surface":null}}]}
    """#.utf8))
    #expect(windows.map(\.id) == ["5 hours", "Week", "Fable · Week"])
    #expect(windows[2].usedPercent == 45)
    #expect(windows[2].resetsAt != nil)
}

@Test func unexpectedClaudeLimitsShapeKeepsOverallWindows() throws {
    let windows = try UsageParser.claude(Data(#"{"five_hour":{"utilization":3},"seven_day":null,"limits":{"surprise":true}}"#.utf8))
    #expect(windows.map(\.id) == ["5 hours", "Week"])
}

@Test func claudeShowsExtraUsageWithMonthlySpendAndCap() throws {
    let windows = try UsageParser.claude(Data(#"""
    {"five_hour":{"utilization":3},"seven_day":{"utilization":64},
     "limits":[{"kind":"weekly_scoped","percent":45,"scope":{"model":{"display_name":"Fable"}}}],
     "extra_usage":{"is_enabled":true,"monthly_limit":300000,"used_credits":675.0,
                    "utilization":0,"currency":"USD","decimal_places":2}}
    """#.utf8))
    #expect(windows.map(\.id) == ["5 hours", "Week", "Fable · Week", "Extra Usage"])
    let extra = try #require(windows.last)
    let usd = FloatingPointFormatStyle<Double>.Currency(code: "USD")
    #expect(extra.amountText == "\(6.75.formatted(usd)) / \(3000.0.formatted(usd))")
    #expect(abs((extra.usedPercent ?? -1) - 0.225) < 0.0001)
}

@Test(arguments: [
    #"{"is_enabled":false,"monthly_limit":300000,"used_credits":0}"#,
    #"{"is_enabled":true,"monthly_limit":"unknown"}"#,
    "null"
])
func claudeSkipsDisabledOrUnreadableExtraUsage(extraUsage: String) throws {
    let windows = try UsageParser.claude(Data(#"{"five_hour":{"utilization":3},"extra_usage":\#(extraUsage)}"#.utf8))
    #expect(windows.map(\.id) == ["5 hours", "Week"])
}

@Test func claudeShowsExtraSpendWithoutInventingACap() throws {
    let windows = try UsageParser.claude(Data(#"""
    {"extra_usage":{"is_enabled":true,"monthly_limit":null,"used_credits":500,"currency":"JPY","decimal_places":0}}
    """#.utf8))
    #expect(windows.map(\.id) == ["Extra Usage"])
    let extra = try #require(windows.first)
    #expect(extra.amountText == "\(500.0.formatted(.currency(code: "JPY"))) used")
    #expect(extra.usedPercent == nil)
}

@Test func claudeKeychainServicePerConfigDirectory() {
    #expect(ClaudeAccount.keychainService(configDir: nil) == "Claude Code-credentials")
    #expect(ClaudeAccount.keychainService(configDir: "/Users/example/.claude-work")
            == "Claude Code-credentials-" + String(sha256Hex("/Users/example/.claude-work").prefix(8)))
}

@Test func claudeRefreshSessionPassesConfigDirAndRespectsTimeoutAndCancellation() throws {
    let marker = FileManager.default.temporaryDirectory.appendingPathComponent("claude-refresh-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: marker) }
    try withExecutable("""
    test "$1" = "doctor" || exit 2
    test "$DISABLE_AUTOUPDATER" = "1" || exit 3
    printf '%s' "${CLAUDE_CONFIG_DIR:-DEFAULT}" > "\(marker.path)"
    """) { path in
        try ClaudeRefreshSession(executable: path, configDir: "/tmp/custom-claude", timeoutSeconds: 2).run()
        #expect(try String(contentsOf: marker, encoding: .utf8) == "/tmp/custom-claude")
        try ClaudeRefreshSession(executable: path, configDir: nil, timeoutSeconds: 2).run()
        #expect(try String(contentsOf: marker, encoding: .utf8) == "DEFAULT")
    }
    try withExecutable("exec /bin/sleep 10\n") { path in
        let start = Date()
        try ClaudeRefreshSession(executable: path, configDir: nil, timeoutSeconds: 0.1).run()
        #expect(Date().timeIntervalSince(start) < 2)
        let cancelled = ClaudeRefreshSession(executable: path, configDir: nil)
        cancelled.stop()
        #expect(throws: CancellationError.self) { try cancelled.run() }
    }
}

private func sha256Hex(_ string: String) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
    process.arguments = ["-a", "256"]
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    try? process.run()
    input.fileHandleForWriting.write(Data(string.utf8))
    try? input.fileHandleForWriting.close()
    process.waitUntilExit()
    return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

@Test func malformedPayloadsFailClearly() {
    #expect(throws: (any Error).self) { try UsageParser.codex(Data("{}".utf8)) }
    #expect(throws: (any Error).self) { try UsageParser.claude(Data("{}".utf8)) }
    #expect(throws: (any Error).self) {
        try UsageParser.claude(Data(#"{"five_hour":{"utilization":20,"resets_at":"tomorrow"}}"#.utf8))
    }
    #expect(throws: (any Error).self) {
        try UsageParser.antigravity(Data(#"{"status":"ERROR","command":{"name":"usage","data":{"groups":[]}}}"#.utf8))
    }
    #expect(throws: (any Error).self) { try UsageWindow(id: "x", usedPercent: .nan, resetsAt: nil) }
    #expect(throws: (any Error).self) { try UsageWindow(id: "x", usedPercent: .infinity, resetsAt: nil) }
}

@Test func outOfRangePercentagesAreClampedNotRejected() throws {
    #expect(try UsageParser.codex(Data(#"{"rateLimits":{"primary":{"usedPercent":-1}}}"#.utf8))[0].usedPercent == 0)
    #expect(try UsageParser.codex(Data(#"{"rateLimits":{"individualLimit":{"limit":"750","used":"10","remainingPercent":101}}}"#.utf8))[0].usedPercent == 0)
    let over = try UsageParser.claude(Data(#"{"five_hour":{"utilization":101}}"#.utf8))[0]
    #expect(over.usedPercent == 100 && over.reportedPercent == 101 && over.exceedsLimit)
    #expect(try !UsageWindow(id: "x", usedPercent: 100, resetsAt: nil).exceedsLimit)
    #expect(try !UsageWindow(id: "x", usedPercent: -1, resetsAt: nil).exceedsLimit)
    #expect(try UsageParser.antigravity(Data(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":1.2}]}]}}}"#.utf8))[0].usedPercent == 0)
    #expect(try UsageParser.antigravity(Data(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":-0.05}]}]}}}"#.utf8))[0].usedPercent == 100)
}

@Test func antigravityParsesModelGroupsAndOrdersFiveHourFirst() throws {
    let windows = try UsageParser.antigravity(Data(#"""
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.97,"reset_time":"2026-12-01T09:34:55Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.985,"reset_time":"2026-11-25T21:18:56Z"}
      ]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"2026-12-02T17:05:22Z"},
        {"id":"3p-5h","window":"5h","remaining_fraction":0.6,"reset_time":"2026-11-25T22:05:22Z"}
      ]}
    ]}}}
    """#.utf8))
    #expect(windows.map(\.id) == ["Gemini · 5 hours", "Gemini · Week", "Claude and GPT · 5 hours", "Claude and GPT · Week"])
    #expect(abs((windows[0].usedPercent ?? -1) - 1.5) < 0.001)
    #expect(abs((windows[1].usedPercent ?? -1) - 3.0) < 0.001)
    #expect(abs((windows[2].usedPercent ?? -1) - 40.0) < 0.001)
    #expect(windows[3].usedPercent == 0)
    #expect(windows.allSatisfy { $0.resetsAt != nil })
}

@Test func antigravitySessionRunsUsageAndBlocksBrowserAndTimeout() throws {
    try withExecutable("""
    test "$AGY_CLI_DISABLE_AUTO_UPDATE" = "true" || exit 2
    test "$BROWSER" = "/usr/bin/false" || exit 3
    if open https://example.com >/dev/null 2>&1; then exit 4; fi
    printf '%s\\n' '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.75}]}]}}}'
    """) { path in
        let windows = try AntigravitySession(executable: path, timeoutSeconds: 2).fetch()
        #expect(windows.map(\.id) == ["Gemini · 5 hours"])
        #expect(windows[0].usedPercent == 25)
    }
    try withExecutable("exec /bin/sleep 10\n") { path in
        let start = Date()
        #expect(throws: (any Error).self) { try AntigravitySession(executable: path, timeoutSeconds: 0.1).fetch() }
        #expect(Date().timeIntervalSince(start) < 2)
        let cancelled = AntigravitySession(executable: path)
        cancelled.stop(cancelled: true)
        #expect(throws: CancellationError.self) { try cancelled.fetch() }
    }
}

private func withExecutable(_ body: String, run: (String) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let script = directory.appendingPathComponent("fake-codex")
    try ("#!/bin/sh\n" + body).write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    try run(script.path)
}

@Test func codexHandshakeIgnoresNotificationsAndStopsProcess() throws {
    try withExecutable("""
    IFS= read -r initialize
    printf '%s\n' '{"method":"some/notification"}' '{"id":0,"result":{}}'
    IFS= read -r initialized
    IFS= read -r request
    printf '%s\n' '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":42,"windowDurationMins":300}}}}'
    exec /bin/sleep 10
    """) { path in
        let start = Date()
        let windows = try CodexSession(executable: path, timeoutSeconds: 2).fetch()
        #expect(windows[0].usedPercent == 42)
        #expect(Date().timeIntervalSince(start) < 2)
    }
}

@Test func codexTimeoutAndCancellationDoNotHang() throws {
    try withExecutable("exec /bin/sleep 10\n") { path in
        let start = Date()
        #expect(throws: (any Error).self) { try CodexSession(executable: path, timeoutSeconds: 0.1).fetch() }
        #expect(Date().timeIntervalSince(start) < 2)
        let cancelled = CodexSession(executable: path)
        cancelled.stop()
        #expect(throws: CancellationError.self) { try cancelled.fetch() }
    }
}

@Test func codexLauncherFindsItsRuntimeInTheDiscoveryPath() throws {
    try withExecutable("") { path in
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        let runtime = directory.appendingPathComponent("usagebar-test-runtime")
        try """
        #!/bin/sh
        IFS= read -r initialize
        printf '%s\\n' '{"id":0,"result":{}}'
        IFS= read -r initialized
        IFS= read -r request
        printf '%s\\n' '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":17,"windowDurationMins":300}}}}'
        """.write(to: runtime, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtime.path)
        try "#!/usr/bin/env usagebar-test-runtime\n".write(toFile: path, atomically: false, encoding: .utf8)
        let windows = try CodexSession(executable: path, searchPath: directory.path, timeoutSeconds: 2).fetch()
        #expect(windows[0].usedPercent == 17)
    }
}

@Test func codexErrorResponseDoesNotLeakServerDetails() throws {
    try withExecutable("""
    IFS= read -r initialize
    printf '%s\n' '{"id":0,"error":{"message":"secret-server-details"}}'
    """) { path in
        do {
            _ = try CodexSession(executable: path).fetch()
            Issue.record("Expected the RPC error to fail")
        } catch {
            #expect(!error.localizedDescription.contains("secret-server-details"))
        }
    }
}

@Test func appUpdaterDetectsRemoteCommitsAndRespectsLocalCommits() throws {
    #expect(AppUpdater.parseRemoteCommit("afba3a0123456789\trefs/heads/main\n") == "afba3a0123456789")
    #expect(AppUpdater.parseRemoteCommit("not-a-sha refs/heads/main") == nil)
    #expect(AppUpdater.parseRemoteCommit("") == nil)

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-git-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    func git(_ args: [String], in dir: URL = root) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = dir
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UsageError.message("git \(args.joined(separator: " ")) failed") }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    let remote = root.appendingPathComponent("remote.git")
    let local = root.appendingPathComponent("local")
    let upstream = root.appendingPathComponent("upstream")
    _ = try git(["init", "--bare", remote.path])
    _ = try git(["clone", remote.path, local.path])
    _ = try git(["checkout", "-b", "main"], in: local)
    _ = try git(["config", "user.email", "test@example.com"], in: local)
    _ = try git(["config", "user.name", "Test"], in: local)
    try "v1".write(to: local.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
    _ = try git(["add", "."], in: local)
    _ = try git(["commit", "-m", "init"], in: local)
    _ = try git(["push", "-u", "origin", "main"], in: local)
    let v1 = try git(["rev-parse", "HEAD"], in: local)

    // Exact match with origin/main is up to date (works directly against remote URL without touching the local repo).
    #expect(try AppUpdater.check(remoteURL: remote.path, upstreamCommit: v1) == .upToDate)

    // A new upstream commit on origin/main triggers an available update.
    _ = try git(["clone", "-b", "main", remote.path, upstream.path])
    _ = try git(["config", "user.email", "test@example.com"], in: upstream)
    _ = try git(["config", "user.name", "Test"], in: upstream)
    try "v2".write(to: upstream.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
    _ = try git(["add", "."], in: upstream)
    _ = try git(["commit", "-m", "upstream v2"], in: upstream)
    _ = try git(["push", "origin", "main"], in: upstream)
    let v2 = try git(["rev-parse", "HEAD"], in: upstream)

    #expect(try AppUpdater.check(remoteURL: remote.path, upstreamCommit: v1) == .available(UpdateInfo(currentCommit: v1, remoteCommit: v2)))
}
