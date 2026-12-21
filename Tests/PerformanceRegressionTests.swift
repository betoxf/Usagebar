import Foundation

@main
struct PerformanceRegressionTests {
    @MainActor static func main() async throws {
        TerminalStandIn.runIfRequested()
        guard Bundle.main.bundleIdentifier == "dev.usagebar.performance-tests" else {
            fatalError("Tests require their isolated preferences domain")
        }
        // A run that trapped leaves its preferences behind.
        UserDefaults.standard.removePersistentDomain(forName: "dev.usagebar.performance-tests")
        defer { UserDefaults.standard.removePersistentDomain(forName: "dev.usagebar.performance-tests") }
        testRefreshPolicy()
        testProviderOrder()
        testRetryAfter()
        testTimerLifetime()
        try await testViewModel()
        try await testRejectedKeys()
        try await testExpiredSignIn()
        try await testOffline()
        try await testRenewalPending()
        try await testAntigravityClosed()
        try await testCodexRenewalRequests()
        testTerminalCommands()
        try await testTerminalSessionScan()
        await testProviderHTTP()
        try testKeychainTool()
        print("PASS: refresh policy, retry headers, timer lifetime, refresh orchestration, terminal sessions, request sessions, and keychain reads")
    }

    static func check(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }

    static func testRefreshPolicy() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        check(UsageRefreshPolicy.interval(base: 120, lowPower: false) == 120, "Normal cadence changed")
        check(UsageRefreshPolicy.interval(base: 120, lowPower: true) == 300, "Low Power Mode must reduce polls")
        check(UsageRefreshPolicy.interval(base: 600, lowPower: true) == 600, "Respect slower user cadence")
        check(UsageRefreshPolicy.interval(base: 120, visible: true) == 120, "Visible reading slowed down")
        check(UsageRefreshPolicy.interval(base: 120, visible: false) == 600, "Hidden reading kept the visible cadence")
        check(UsageRefreshPolicy.targets(available: [.claude, .codex], enabled: [.codex], fallback: .claude) == [.codex], "Hidden provider selected")
        check(UsageRefreshPolicy.targets(available: [.claude, .codex], enabled: [], fallback: .codex) == [.codex], "Lost displayed fallback")
        check(UsageRefreshPolicy.targets(available: [.codex], enabled: [], fallback: .claude) == [.codex], "No available fallback")
        check(UsageRefreshPolicy.targets(available: [], enabled: [.claude], fallback: .claude).isEmpty, "Invented credentials")
        var state = ProviderRefreshState()
        check(state.isDue(at: now, interval: 120, manual: false), "Initial data must fetch")
        state.lastAttempt = now
        state.succeeded(at: now)
        check(!state.isDue(at: now.addingTimeInterval(119), interval: 120, manual: false), "Refetched fresh usage")
        check(state.isDue(at: now.addingTimeInterval(120), interval: 120, manual: false), "Missed stale usage")
        let hidden = UsageRefreshPolicy.interval(base: 120, visible: false)
        check(!state.isDue(at: now.addingTimeInterval(130), interval: hidden, manual: false), "Hidden reading kept the visible cadence")
        check(state.isDue(at: now.addingTimeInterval(130), interval: 120, manual: false), "Reading stayed stale once shown")
        state.failed(at: now, interval: 120, serverRetryAt: nil)
        check(state.retryAt == now.addingTimeInterval(120), "First retry delay")
        state.failed(at: now, interval: 120, serverRetryAt: nil)
        check(state.retryAt == now.addingTimeInterval(240), "Repeated failure did not back off")
        check(state.isDue(at: now, interval: 120, manual: true), "Manual refresh cannot bypass local delay")
        state.failed(at: now, interval: 120, serverRetryAt: now.addingTimeInterval(3600))
        check(!state.isDue(at: now.addingTimeInterval(3599), interval: 120, manual: true), "Manual refresh ignored server cooldown")
        check(state.isDue(at: now.addingTimeInterval(3600), interval: 120, manual: true), "Server cooldown never expires")
        for _ in 0..<20 { state.failed(at: now, interval: 120, serverRetryAt: nil) }
        check(state.retryAt == now.addingTimeInterval(1800), "Unbounded local backoff")
        state.succeeded(at: now)
        check(state.retryAt == nil && state.consecutiveFailures == 0, "Success did not clear failures")
    }

    static func testProviderOrder() {
        check(DisplayProvider.normalizedOrder(from: "") == DisplayProvider.displayOrder, "Empty order did not fall back to default")
        check(
            DisplayProvider.normalizedOrder(from: "deepseek,claude,unknown,claude") ==
                [.deepseek, .claude, .codex, .cursor, .kimi, .zai, .qwen, .antigravity],
            "Normalized order did not deduplicate, ignore unknown values, and append missing providers"
        )
        let merged = DisplayProvider.merging(
            visibleOrder: [.deepseek, .claude, .zai, .codex, .cursor],
            into: DisplayProvider.displayOrder
        )
        check(
            merged == [.deepseek, .claude, .zai, .kimi, .codex, .cursor, .qwen, .antigravity],
            "Merging visible reorder disturbed hidden providers: \(merged)"
        )
    }

    static func testRetryAfter() {
        let now = Date(timeIntervalSince1970: 0)
        func response(_ value: String) -> HTTPURLResponse {
            HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": value])!
        }
        check(HTTPRetryAfter.date(from: response("300"), now: now) == now.addingTimeInterval(300), "Numeric Retry-After")
        check(HTTPRetryAfter.date(from: response("Thu, 01 Jan 1970 00:05:00 GMT"), now: now) == now.addingTimeInterval(300), "Date Retry-After")
        check(HTTPRetryAfter.date(from: response("Thu, 01 Jan 1970 00:00:00 GMT"), now: now.addingTimeInterval(60)) == now.addingTimeInterval(60), "Past retry date")
        for value in ["garbage", "-1", "nan", "inf"] {
            check(HTTPRetryAfter.date(from: response(value), now: now) == nil, "Invalid retry value accepted: \(value)")
        }
        check(ISO8601Timestamp.date(from: "1970-01-01T00:05:00Z") == now.addingTimeInterval(300), "Plain timestamp")
        check(ISO8601Timestamp.date(from: "1970-01-01T00:05:00.500Z") == now.addingTimeInterval(300.5), "Fractional timestamp")
        check(ISO8601Timestamp.date(from: "soon") == nil, "Invalid timestamp accepted")
    }

    @MainActor static func testTimerLifetime() {
        var firstCount = 0
        var replacementCount = 0
        var owner: RepeatingTimer? = RepeatingTimer()
        owner?.start(every: 0.01) { firstCount += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        check(firstCount > 0, "Timer did not fire")
        let previous = firstCount
        owner?.start(every: 0.01) { replacementCount += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        check(firstCount == previous && replacementCount > 0, "Replacing timer left the old one alive")
        weak var weakOwner: RepeatingTimer?
        weakOwner = owner
        owner = nil
        let countAtClose = replacementCount
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        check(weakOwner == nil && replacementCount == countAtClose, "Orphan timer fired after owner deallocation")
    }

    @MainActor static func eventually(_ condition: @escaping @MainActor () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("Timed out waiting for refresh state")
    }

    @MainActor static func testViewModel() async throws {
        await FakeProviders.reset()
        let model = UsageViewModel(startAutomatically: false)
        defer { model.stopAutoRefresh() }
        model.showClaude = true
        model.showCodex = true
        model.showCursor = false
        model.showKimi = false
        model.showZai = false
        await model.refresh()
        var counts = await FakeProviders.counts
        check(counts[.claude] == 1 && counts[.codex] == 1 && counts[.kimi] == nil, "Hidden provider fetched")
        check(model.hasKimiCredentials, "Hidden provider cannot be rediscovered")
        let probes = await FakeProviders.probes
        for _ in 0..<100 {
            _ = model.hasCredentials
            _ = model.hasClaudeCredentials
            _ = model.hasCodexCredentials
            _ = model.hasKimiCredentials
        }
        let probesAfterDrawing = await FakeProviders.probes
        check(probesAfterDrawing == probes, "UI availability checks performed credential I/O")
        let peak = await FakeProviders.peakConcurrent
        check(peak >= 2, "Provider fetches no longer run concurrently")
        model.showKimi = true
        model.providerSettingsChanged()
        try await eventually { await FakeProviders.counts[.kimi] == 1 && !model.isLoading }
        counts = await FakeProviders.counts
        check(counts[.claude] == 1 && counts[.codex] == 1, "Enabling one provider refetched every provider")
        let probesAfterEnabling = await FakeProviders.probes
        check(probesAfterEnabling == probes, "A routine refresh repeated the sign-in check")
        let successBeforeFailure = model.refreshStates[.claude]?.lastSuccess
        await FakeProviders.setError(.rateLimited(retryAfter: Date().addingTimeInterval(300)), for: .claude)
        await model.refresh()
        counts = await FakeProviders.counts
        let countAtLimit = counts[.claude]
        check(model.claudeError != nil, "Rate limit was hidden")
        check(model.refreshStates[.claude]?.lastSuccess == successBeforeFailure, "Failure marked old data fresh")
        await model.refresh()
        counts = await FakeProviders.counts
        check(counts[.claude] == countAtLimit, "Manual refresh ignored Retry-After")
        model.powerModeChanged(lowPower: true)
        check(model.effectiveRefreshInterval == 300, "Low Power Mode not applied")
        model.powerModeChanged(lowPower: false)
        check(model.effectiveRefreshInterval == 120, "Normal cadence not restored")
        await FakeProviders.setDelay(1_000_000_000)
        let outstanding = Task { await model.refresh() }
        try await eventually { await FakeProviders.concurrent > 0 }
        let previousCodexValue = model.codexUsageData.testValue
        model.setDisplayAsleep(true)
        await outstanding.value
        check(model.codexError == nil, "Cancellation appeared as a provider failure")
        check(model.codexUsageData.testValue == previousCodexValue, "Cancelled response replaced usage")
        check(model.refreshStates[.codex]?.lastAttempt == nil, "Cancelled request suppressed wake refresh")
        model.setSystemAsleep(true)
        model.setDisplayAsleep(false)
        check(model.isBackgroundSuspended, "Display notification resumed work before system wake")
        await FakeProviders.setDelay(5_000_000)
        model.setSystemAsleep(false)
        try await eventually { !model.isLoading && model.codexUsageData.testValue > previousCodexValue }
        let overlaps = await FakeProviders.overlappingProviderRequests
        check(overlaps == 0, "A provider had overlapping requests")
        model.rotationChanged(isRotating: true)
        check(model.refreshInterval(for: .codex) == 120, "Rotating providers must all stay fresh")
        model.rotationChanged(isRotating: false)
        model.displayedProviderChanged(.claude)
        check(model.refreshInterval(for: .claude) == 120, "Displayed provider slowed down")
        check(model.refreshInterval(for: .codex) == 600, "Hidden provider kept the visible cadence")
        counts = await FakeProviders.counts
        let countsBeforeSwitch = counts
        model.displayedProviderChanged(.codex)
        check(model.refreshInterval(for: .codex) == 120, "Newly displayed provider kept the hidden cadence")
        model.menuVisibilityChanged(isOpen: true)
        check(model.refreshInterval(for: .claude) == 120, "Open menu showed a hidden cadence")
        model.menuVisibilityChanged(isOpen: false)
        try await Task.sleep(nanoseconds: 50_000_000)
        counts = await FakeProviders.counts
        check(counts == countsBeforeSwitch, "Showing fresh readings refetched them")
        model.displayedProviderChanged(.claude)
        model.showClaude = false
        model.showCodex = false
        model.showKimi = false
        check(model.refreshTargets == [.claude], "All-hidden fallback disappeared")
    }

    @MainActor static func testExpiredSignIn() async throws {
        await FakeProviders.reset()
        await FakeProviders.setError(.cliSignInExpired(tool: "Claude Code"), for: .claude)
        let model = UsageViewModel(startAutomatically: false)
        defer { model.stopAutoRefresh() }
        model.showClaude = true
        model.showCodex = true
        model.showCursor = false
        model.showKimi = false
        model.showZai = false
        await model.refresh()
        check(model.needsSignIn == [.claude], "An expired CLI sign-in didn't ask to sign in again")
        // Once Claude Code renews it, a retry skips the failure delay for Claude alone.
        await FakeProviders.clearError(for: .claude)
        let before = await FakeProviders.counts
        await model.retryAfterSignIn(.claude)
        try await eventually { !model.isLoading && model.claudeError == nil }
        let after = await FakeProviders.counts
        check(after[.claude] == (before[.claude] ?? 0) + 1, "A renewed sign-in waited out the failure delay")
        check(after[.codex] == before[.codex], "Picking up a sign-in refetched other providers")
        check(model.needsSignIn.isEmpty, "A renewed sign-in kept asking to sign in")

        // Cursor rejecting its token asks for Cursor Agent's login too.
        await FakeProviders.setAvailable([.claude, .codex, .cursor])
        await FakeProviders.setError(.unauthorized, for: .cursor)
        model.showCursor = true
        await model.rediscoverCredentialsAndRefresh()
        check(model.needsSignIn == [.cursor], "A rejected Cursor sign-in didn't ask to sign in again")
        model.showCursor = false
    }

    @MainActor static func testAntigravityClosed() async throws {
        await FakeProviders.reset()
        await FakeProviders.setAvailable([.antigravity])
        await AntigravityAPIService.shared.setClosed(true)
        defer { Task { await AntigravityAPIService.shared.setClosed(false); await FakeProviders.setAvailable([.claude, .codex, .kimi]) } }
        let model = UsageViewModel(startAutomatically: false)
        defer { model.stopAutoRefresh() }
        model.showAntigravity = true
        await model.refresh(); await model.refresh(); await model.refresh()
        check(model.antigravityError == "Antigravity is closed", "A closed Antigravity read as another error")
        check(model.antigravityUsageData.testValue == -1, "A closed Antigravity dropped the saved reading")
        // Closed is Antigravity's usual state, so opening it must show up at the normal pace.
        let retry = model.refreshStates[.antigravity]?.retryAt ?? .distantFuture
        check(retry <= Date().addingTimeInterval(601), "A closed Antigravity backed off past the normal pace")
    }

    @MainActor static func testRenewalPending() async throws {
        await FakeProviders.reset()
        await FakeProviders.setError(.cliRenewalPending(tool: "Claude Code"), for: .claude)
        let model = UsageViewModel(startAutomatically: false)
        defer { model.stopAutoRefresh() }
        model.showClaude = true
        model.showCodex = false
        model.showCursor = false
        model.showKimi = false
        model.showZai = false
        await model.refresh()
        check(model.renewalPending == [.claude], "A lapsed access token wasn't marked as waiting for Claude Code")
        check(model.needsSignIn.isEmpty, "A lapsed access token asked for a new login")
        // A second failure must not back off: the check is local until Claude Code renews.
        await model.refresh(); await model.refresh()
        let retry = model.refreshStates[.claude]?.retryAt ?? .distantFuture
        check(retry <= Date().addingTimeInterval(601), "Waiting for a renewal backed off past the normal pace")
        let asked = await ClaudeOAuthService.shared.renewalRequests
        await model.refresh()
        check(await ClaudeOAuthService.shared.renewalRequests == asked, "An automatic refresh counted as someone looking")
        await model.rediscoverCredentialsAndRefresh()
        check(await ClaudeOAuthService.shared.renewalRequests == asked + 1, "Refresh didn't ask Claude Code to renew its sign-in")
        await FakeProviders.clearError(for: .claude)
        await model.retryAfterSignIn(.claude)
        check(await ClaudeOAuthService.shared.renewalRequests == asked + 2, "Opening the panel didn't ask Claude Code to renew its sign-in")
        try await eventually { !model.isLoading && model.claudeError == nil }
        check(model.renewalPending.isEmpty, "The renewed token kept the waiting card")
    }

    @MainActor static func testCodexRenewalRequests() async throws {
        await FakeProviders.reset()
        await FakeProviders.setAvailable([.codex])
        let model = UsageViewModel(startAutomatically: false)
        defer { model.stopAutoRefresh() }
        model.showClaude = false
        model.showCodex = true
        model.showCursor = false
        model.showKimi = false
        model.showZai = false
        let before = await CodexAPIService.shared.renewalRequests
        await model.refresh()
        check(await CodexAPIService.shared.renewalRequests == before, "A healthy Codex sign-in counted as someone looking")
        await FakeProviders.setError(.cliRenewalPending(tool: "Codex"), for: .codex)
        await model.refresh()
        check(model.renewalPending == [.codex], "An expired Codex token wasn't marked as waiting for Codex")
        check(await CodexAPIService.shared.renewalRequests == before, "The refresh that found the expired token counted as someone looking")
        await model.refresh()
        check(await CodexAPIService.shared.renewalRequests == before, "An automatic refresh counted as someone looking")
        await model.rediscoverCredentialsAndRefresh()
        check(await CodexAPIService.shared.renewalRequests == before + 1, "Refresh didn't ask Codex to renew its sign-in")
        await model.retryAfterSignIn(.codex)
        check(await CodexAPIService.shared.renewalRequests == before + 2, "Opening the panel didn't ask Codex to renew its sign-in")
    }

    @MainActor static func testOffline() async throws {
        await FakeProviders.reset()
        await FakeProviders.setAvailable([.claude, .codex])
        await FakeProviders.setError(.networkError(URLError(.notConnectedToInternet)), for: .claude)
        await FakeProviders.setError(.networkError(URLError(.cannotFindHost)), for: .codex)
        let model = UsageViewModel(startAutomatically: false)
        defer { model.stopAutoRefresh() }
        model.showClaude = true
        model.showCodex = true
        model.showCursor = false
        model.showKimi = false
        model.showZai = false
        await model.refresh()
        check(model.offlineProviders == [.claude, .codex], "Requests that couldn't reach the internet weren't marked offline")
        check(!UsageViewModel.isConnectionError(APIError.unauthorized), "A rejected sign-in counted as offline")

        // A path that drops again before the delay ends retries nothing.
        model.reconnectDelay = 0.1
        await FakeProviders.clearError(for: .claude)
        await FakeProviders.clearError(for: .codex)
        let before = await FakeProviders.counts
        model.networkPathChanged(satisfied: true)
        model.networkPathChanged(satisfied: false)
        try await Task.sleep(nanoseconds: 250_000_000)
        check(await FakeProviders.counts == before, "Retried on a path that dropped again")

        // Back online: a burst of reports retries both once, without their backoff.
        model.networkPathChanged(satisfied: true)
        model.networkPathChanged(satisfied: true)
        model.networkPathChanged(satisfied: true)
        try await eventually { !model.isLoading && model.offlineProviders.isEmpty }
        try await Task.sleep(nanoseconds: 250_000_000)
        let after = await FakeProviders.counts
        check(after[.claude] == (before[.claude] ?? 0) + 1 && after[.codex] == (before[.codex] ?? 0) + 1,
              "Coming back online didn't refresh each offline provider once")
        check(model.claudeError == nil && model.codexError == nil, "Errors stayed after reconnecting")
        await FakeProviders.setAvailable([.claude, .codex, .kimi])
    }

    @MainActor static func testRejectedKeys() async throws {
        await FakeProviders.reset()
        await FakeProviders.setAvailable([.deepseek, .zai])
        await FakeProviders.setError(.unauthorized, for: .deepseek)
        await FakeProviders.setError(.unauthorized, for: .zai)
        let model = UsageViewModel(startAutomatically: false)
        defer { model.stopAutoRefresh() }
        model.showDeepSeek = true
        model.showZai = true
        await model.refresh()
        check(model.deepseekError == "DeepSeek rejected this key or sign-in", "A rejected DeepSeek key read as an expired session")
        check(model.zaiError == "z.ai rejected this key", "A rejected z.ai key read as an expired session")
        await FakeProviders.setAvailable([.claude, .codex, .kimi])
    }

    static func testTerminalCommands() {
        let zai = "https://api.z.ai/api/anthropic"
        let cases: [(executable: String, arguments: [String], baseURL: String?, expected: DisplayProvider?)] = [
            ("/Users/a/.local/share/claude/versions/2.1.286", ["claude"], nil, .claude),
            ("/Users/a/.local/share/claude/versions/2.1.286", ["claude"], "https://api.anthropic.com", .claude),
            ("/Users/a/.cc-mirror/zai/native/claude", ["/Users/a/.cc-mirror/zai/native/claude"], zai, .zai),
            ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/claude"], "https://api.kimi.com/coding/", .kimi),
            ("/Users/a/.local/bin/claude", ["claude"], "https://api.deepseek.com/anthropic", .deepseek),
            ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/dsh"], nil, .deepseek),
            ("/Users/a/.local/bin/deepseek-tui", ["deepseek-tui"], nil, .deepseek),
            ("/Users/a/.local/bin/claude", ["claude"], "https://openrouter.ai/api", nil),
            ("/Users/a/.local/bin/claude", ["claude"], "https://api.notz.ai/anthropic", nil),
            ("/opt/homebrew/bin/node", ["node", "/Users/a/.local/bin/codex"], zai, .codex),
            ("/Users/a/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex", ["codex"], nil, .codex),
            ("/Users/a/.local/share/cursor-agent/versions/2026.09.18/node",
             ["/Users/a/.local/bin/agent", "--use-system-ca", "/Users/a/.local/share/cursor-agent/versions/2026.09.18/index.js"],
             nil, .cursor),
            ("/Users/a/.kimi-code/bin/kimi", ["kimi"], nil, .kimi),
            ("/usr/bin/python3", ["python3.13", "/Users/a/.local/bin/kimi-cli"], nil, .kimi),
            ("/Users/a/.grok/bin/grok", ["grok"], nil, .cursor),
            ("/bin/zsh", ["-zsh"], zai, nil),
            ("/usr/bin/vim", ["vim", "codex"], nil, nil),
            ("/opt/homebrew/bin/node", ["node", "/Users/a/code/server.js"], nil, nil)
        ]
        for item in cases {
            let provider = TerminalAgentDetector.provider(
                executable: item.executable, arguments: item.arguments, baseURL: item.baseURL
            )
            check(provider == item.expected, "Misread terminal command: \(item.arguments.joined(separator: " "))")
        }
    }

    /// Runs a stand-in CLI on a real pseudo-terminal, then reads it back from the process table.
    static func testTerminalSessionScan() async throws {
        let app = getpid()
        check(TerminalAgentDetector.isApplication(app) && !TerminalAgentDetector.isApplication(1),
              "Cannot tell an application from a system process")
        check(!TerminalAgentDetector.scan(app: app, isTerminal: false).hostsTerminals,
              "Found a terminal session before one started")

        guard let cli = TerminalStandIn(named: "claude", environment: ["ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic"])
        else { fatalError("No pseudo-terminal available") }
        defer { cli.stop() }

        var scan = TerminalAgentDetector.scan(app: app, isTerminal: false)
        for _ in 0..<200 where scan.provider != .zai {
            cli.type()
            try await Task.sleep(nanoseconds: 10_000_000)
            scan = TerminalAgentDetector.scan(app: app, isTerminal: false)
        }
        check(scan.provider == .zai && scan.hostsTerminals, "Missed the CLI running in this app's terminal session")
        // To any other terminal, the session belongs to this test application.
        cli.type()
        try await Task.sleep(nanoseconds: 10_000_000)
        let foreign = TerminalAgentDetector.scan(app: 1, isTerminal: true)
        check(foreign.provider != .zai && foreign.hostsTerminals, "Claimed another application's terminal session")
    }

    /// A keychain dialog must never hold up the caller, be stacked, or be raised again after a refusal.
    static func testKeychainTool() throws {
        // Stands in for /usr/bin/security: answers at once, or only after the
        // user has dealt with a dialog. That takes answerDialog, not time, so a
        // slow start on a busy Mac decides nothing. A dialog nobody answers closes
        // after 20 seconds or more, so waiting for one fails a check, not the run.
        let stub = FileManager.default.temporaryDirectory.appendingPathComponent("usagebar-security-\(getpid())")
        let answered = stub.path + ".answered"
        try """
        #!/bin/sh
        dialog() {
            i=0
            until [ -e "$0.answered" ] || [ $((i += 1)) -gt 2000 ]; do sleep 0.01; done
            rm -f "$0.answered"
        }
        case "$3" in
            trusted) echo " secret " ;;
            missing) exit 44 ;;
            allowed) dialog; echo later ;;
            refused) dialog; exit 128 ;;
        esac
        """.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        defer { try? FileManager.default.removeItem(at: stub) }

        /// Returns once the stub has taken the answer, however late it started.
        func answerDialog() {
            FileManager.default.createFile(atPath: answered, contents: nil)
            for _ in 0..<3000 {
                guard FileManager.default.fileExists(atPath: answered) else { return }
                usleep(10_000)
            }
        }

        func answer(_ tool: KeychainTool, _ service: String, refreshing: Bool = false) -> String? {
            for _ in 0..<3000 {
                if refreshing { tool.reset() }
                if let password = tool.password(service: service, account: "me") { return password }
                usleep(10_000)
            }
            return nil
        }

        // A read that needs no dialog ends before this patience does, so it only
        // limits a failure and a slow start can't turn the read into a dialog.
        let patient = KeychainTool(executable: stub.path, patience: 60)
        check(patient.password(service: "trusted", account: "me") == "secret", "Trusted read failed")
        check(patient.password(service: "missing", account: "") == nil, "Read an item that does not exist")
        check(patient.password(service: "trusted", account: "") == "secret", "A missing item counted as a refusal")

        let tool = KeychainTool(executable: stub.path, patience: 0.3)
        let asked = Date()
        check(tool.password(service: "allowed", account: "me") == nil, "Read a secret before it was allowed")
        check(Date().timeIntervalSince(asked) < 10, "Waited for the keychain dialog")
        check(tool.password(service: "trusted", account: "me") == nil, "Stacked a second dialog")
        answerDialog()
        check(answer(tool, "allowed") == "later", "Lost the answer to the dialog")

        check(tool.password(service: "refused", account: "me") == nil, "Read a secret before it was allowed")
        answerDialog()
        // Nothing shows when the tool sees the refusal, so keep asking past that
        // point, and refresh on every read in case it is later still.
        for _ in 0..<100 {
            check(tool.password(service: "trusted", account: "me") == nil, "Asked again after a refusal")
            usleep(10_000)
        }
        check(answer(tool, "trusted", refreshing: true) == "secret", "Refresh could not ask again")
    }

    /// Overlapping and repeated requests must never reach a session that was already closed.
    static func testProviderHTTP() async {
        // Nothing listens on this port, so every request fails without leaving the Mac.
        let request = URLRequest(url: URL(string: "https://127.0.0.1:9/")!)
        for _ in 0..<2 {
            await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<4 {
                    group.addTask { (try? await ProviderHTTP.data(for: request, timeout: 2)) == nil }
                }
                for await failed in group {
                    check(failed, "Reached a server that should not exist")
                }
            }
        }
    }
}
