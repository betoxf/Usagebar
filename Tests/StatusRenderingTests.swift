import AppKit

// The runner joins this file with the two controllers so these test extensions can
// inspect private state without adding test-only accessors to the shipped app.
extension UsageViewModel {
    fileprivate func useRenderingFixtures(_ providers: Set<DisplayProvider>) {
        availableProviders = providers
        claudeAuthSource = .oauth
        for provider in providers {
            refreshStates[provider, default: .init()].succeeded(at: Date())
        }
    }

    fileprivate func useSignInFixture(_ providers: Set<DisplayProvider>) {
        needsSignIn = providers
    }

    fileprivate func useRenewalFixture(_ providers: Set<DisplayProvider>) {
        renewalPending = providers
    }

    fileprivate func useOfflineFixture(_ providers: Set<DisplayProvider>) {
        offlineProviders = providers
    }
}

extension AppDelegate {
    fileprivate func verifyRendering(output: URL?) throws {
        setupStatusItem()
        setupMenu()
        defer { NSStatusBar.system.removeStatusItem(statusItem) }
        viewModel.stopAutoRefresh()
        viewModel.followActiveApp = false
        viewModel.showClaude = true
        viewModel.showCodex = true
        viewModel.showCursor = false
        viewModel.showKimi = false
        viewModel.showZai = false
        viewModel.showIcon = true
        viewModel.showOnly5hr = false
        viewModel.showOnlyWeekly = false
        viewModel.usageData = UsageData(fiveHourUsed: 23, weeklyUsed: 67)
        viewModel.codexUsageData = CodexUsageData(primaryUsedPercent: 34, secondaryUsedPercent: 72)

        for providers: Set<DisplayProvider> in [[], [.claude], [.codex], [.claude, .codex]] {
            viewModel.useRenderingFixtures(providers)
            menuWillOpen(menu)
            if providers.isEmpty {
                precondition(menu.items.contains { $0.title == "Set Up Usagebar…" })
            } else {
                precondition(menu.items.contains { $0.title == "Refresh" })
                let updates = menu.items.first { $0.title == "Last Updates" }?.submenu
                precondition(updates?.numberOfItems == providers.count)
                precondition(menu.items.contains { $0.title == "Connections…" })
            }
            menuDidClose(menu)
            let firstItem = menu.items.first
            rebuildMenu()
            precondition(menu.items.first === firstItem, "Closed menu rebuilt")
        }

        viewModel.useRenderingFixtures([])
        showSetupStatus()
        precondition(statusItem.button?.image?.isTemplate == true, "Setup status ignored the menu bar's appearance")
        precondition(ProviderSignIn.terminal(executable: "/a b/it's", arguments: ["login"]).command == "'/a b/it'\\''s' 'login'",
                     "Login command was not quoted for the shell")
        verifySetupModel()
        statusBarClicked(isRightClick: false)
        precondition(setupWindow?.isVisible == true, "A click with nothing connected did not open setup")
        setupWindow?.close()
        precondition(setupWindow == nil, "Closing setup left it watching for sign-ins")
        if let output {
            try renderSetup(to: output)
        }

        verifyPlanNames()
        verifyCursorOutage()
        verifyDeepSeek()
        verifyQwen()
        verifyAntigravity()

        viewModel.useRenderingFixtures([.claude, .codex])
        let sheet = NSImage(size: NSSize(width: 740, height: 240))
        for (row, appearance) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            statusItem.button?.appearance = NSAppearance(named: appearance)
            currentProvider = .claude
            updateStatusImage()
            let first = statusItem.button!.image!
            updateStatusImage()
            precondition(statusItem.button?.image === first, "Unchanged status image rebuilt")
            currentProvider = .codex
            updateStatusImage()
            currentProvider = .claude
            updateStatusImage()
            precondition(statusItem.button?.image === first, "Provider cache missed on return")
            viewModel.usageData.fiveHourUsed? += 1
            updateStatusImage()
            precondition(statusItem.button?.image !== first, "Changed usage kept the old image")

            let light = row == 0
            var previews: [NSImage] = []
            for provider in DisplayProvider.displayOrder {
                let (image, width) = createProviderImage(for: provider)
                precondition(width > 0 && image.size.width == width && image.size.height > 0)
                previews.append(image)
            }
            sheet.lockFocus()
            (light ? NSColor.white : NSColor(white: 0.12, alpha: 1)).setFill()
            NSRect(x: 0, y: row * 120, width: 740, height: 120).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: light ? NSColor.black : NSColor.white
            ]
            NSAttributedString(string: light ? "Light appearance" : "Dark appearance", attributes: attrs)
                .draw(at: NSPoint(x: 12, y: row * 120 + 90))
            for (column, image) in previews.enumerated() {
                image.draw(at: NSPoint(x: 12 + column * 90, y: row * 120 + 40), from: .zero, operation: .sourceOver, fraction: 1)
            }
            sheet.unlockFocus()
        }
        currentProvider = .codex
        viewModel.codexUsageData.primaryWindowSeconds = 7 * 24 * 3600
        updateStatusImage()
        precondition(statusItem.button?.image?.size.width == 50, "Weekly Codex window duplicated")

        // A Claude plan without a 5-hour window shows the weekly value alone.
        currentProvider = .claude
        viewModel.showOnly5hr = true
        viewModel.usageData = UsageData(weeklyUsed: 29)
        updateStatusImage()
        precondition(statusItem.button?.image?.size.width == 50, "Claude kept a slot for a 5-hour window it lacks")
        precondition(panelCards().first { $0.provider == .claude }?.rows.map(\.label) == ["7d"],
                     "Claude showed a 5-hour window it lacks")
        viewModel.showOnly5hr = false
        viewModel.usageData.fiveHourUsed = 0
        updateStatusImage()
        precondition(statusItem.button?.image?.size.width == 80, "An unused 5-hour window was hidden")
        precondition(panelCards().first { $0.provider == .claude }?.rows.map(\.label) == ["5h", "7d"],
                     "An unused 5-hour window was hidden")

        // Follow Active App keeps the last AI tool on screen instead of the saved pick.
        viewModel.followActiveApp = true
        viewModel.animationInterval = 0
        preferredProvider = .codex
        setFocus(.claude)
        precondition(currentProvider == .claude, "AI app in front was not shown")
        follow(.current)
        precondition(focusProvider == nil && currentProvider == .claude, "Leaving an AI app changed the provider")

        // A CLI in the frontmost app's terminal is followed, here in this test's own.
        guard let cli = TerminalStandIn(named: "codex") else { preconditionFailure("No pseudo-terminal available") }
        defer { cli.stop() }
        for _ in 0..<200 where TerminalAgentDetector.scan(app: getpid(), isTerminal: false).provider != .codex {
            cli.type()
            usleep(10_000)
        }
        follow(.current)
        for _ in 0..<100 where focusProvider != .codex {
            cli.type()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        precondition(focusProvider == .codex && currentProvider == .codex, "Terminal CLI was not followed")
        currentProvider = .claude
        resumeTerminalWatch()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        precondition(currentProvider == .claude, "Resuming the watch overrode a manual pick")
        terminalSessionChanged(to: nil)
        precondition(focusProvider == nil && currentProvider == .claude, "A CLI that ended moved the provider")

        viewModel.followActiveApp = false
        follow(.current)
        precondition(terminalWatch == nil, "Watching continued with Follow Active App off")
        if let output, let tiff = sheet.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try png.write(to: output)
        }
    }

    private func verifyQwen() {
        // The gateway nests the usage document as a JSON string.
        let inner = #"{"success":true,"data":{"per5HourPercentage":0.123,"per5HourResetTime":1784813220000,"per1WeekPercentage":0.5,"per1WeekResetTime":1785234900000}}"#
        let wrapped = try! JSONSerialization.data(withJSONObject: ["code": "200", "data": ["DataV2": ["data": inner]]])
        let usage = QwenAPIService.parseUsage(wrapped)
        precondition(usage?.fiveHourUsedPercent == 12 && usage?.weeklyUsedPercent == 50, "Qwen usage ratios misread")
        precondition(usage?.fiveHourResetAt == Date(timeIntervalSince1970: 1784813220), "Qwen reset time misread")
        precondition(usage?.longLabel == "7d" && usage?.longIsMonthly == false, "Qwen weekly window mislabeled")

        let monthly = QwenAPIService.parseUsage(Data(#"{"data":{"per1MonthPercentage":"0.9"}}"#.utf8))
        precondition(monthly?.longUsedPercent == 90 && monthly?.longIsMonthly == true, "Qwen monthly-only plan misread")
        precondition(QwenAPIService.parseUsage(Data(#"{"code":"NotLogined"}"#.utf8)) == nil, "Qwen error read as usage")
        precondition(QwenAPIService.isSignedOut(Data(#"{"code":"NotLogined"}"#.utf8)), "Qwen sign-out not noticed")

        let plan = Data(#"{"data":{"DataV2":{"data":"{\"data\":{\"specCode\":\"standard\",\"status\":\"VALID\"}}"}}}"#.utf8)
        precondition(QwenAPIService.parsePlanName(plan) == "Standard", "Qwen plan misread")
        precondition(QwenAPIService.extractSecToken(fromHTML: #"window.ALIYUN = {"secToken":"abc123"};"#) == "abc123",
                     "Qwen sec_token not found in the page")
        precondition(QwenAPIService.cookieValue(named: "cna", in: "a=1; cna=xyz; b=2") == "xyz", "Qwen cookie misread")
        precondition(TerminalAgentDetector.provider(
            executable: "/usr/local/bin/claude", arguments: ["claude"],
            baseURL: "https://token-plan.maas.qwencloudapi.com/apps/anthropic/v1"
        ) == .qwen, "Claude Code on the Qwen gateway not attributed to Qwen")
    }

    private func verifyAntigravity() {
        // Zero is a protobuf default, so an exhausted bucket has no fraction.
        let summary = Data(#"""
        {"response":{"groups":[
          {"displayName":"Gemini Models","buckets":[{"window":"weekly","remainingFraction":0.25,"resetTime":"2030-01-08T06:15:54Z"}]},
          {"displayName":"Claude Models","buckets":[{"window":"weekly","resetTime":"2030-01-08T06:15:54.120Z"},{"window":"weekly"}]}
        ]}}
        """#.utf8)
        let usage = AntigravityAPIService.parseQuotaSummary(summary)
        precondition(usage?.quotas.map(\.usedPercent) == [75, 100], "Antigravity buckets misread")
        precondition(usage?.quotas.first?.resetAt == ISO8601DateFormatter().date(from: "2030-01-08T06:15:54Z"), "Antigravity reset misread")
        precondition(usage?.usedPercent == 100 && usage?.statusLabel == "W", "Antigravity menu bar shows the wrong limit")
        precondition(AntigravityAPIService.parseQuotaSummary(Data(#"{"response":{}}"#.utf8)) == nil, "Empty Antigravity summary read as usage")

        let status = Data(#"{"userStatus":{"userTier":{"id":"g1-pro-tier","name":"Antigravity"}}}"#.utf8)
        precondition(AntigravityAPIService.parsePlanName(status) == "Google AI Pro", "Antigravity plan misread")
        let daemon = Data(#"{"pid":123,"httpsPort":1,"httpPort":61375,"lsVersion":"2","csrfToken":"t"}"#.utf8)
        let parsed = AntigravityAPIService.parseDaemonFile(daemon)
        precondition(parsed?.0.port == 61375 && parsed?.1 == 123, "Antigravity daemon file misread")
        precondition(AntigravityAPIService.parseDaemonFile(Data(#"{"pid":123,"httpPort":61375}"#.utf8)) == nil,
                     "Antigravity daemon file without a token accepted")

        let saved = AntigravityUsageData(quotas: [AntigravityQuota(group: "G", window: "weekly", usedPercent: 5, resetAt: Date(timeIntervalSinceNow: -1))])
        precondition(saved.unexpired() == nil, "A reading past its reset was kept")
        precondition(usage?.unexpired() != nil, "A current reading was dropped")

        viewModel.useRenderingFixtures([.antigravity])
        viewModel.showAntigravity = true
        viewModel.antigravityUsageData = usage ?? .placeholder
        var card = panelCards().first { $0.provider == .antigravity }
        precondition(card?.rows.map(\.label) == ["Gemini 7d", "Claude 7d"], "Antigravity groups not named apart")
        let multipleWindows = Data(#"""
        {"response":{"groups":[
          {"displayName":"Gemini Models","buckets":[{"window":"weekly","remainingFraction":0.1},{"window":"5h","remainingFraction":0.8}]},
          {"displayName":"Claude and GPT models","buckets":[{"window":"weekly","remainingFraction":0.7},{"window":"5h","remainingFraction":1}]}
        ]}}
        """#.utf8)
        viewModel.antigravityUsageData = AntigravityAPIService.parseQuotaSummary(multipleWindows) ?? .placeholder
        let rows = panelCard(for: .antigravity)?.rows ?? []
        precondition(rows.map(\.label) == ["Gemini 7d", "Gemini 5h", "Claude/GPT 7d", "Claude/GPT 5h"])
        precondition(Set(rows.map(\.id)).count == 4, "SwiftUI can reuse a different Antigravity limit's reading")
        precondition(rows.map(\.percent) == [90, 20, 30, 0])

        // Hiding Claude and GPT leaves the menu bar on Gemini too, and is saved.
        precondition(panelCard(for: .antigravity)?.extraRows == UsagePanelExtraRows(name: "Claude/GPT", isShown: true))
        viewModel.antigravityUsageData = usage ?? .placeholder
        configurePanelActions()
        panelModel.onToggleExtraRows()
        card = panelCard(for: .antigravity)
        precondition(card?.rows.map(\.label) == ["Gemini 7d"] && card?.extraRows?.isShown == false, "Hidden Antigravity limits still shown")
        precondition(shownAntigravityUsage.usedPercent == 75, "Menu bar shows a hidden Antigravity limit")
        precondition(UserDefaults.standard.object(forKey: "showAntigravityOtherModels") as? Bool == false, "Hidden Antigravity limits not remembered")
        viewModel.antigravityUsageData = AntigravityUsageData(quotas: [AntigravityQuota(group: "Claude Models", window: "weekly", usedPercent: 40)])
        card = panelCard(for: .antigravity)
        precondition(card?.rows.map(\.percent) == [40] && card?.extraRows == nil, "Antigravity's only limit was hidden")
        panelModel.onToggleExtraRows()
        precondition(viewModel.showAntigravityOtherModels)

        panelModel.isRefreshing = true
        panel.close()
        precondition(!panelModel.isRefreshing, "The refresh icon keeps animating in a closed panel")
        viewModel.antigravityError = AntigravityServiceError.closedMessage
        card = panelCards().first { $0.provider == .antigravity }
        precondition(card?.actionTitle == "Open Antigravity" && card?.note != nil, "Closed Antigravity gave no way to update")
        let (image, width) = createProviderImage(for: .antigravity)
        precondition(width == 50 && image.size.width == 50, "Antigravity status image has the wrong size")
        viewModel.antigravityError = nil
        viewModel.antigravityUsageData = .placeholder
        viewModel.showAntigravity = false
    }

    private func verifyDeepSeek() {
        let harness = """
        version: 1
        records:
          client-connection/browser-session:
            kind: grant
            payload:
              token: not-this-one
          deepseek-account-platform/default:
            kind: grant
            payload:
              version: 1
              token: account-token
              issuer: https://platform.deepseek.com
        """
        typealias Service = DeepSeekAPIService
        precondition(Service.credential(harness: harness, config: "") == .account("account-token"), "Harness's sign-in was missed")
        precondition(Service.credential(harness: "version: 1\nsecrets:\n  DEEPSEEK_API_KEY: sk-stored\n" + harness, config: "") == .apiKey("sk-stored"),
                     "A key saved in Harness lost to its sign-in")
        precondition(Service.credential(harness: harness, config: "api_key = \"sk-config\"\n") == .apiKey("sk-config"),
                     "The config file's key was missed")
        let foreign = harness.replacingOccurrences(of: "https://platform.deepseek.com", with: "https://deepseek.example.com")
        precondition(Service.credential(harness: foreign, config: "") == nil, "A private deployment's token would reach DeepSeek")
        precondition(Service.credential(harness: "", config: "") == nil, "A credential appeared from nothing")

        // Another provider's key must never reach DeepSeek.
        let grant = Service.Credential.account("account-token")
        for config in [
            "[providers.openrouter]\napi_key = \"sk-or\"\n",
            "provider = \"nvidia-nim\"\napi_key = \"sk-nim\"\n",
            "base_url = \"https://openrouter.ai/api/v1\"\napi_key = \"sk-or\"\n",
            "base_url = \"https://deepseek.com.example.net\"\napi_key = \"sk-or\"\n"
        ] {
            precondition(Service.credential(harness: harness, config: config) == grant, "Another provider's key would reach DeepSeek")
        }
        let inRecord = harness + "\n  other-plugin/key:\n    payload:\n      DEEPSEEK_API_KEY: sk-theirs\n"
        precondition(Service.credential(harness: inRecord, config: "") == grant, "Another plugin's record was read as Harness's key")
        precondition(Service.credential(harness: harness, config: "base_url = \"https://api.deepseek.com\"\napi_key = \"sk-ours\"\n") == .apiKey("sk-ours"),
                     "DeepSeek's own base URL hid the key")

        // Values are read as their format means them.
        precondition(Service.credential(harness: "", config: "api_key = \"sk-real\" # work\n") == .apiKey("sk-real"), "A comment joined the key")
        precondition(Service.credential(harness: "", config: "api_key = sk-bare # work\n") == .apiKey("sk-bare"), "A comment joined the key")
        for empty in ["null", "~", "\"\"", ">-"] {
            precondition(Service.credential(harness: "version: 1\nsecrets:\n  DEEPSEEK_API_KEY: \(empty)\n" + harness, config: "") == grant,
                         "An empty value was read as a key")
        }
        precondition(Service.credential(harness: harness.replacingOccurrences(of: "token: account-token", with: "token: >-"), config: "") == nil,
                     "A YAML marker was read as a token")

        func data(_ text: String) -> Data { Data(text.utf8) }
        let keyed = try? Service.parseBalance(data("""
        {"is_available": true, "balance_infos": [
          {"currency": "CNY", "total_balance": "0.00", "granted_balance": "0.00", "topped_up_balance": "0.00"},
          {"currency": "USD", "total_balance": "12.30", "granted_balance": "2.00", "topped_up_balance": "10.30"}
        ]}
        """))
        precondition(keyed?.isAvailable == true && keyed?.balanceText == "$12.30", "An empty currency hid the balance")
        precondition(keyed?.shownBalances.count == 1 && keyed?.shownBalances.first?.grantedText == "$2.00", "Granted credits were misread")

        let account = try? Service.parseAccountSummary(data("""
        {"code": 0, "msg": "", "data": {"biz_code": 0, "biz_data": {
          "normal_wallets": [{"currency": "USD", "balance": "5.0000000000000000"}, {"currency": "CNY", "balance": "0E-16"}],
          "bonus_wallets": [{"currency": "USD", "balance": "1.25"}]
        }}}
        """))
        precondition(account?.balanceText == "$6.25" && account?.shownBalances.first?.granted == 1.25, "Wallets were not added up")
        precondition(account?.isAvailable == true, "A funded account read as empty")
        let empty = try? Service.parseAccountSummary(data("""
        {"code": 0, "data": {"biz_code": 0, "biz_data": {"normal_wallets": [{"currency": "CNY", "balance": "0"}], "bonus_wallets": []}}}
        """))
        precondition(empty?.isAvailable == false && empty?.balanceText == "¥0.00", "An empty account looked funded")

        var rejected = false
        do { _ = try Service.parseAccountSummary(data("{\"code\": 40003}")) } catch APIError.unauthorized { rejected = true } catch {}
        precondition(rejected, "A rejected sign-in was not reported as one")
        precondition((try? Service.parseAccountSummary(data("{\"code\": 0, \"data\": {\"biz_code\": 5}}"))) == nil, "A failure became a balance")
        precondition((try? Service.parseBalance(data("{\"error\": {}}"))) == nil, "A failure became a balance")
        // A changed payload is a failure, which keeps the last amount on screen.
        precondition((try? Service.parseBalance(data("{\"balance_infos\": [{\"currency\": \"USD\", \"total_balance\": \"nan\"}]}"))) == nil,
                     "A malformed amount was shown")
        precondition((try? Service.parseBalance(data("{\"balance_infos\": [{\"currency\": \"USD\", \"total\": \"5.00\"}]}"))) == nil,
                     "A renamed field read as an empty balance")
        precondition((try? Service.parseAccountSummary(data("""
        {"code": 0, "data": {"biz_code": 0, "biz_data": {"normal_wallets": [{"currency": "USD", "amount": "5"}], "bonus_wallets": []}}}
        """))) == nil, "A renamed wallet field read as an empty balance")

        // A dialog here would hang the run, so this also proves the rows open in place.
        _ = setupModel.update(available: [])
        connect(.deepseek)
        precondition(setupModel.enteringKeyFor == .deepseek, "Add Key did not open DeepSeek's row")
        connect(.zai)
        precondition(setupModel.enteringKeyFor == .zai, "Add Key did not move to z.ai's row")
        connect(.zai)
        precondition(setupModel.enteringKeyFor == nil, "Add Key did not close z.ai's row")
        setupModel.enteringKeyFor = .deepseek
        setupModel.reset()
        precondition(setupModel.enteringKeyFor == nil, "A row stayed open after setup closed")

        viewModel.useRenderingFixtures([.deepseek])
        viewModel.showDeepSeek = true
        menuWillOpen(menu)
        precondition(!menu.items.contains { $0.title.hasPrefix("Forget Saved") || $0.title.hasPrefix("Sign Out") },
                     "Sign-outs belong in Connections")
        menuDidClose(menu)

        viewModel.deepseekUsageData = keyed ?? .placeholder
        var row = panelCards().first { $0.provider == .deepseek }?.rows.first
        precondition(row?.amount == "$12.30" && row?.resetText == "$2.00 granted", "The card hid the amount left")
        viewModel.deepseekUsageData = .placeholder
        viewModel.deepseekError = "Failed"
        row = panelCards().first { $0.provider == .deepseek }?.rows.first
        precondition(row?.amount == "--", "A failed reading read as an empty balance")
        precondition(panelCards().first { $0.provider == .deepseek }?.actionTitle == "DeepSeek Setup…", "A rejected key had no way to be replaced")
        viewModel.deepseekError = nil
        viewModel.deepseekUsageData = empty ?? .placeholder
        precondition(panelCards().first { $0.provider == .deepseek }?.message == "Balance too low for API calls", "An empty balance went unmentioned")

        viewModel.deepseekUsageData = DeepSeekUsageData(balances: [DeepSeekBalance(currency: "CNY", total: 123_456.78, granted: 0)])
        let (image, width) = createProviderImage(for: .deepseek)
        precondition(width > 50 && image.size.width == width, "A large balance was clipped")
        viewModel.deepseekUsageData = .placeholder
        viewModel.showDeepSeek = false
    }

    private func verifyCursorOutage() {
        let now = Date()
        let saved = CursorWeeklyReading(percent: 100, resetAt: now.addingTimeInterval(3600))
        func usage(_ weekly: CursorWeeklyUsage, saved: CursorWeeklyReading?, at time: Date) -> CursorUsageData {
            var usage = CursorUsageData()
            usage.apply(weekly, saved: saved, now: time)
            return usage
        }

        let outage = usage(.unavailable, saved: saved, at: now)
        precondition(outage.usedPercent == 100 && outage.windowLabel == "W" && outage.weeklyIsStale,
                     "An outage replaced the weekly reading with the month's")
        let afterReset = usage(.unavailable, saved: saved, at: now.addingTimeInterval(7200))
        precondition(afterReset.usedPercent == 0 && afterReset.windowLabel == "M" && afterReset.weeklyIsStale,
                     "A weekly reading outlived its reset")
        let monthlyPlan = usage(.unavailable, saved: nil, at: now)
        precondition(monthlyPlan.windowLabel == "M" && !monthlyPlan.weeklyIsStale, "A plan without a weekly allowance was flagged")
        let live = usage(.reading(saved), saved: nil, at: now)
        precondition(live.usedPercent == 100 && live.windowLabel == "W" && !live.weeklyIsStale, "A live weekly reading was missed")
        let noneNow = usage(.noAllowance, saved: saved, at: now)
        precondition(noneNow.windowLabel == "M" && !noneNow.weeklyIsStale, "A plan that lost its allowance kept the old reading")

        viewModel.useRenderingFixtures([.cursor])
        viewModel.showCursor = true
        viewModel.cursorUsageData = outage
        precondition(panelCards().first { $0.provider == .cursor }?.message == "Couldn't refresh weekly usage",
                     "A stale weekly reading looked current")
        viewModel.cursorUsageData = live
        precondition(panelCards().first { $0.provider == .cursor }?.message == nil, "A current reading was flagged")
        viewModel.cursorUsageData = .placeholder
        viewModel.showCursor = false
    }

    private func verifyPlanNames() {
        func plan(_ type: String?, _ tier: String?) -> String? {
            ClaudeOAuthService.OAuthCredentials(accessToken: "", scopes: [], subscriptionType: type, rateLimitTier: tier).planName
        }
        precondition(plan("max", "default_claude_max_20x") == "Ultra", "Claude's 20x tier was not shown as Ultra")
        precondition(plan("max", "default_claude_max_5x") == "Max" && plan("max", nil) == "Max", "Claude's Max plan was misread")
        precondition(plan("ultra", nil) == "Ultra", "A stored Ultra plan was misread")
        precondition(plan("pro", nil) == "Pro" && plan("team", "default_claude_max_5x") == "Team", "Claude's plan was misread")
        precondition(plan(nil, "default_claude_max_5x") == nil, "A tier without a plan was shown")

        precondition(displayPlanName("pro_plus") == "Pro Plus", "A plan id was left unreadable")
        precondition(displayPlanName("GLM Coding Pro") == "GLM Coding Pro", "A readable plan name was changed")
        var codex = CodexUsageData()
        precondition(codex.planName.isEmpty, "An unknown Codex plan was shown")
        codex.planType = "prolite"
        precondition(codex.planName == "Pro Lite", "Codex's plan read as one word")

        viewModel.useRenderingFixtures([.claude])
        viewModel.usageData.planName = "Ultra"
        precondition(panelCards().first { $0.provider == .claude }?.detail == "Ultra", "Claude's card hid its plan")
        viewModel.usageData.planName = nil
        precondition(panelCards().first { $0.provider == .claude }?.detail == "via OAuth", "Claude's card lost its fallback")
    }

    private func verifySetupModel() {
        let model = SetupModel()
        let start = Date()
        _ = model.update(available: [], now: start)
        precondition(model.signIns.count == DisplayProvider.allCases.count, "A provider had no way to connect")
        model.startConnecting(.claude)
        model.startConnecting(.codex)
        precondition(model.update(available: [.claude], now: start) == [.claude], "A finished sign-in was missed")
        precondition(model.connecting.keys.contains(.codex) && model.signIns[.claude] == nil, "Row states drifted")
        precondition(model.update(available: [.claude], now: start.addingTimeInterval(601)).isEmpty, "A timeout counted as a sign-in")
        precondition(model.connecting.isEmpty, "An abandoned sign-in was watched forever")
    }

    /// Saves the setup window beside the status preview, signed out and connected.
    private func renderSetup(to output: URL) throws {
        if let tiff = statusItem.button?.image?.tiffRepresentation {
            try NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?
                .write(to: output.deletingPathExtension().appendingPathExtension("setup-status.png"))
        }
        loadProviderMarks()
        setupModel.cursorMarks = panelModel.cursorMarks
        setupModel.zcodeMark = panelModel.zcodeMark
        _ = setupModel.update(available: [])
        for (name, providers, appearance) in [
            ("setup-light", Set<DisplayProvider>(), NSAppearance.Name.aqua),
            ("setup-dark", [.claude], .darkAqua)
        ] {
            viewModel.useRenderingFixtures(providers)
            let view = NSHostingView(rootView: SetupView(viewModel: viewModel, model: setupModel)
                .background(Color(nsColor: .windowBackgroundColor)))
            view.appearance = NSAppearance(named: appearance)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = output.deletingPathExtension().appendingPathExtension("\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }

        viewModel.useRenderingFixtures([.claude, .codex, .deepseek])
        viewModel.showDeepSeek = true
        isPanelOpen = true
        updatePanel()
        for (name, appearance) in [("panel-light", NSAppearance.Name.aqua), ("panel-dark", .darkAqua)] {
            let view = NSHostingView(rootView: UsagePanelView(model: panelModel))
            view.appearance = NSAppearance(named: appearance)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = output.deletingPathExtension().appendingPathExtension("\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }

        // Claude Code's sign-in expired: the card says so and offers its login.
        viewModel.useSignInFixture([.claude])
        viewModel.claudeError = APIError.cliSignInExpired(tool: "Claude Code").errorDescription
        updatePanel()
        let claudeCard = panelModel.cards.first { $0.provider == .claude }
        precondition(claudeCard?.actionTitle == "Sign In Again", "An expired Claude sign-in had no button")
        precondition(claudeCard?.actionDetail == "claude auth login", "The Claude login command drifted")
        for (name, appearance) in [("panel-signin-light", NSAppearance.Name.aqua), ("panel-signin-dark", .darkAqua)] {
            let view = NSHostingView(rootView: UsagePanelView(model: panelModel))
            view.appearance = NSAppearance(named: appearance)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = output.deletingPathExtension().appendingPathExtension("\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }

        // Sign In Again waits for the login script to delete itself, then retries.
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("usagebar-signin-\(UUID().uuidString).command")
        try Data().write(to: script)
        watchSignIn(.claude, script: script)
        let waiting = panelModel.cards.first { $0.provider == .claude }
        precondition(signInWatches[.claude] != nil, "Sign In Again started no watch")
        precondition(waiting?.note?.hasPrefix("Finish in Terminal") == true, "The card hid the running login")
        precondition(waiting?.actionTitle == "Sign In Again", "A running login left no way to start again")
        for (name, appearance) in [("panel-signin-waiting-light", NSAppearance.Name.aqua)] {
            let view = NSHostingView(rootView: UsagePanelView(model: panelModel))
            view.appearance = NSAppearance(named: appearance)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = output.deletingPathExtension().appendingPathExtension("\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        try FileManager.default.removeItem(at: script)
        let deadline = Date().addingTimeInterval(2)
        while signInWatches[.claude] != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(signInWatches[.claude] == nil, "The finished login was never noticed")
        let after = panelModel.cards.first { $0.provider == .claude }
        precondition(after?.note?.hasPrefix("Showing the last reading") == true, "The card kept waiting after the login")

        // Codex gets the same card with its own login.
        viewModel.useSignInFixture([.codex])
        viewModel.claudeError = nil
        viewModel.codexError = APIError.cliSignInExpired(tool: "Codex").errorDescription
        updatePanel()
        let codexCard = panelModel.cards.first { $0.provider == .codex }
        precondition(codexCard?.message == "Codex sign-in expired", "An expired Codex sign-in read wrong")
        precondition(codexCard?.actionDetail == "codex login", "The Codex login command drifted")
        precondition(panelModel.cards.first { $0.provider == .claude }?.actionTitle == nil, "Claude kept a stale button")

        // Cursor Agent and the Kimi Code CLI get the same card with their logins.
        let connected = viewModel.availableProviders
        viewModel.showCursor = true
        viewModel.showKimi = true
        viewModel.useRenderingFixtures(connected.union([.cursor, .kimi]))
        viewModel.useSignInFixture([.cursor, .kimi])
        viewModel.codexError = nil
        updatePanel()
        let cursorCard = panelModel.cards.first { $0.provider == .cursor }
        precondition(cursorCard?.message == "Cursor sign-in expired", "An expired Cursor sign-in read wrong")
        precondition(cursorCard?.actionTitle == "Sign In Again", "An expired Cursor sign-in had no button")
        precondition(cursorCard?.actionDetail == "cursor-agent login", "The Cursor login command drifted")
        let kimiCard = panelModel.cards.first { $0.provider == .kimi }
        precondition(kimiCard?.actionTitle == "Sign In Again", "An expired Kimi Code sign-in had no button")
        precondition(kimiCard?.actionDetail == "kimi login", "The Kimi Code login command drifted")
        viewModel.showCursor = false
        viewModel.showKimi = false
        viewModel.useRenderingFixtures(connected)

        viewModel.useSignInFixture([])

        // A lapsed access token waits for Claude Code instead of asking for a login.
        viewModel.useRenewalFixture([.claude])
        viewModel.claudeError = APIError.cliRenewalPending(tool: "Claude Code").errorDescription
        updatePanel()
        let renewing = panelModel.cards.first { $0.provider == .claude }
        precondition(renewing?.message == "Waiting for Claude Code to renew its sign-in", "The renewal card read wrong")
        precondition(renewing?.actionTitle == nil, "A lapsed access token offered a new login")
        for (name, appearance) in [("panel-renewing-light", NSAppearance.Name.aqua)] {
            let view = NSHostingView(rootView: UsagePanelView(model: panelModel))
            view.appearance = NSAppearance(named: appearance)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = output.deletingPathExtension().appendingPathExtension("\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        viewModel.useRenewalFixture([])
        viewModel.claudeError = nil

        // Offline: one notice above the cards instead of an error on each.
        viewModel.useOfflineFixture([.claude, .codex])
        viewModel.claudeError = "The Internet connection appears to be offline."
        viewModel.codexError = "The Internet connection appears to be offline."
        updatePanel()
        precondition(panelModel.offlineNotice?.title == "No internet connection", "Offline showed no notice")
        precondition(panelModel.cards.allSatisfy { $0.message == nil && $0.actionTitle == nil },
                     "Each card repeated the offline error")
        for (name, appearance) in [("panel-offline-light", NSAppearance.Name.aqua), ("panel-offline-dark", .darkAqua)] {
            let view = NSHostingView(rootView: UsagePanelView(model: panelModel))
            view.appearance = NSAppearance(named: appearance)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = output.deletingPathExtension().appendingPathExtension("\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        viewModel.useOfflineFixture([])
        viewModel.claudeError = nil
        viewModel.codexError = nil
        updatePanel()
        precondition(panelModel.offlineNotice == nil, "The offline notice outlived the outage")

        // Reordering panel cards updates card order, menu-bar rotation order, and preserves hidden providers.
        precondition(panelModel.cards.map(\.provider) == [.claude, .codex, .deepseek], "Unexpected default panel card order")
        panelModel.reorderingOrder = [.deepseek, .claude, .codex]
        updatePanel()
        precondition(panelModel.cards.map(\.provider) == [.deepseek, .claude, .codex], "Live drag order was overwritten by panel refresh")
        panelModel.reorderingOrder = nil
        panelModel.onReorder([.deepseek, .codex, .claude])
        precondition(panelModel.cards.map(\.provider) == [.deepseek, .codex, .claude], "Reordered panel cards did not persist")
        precondition(displayableProviders() == [.deepseek, .codex, .claude], "Rotation order did not follow reordered providers")
        precondition(providerAfter(.deepseek) == .codex && providerAfter(.codex) == .claude, "Cycling skipped custom order")
        precondition(viewModel.providerOrder == [.deepseek, .codex, .cursor, .kimi, .zai, .claude, .qwen, .antigravity],
                     "Hidden providers shifted during visible reorder: \(viewModel.providerOrder)")
        // Reset back to default order for subsequent assertions.
        viewModel.providerOrder = DisplayProvider.displayOrder
        updatePanel()
        isPanelOpen = false

        // Either click opens the panel and leaves the bar on its provider.
        let shown = currentProvider
        statusBarClicked(isRightClick: true)
        precondition(currentProvider == shown, "A right click switched providers")
        precondition(panel.isVisible, "A right click didn't open the panel")
        statusBarClicked(isRightClick: true)
        precondition(!panel.isVisible, "A second right click didn't close the panel")
        statusBarClicked(isRightClick: false)
        precondition(panel.isVisible, "A left click didn't open the panel")
        statusBarClicked(isRightClick: false)
        precondition(!panel.isVisible, "A second left click didn't close the panel")
        precondition(currentProvider == shown, "A click switched providers")
        isPanelOpen = false
    }
}

nonisolated final class AskCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    func count(is expected: Int) -> Bool { lock.withLock { count == expected } }
}

/// A CLI that answers without renewing (an unavailable command, a failed
/// request) must not hold the long cooldown; only a fresh reread does.
@MainActor func verifyCLIRenewalCooldowns() {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        let renewal = CLIRenewal.codex
        let start = Date()
        await renewal.setAsk { true }
        var reread = 0
        var fresh = await renewal.renew(now: start) { reread += 1; return false }
        precondition(!fresh && reread == 1, "A CLI that answered without renewing counted as renewed")
        fresh = await renewal.renew(now: start.addingTimeInterval(5)) { reread += 1; return true }
        precondition(!fresh && reread == 1, "A failed renewal was retried inside its cooldown")
        fresh = await renewal.renew(now: start.addingTimeInterval(CLIRenewal.failedCooldown + 1)) { reread += 1; return true }
        precondition(fresh && reread == 2, "A renewal after the short cooldown didn't run")
        fresh = await renewal.renew(now: start.addingTimeInterval(CLIRenewal.failedCooldown + 60)) { reread += 1; return true }
        precondition(!fresh && reread == 2, "A renewed sign-in was asked again within five minutes")
        await renewal.setAsk { false }
        fresh = await renewal.renew(now: start.addingTimeInterval(CLIRenewal.renewedCooldown + 1)) { reread += 1; return true }
        precondition(!fresh && reread == 2, "Credentials were reread after the CLI failed")

        // Refreshes ask on their own, so failures back off, up to half an hour,
        // unless someone is looking.
        let claude = CLIRenewal.claude
        let asks = AskCounter()
        await claude.setAsk { asks.add(); return false }
        let base = Date()
        _ = await claude.renew(now: base) { true }
        _ = await claude.renew(now: base.addingTimeInterval(21)) { true }
        precondition(asks.count(is: 2), "A failed renewal wasn't tried again after 20 seconds")
        _ = await claude.renew(now: base.addingTimeInterval(30)) { true }
        precondition(asks.count(is: 2), "A second failure didn't double the backoff")
        _ = await claude.renew(now: base.addingTimeInterval(30), asked: true) { true }
        precondition(asks.count(is: 3), "Someone looking waited out the timer's backoff")
        _ = await claude.renew(now: base.addingTimeInterval(79)) { true }
        precondition(asks.count(is: 3), "A third failure didn't double the backoff again")
        for _ in 0..<8 { _ = await claude.renew(now: base.addingTimeInterval(100_000), asked: true) { true } }
        _ = await claude.renew(now: base.addingTimeInterval(CLIRenewal.longestFailedCooldown - 1)) { true }
        precondition(asks.count(is: 11), "The backoff ended before half an hour")
        _ = await claude.renew(now: base.addingTimeInterval(CLIRenewal.longestFailedCooldown + 1)) { true }
        precondition(asks.count(is: 12), "The backoff grew past half an hour")

        // Two refreshes at once share one run of the CLI.
        await claude.setAsk {
            asks.add()
            try? await Task.sleep(nanoseconds: 100_000_000)
            return true
        }
        let later = base.addingTimeInterval(100_000)
        async let first = claude.renew(now: later, asked: true) { true }
        async let second = claude.renew(now: later, asked: true) { true }
        let both = await (first, second)
        precondition(both.0 && both.1 && (asks.count(is: 13)), "Two refreshes ran the CLI twice or one didn't see the renewal")
        fresh = await claude.renew(now: Date(), asked: true) { true }
        precondition(!fresh && (asks.count(is: 13)), "A renewed sign-in was asked again right away")
        done.signal()
    }
    done.wait()
}

@main
struct StatusRenderingTests {
    @MainActor static func main() throws {
        TerminalStandIn.runIfRequested()
        guard Bundle.main.bundleIdentifier == "dev.usagebar.performance-tests" else {
            fatalError("Tests require their isolated preferences domain")
        }
        // A run that trapped leaves its preferences behind.
        UserDefaults.standard.removePersistentDomain(forName: "dev.usagebar.performance-tests")
        defer { UserDefaults.standard.removePersistentDomain(forName: "dev.usagebar.performance-tests") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = UsageViewModel(startAutomatically: false)
        let output = ProcessInfo.processInfo.environment["USAGEBAR_RENDER_OUTPUT"].map { URL(fileURLWithPath: $0) }
        try AppDelegate(viewModel: model).verifyRendering(output: output)
        verifyCLIRenewalCooldowns()
        print("PASS: CLI renewal cooldowns, DeepSeek credentials and balances, Qwen usage parsing, Antigravity quota parsing, Cursor outages, plan names, setup status and model, setup/Claude/Codex menus, closed-menu reuse, status image caching, light/dark rendering, Claude without a 5-hour window, focus following")
    }
}
