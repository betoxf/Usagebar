//
//  UsageViewModel.swift
//  JustaUsageBar
//

import Foundation
import Combine
import SwiftUI
import ServiceManagement
import Network

@MainActor
final class UsageViewModel: ObservableObject {
    static let shared = UsageViewModel()

    // MARK: - Claude Published Properties

    @Published var usageData: UsageData = .placeholder
    @Published var claudeAuthSource: ClaudeAuthSource = .none
    @Published var claudeError: String?

    // MARK: - Codex Published Properties

    @Published var codexUsageData: CodexUsageData = .placeholder
    @Published var codexError: String?

    /// CLIs whose own sign-in has expired; only that CLI's login can renew it.
    @Published private(set) var needsSignIn: Set<DisplayProvider> = []

    /// CLIs whose short-lived access token lapsed while their sign-in still
    /// works, and that couldn't renew it when asked. Usagebar keeps asking
    /// Claude Code and Codex as it refreshes; no login is needed.
    @Published private(set) var renewalPending: Set<DisplayProvider> = []

    /// Providers whose last request couldn't reach the internet. While any are
    /// listed, a path monitor waits for the network to come back.
    @Published private(set) var offlineProviders: Set<DisplayProvider> = [] {
        didSet { if offlineProviders.isEmpty { stopWatchingNetwork() } }
    }

    // MARK: - Cursor Published Properties

    @Published var cursorUsageData: CursorUsageData = .placeholder
    @Published var cursorError: String?

    // MARK: - Zai Published Properties

    @Published var zaiUsageData: ZaiUsageData = .placeholder
    @Published var zaiError: String?

    // MARK: - Kimi Published Properties

    @Published var kimiUsageData: KimiUsageData = .placeholder
    @Published var kimiAuthSource: KimiAuthSource = .none
    @Published var kimiError: String?

    // MARK: - DeepSeek Published Properties

    @Published var deepseekUsageData: DeepSeekUsageData = .placeholder
    @Published var deepseekError: String?

    // MARK: - Qwen Published Properties

    @Published var qwenUsageData: QwenUsageData = .placeholder
    @Published var qwenError: String?

    // MARK: - Antigravity Published Properties

    @Published var antigravityUsageData: AntigravityUsageData = .placeholder
    @Published var antigravityError: String?

    // MARK: - General

    @Published var isLoading: Bool = false
    @Published var error: String?
    @Published var lastUpdated: Date?
    @Published var refreshInterval: TimeInterval = 120

    // MARK: - Display Settings (persisted)

    @AppStorage("showIcon") var showIcon: Bool = true
    @AppStorage("showOnly5hr") var showOnly5hr: Bool = false
    @AppStorage("showOnlyWeekly") var showOnlyWeekly: Bool = false
    @AppStorage("showClaude") var showClaude: Bool = true
    @AppStorage("showCodex") var showCodex: Bool = true
    @AppStorage("showCursor") var showCursor: Bool = true
    @AppStorage("showZai") var showZai: Bool = true
    @AppStorage("showKimi") var showKimi: Bool = true
    @AppStorage("showDeepSeek") var showDeepSeek: Bool = true
    @AppStorage("showQwen") var showQwen: Bool = true
    @AppStorage("showAntigravity") var showAntigravity: Bool = true
    /// Antigravity's limits for Claude and GPT models, beside its Gemini ones.
    @AppStorage("showAntigravityOtherModels") var showAntigravityOtherModels: Bool = true
    @AppStorage("animationInterval") var animationInterval: Double = 8.0
    @AppStorage("followActiveApp") var followActiveApp: Bool = true
    @AppStorage("autoUpdate") var autoUpdate: Bool = true
    /// Tools the user disconnected. A CLI's own sign-in stays where it is;
    /// Usagebar just leaves it alone until the tool is connected again.
    @AppStorage("disconnectedProviders") private var disconnectedProvidersValue = ""
    /// User-chosen order for the panel cards, menu bar rotation, and menus.
    @AppStorage("providerOrder") private var providerOrderValue = ""

    // Launch at login using SMAppService (macOS 13+)
    var launchAtStartup: Bool {
        get {
            if #available(macOS 13.0, *) {
                return SMAppService.mainApp.status == .enabled
            }
            return false
        }
        set {
            if #available(macOS 13.0, *) {
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    print("Failed to \(newValue ? "enable" : "disable") launch at login: \(error)")
                }
            }
        }
    }

    // MARK: - Refresh scheduling

    @Published private(set) var availableProviders: Set<DisplayProvider> = []
    @Published private(set) var refreshStates: [DisplayProvider: ProviderRefreshState] = [:]
    @Published private(set) var isBackgroundSuspended = false

    private var refreshTask: Task<Void, Never>?
    private var credentialChangeTask: Task<Void, Never>?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var pendingRefresh = false
    private var pendingManualRefresh = false
    private var pendingRediscovery = false
    private var autoRefreshEnabled = true
    private var displayAsleep = false
    private var systemAsleep = false
    private var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var knownTargets: Set<DisplayProvider> = []
    private var displayedProvider: DisplayProvider = .claude
    private var isMenuOpen = false
    private var isRotating = false
    private var lastCredentialCheck: Date?
    private var isCheckingSignIns = false
    private let observesSystem: Bool
    private var pathMonitor: NWPathMonitor?
    private var reconnectRetry: Task<Void, Never>?
    /// Path reports arrive in bursts, and DNS can lag the first one.
    var reconnectDelay: TimeInterval = 3

    @AppStorage("hasLaunchedBefore") private var hasLaunchedBefore = false

    init(startAutomatically: Bool = true) {
        observesSystem = startAutomatically
        if let raw = UserDefaults.standard.string(forKey: "preferredDisplayProvider"),
           let provider = DisplayProvider(rawValue: raw) {
            displayedProvider = provider
        }
        guard startAutomatically else { return }
        observePowerState()
        Task { await requestRefresh() }
        if !hasLaunchedBefore {
            hasLaunchedBefore = true
            launchAtStartup = true
        }
    }

    var effectiveRefreshInterval: TimeInterval {
        UsageRefreshPolicy.interval(base: refreshInterval, lowPower: lowPowerMode)
    }

    /// The menu bar shows one provider unless it rotates; the open menu shows all.
    func refreshInterval(for provider: DisplayProvider) -> TimeInterval {
        UsageRefreshPolicy.interval(
            base: effectiveRefreshInterval,
            visible: isMenuOpen || isRotating || provider == displayedProvider
        )
    }

    private var enabledProviders: Set<DisplayProvider> {
        Set(DisplayProvider.displayOrder.filter {
            switch $0 {
            case .claude: return showClaude
            case .codex: return showCodex
            case .cursor: return showCursor
            case .kimi: return showKimi
            case .zai: return showZai
            case .deepseek: return showDeepSeek
            case .qwen: return showQwen
            case .antigravity: return showAntigravity
            }
        })
    }

    var refreshTargets: Set<DisplayProvider> {
        UsageRefreshPolicy.targets(available: availableProviders, enabled: enabledProviders, fallback: displayedProvider)
    }

    // UI availability checks are memory-only. Services own discovery and its caches.
    var hasCredentials: Bool { !availableProviders.isEmpty }
    /// False until the first look for sign-ins finishes, so "none yet" means nothing.
    var hasCheckedCredentials: Bool { lastCredentialCheck != nil }
    var hasClaudeCredentials: Bool { availableProviders.contains(.claude) }
    var hasCodexCredentials: Bool { availableProviders.contains(.codex) }
    var hasCursorCredentials: Bool { availableProviders.contains(.cursor) }
    var hasZaiCredentials: Bool { availableProviders.contains(.zai) }
    var hasKimiCredentials: Bool { availableProviders.contains(.kimi) }
    var hasDeepSeekCredentials: Bool { availableProviders.contains(.deepseek) }
    var hasQwenCredentials: Bool { availableProviders.contains(.qwen) }
    var hasAntigravityCredentials: Bool { availableProviders.contains(.antigravity) }

    var shouldAnimateProviders: Bool {
        !isBackgroundSuspended && !lowPowerMode &&
            availableProviders.intersection(enabledProviders).count >= 2 && animationInterval > 0
    }

    func displayedProviderChanged(_ provider: DisplayProvider) {
        guard provider != displayedProvider else { return }
        displayedProvider = provider
        providerSettingsChanged()
    }

    func menuVisibilityChanged(isOpen: Bool) {
        guard isOpen != isMenuOpen else { return }
        isMenuOpen = isOpen
        providerSettingsChanged()
    }

    func rotationChanged(isRotating: Bool) {
        guard isRotating != self.isRotating else { return }
        self.isRotating = isRotating
        providerSettingsChanged()
    }

    func providerSettingsChanged() {
        let targets = refreshTargets
        let added = targets.subtracting(knownTargets)
        knownTargets = targets
        for provider in added {
            // Re-enabling a provider bypasses local delay, but respects server cooldowns.
            refreshStates[provider, default: .init()].lastAttempt = nil
            refreshStates[provider, default: .init()].retryAt = refreshStates[provider]?.serverRetryAt
        }
        // A reading that just became visible may be older than its new cadence allows.
        let now = Date()
        let stale = targets.contains {
            refreshStates[$0, default: .init()].isDue(at: now, interval: refreshInterval(for: $0), manual: false)
        }
        if !added.isEmpty || stale {
            Task { await requestRefresh() }
        } else {
            scheduleNextRefresh()
        }
    }

    func refresh() async {
        if let credentialChangeTask { await credentialChangeTask.value }
        await requestRefresh(manual: true)
    }

    /// Picks up a CLI sign-in renewed outside Usagebar. Drops the failure delay
    /// for this provider alone, keeps any server cooldown, and rereads its CLI's
    /// credentials, asking Claude Code or Codex to renew an expired token first
    /// without waiting out a failed renewal's backoff.
    /// Usagebar sends no request with an expired token.
    func retryAfterSignIn(_ provider: DisplayProvider) async {
        switch provider {
        case .claude:
            await ClaudeOAuthService.shared.clearCache()
            await ClaudeOAuthService.shared.requestCLIRenewal()
        case .codex:
            await CodexAPIService.shared.clearCache()
            await CodexAPIService.shared.requestCLIRenewal()
        case .cursor: await CursorAPIService.shared.clearCache()
        case .kimi: await KimiAPIService.shared.clearCache()
        default: break
        }
        await retryNow([provider])
    }

    /// Skips the failure backoff, but not a server's Retry-After.
    private func retryNow(_ providers: Set<DisplayProvider>) async {
        for provider in providers {
            refreshStates[provider, default: .init()].lastAttempt = nil
            refreshStates[provider, default: .init()].retryAt = refreshStates[provider]?.serverRetryAt
        }
        await requestRefresh()
    }

    /// Requests that fail because the Mac is offline. Anything else, such as a
    /// slow server, still shows as that provider's own error.
    nonisolated static func isConnectionError(_ error: Error) -> Bool {
        if case APIError.networkError(let underlying) = error { return isConnectionError(underlying) }
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed,
                .dataNotAllowed, .internationalRoamingOff].contains(code)
    }

    /// Starts once a request finds the Mac offline and stops when every provider
    /// is reachable again, so nothing watches the network while all is well.
    private func watchNetwork() {
        guard observesSystem, pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            MainActor.assumeIsolated { self?.networkPathChanged(satisfied: satisfied) }
        }
        pathMonitor = monitor
        monitor.start(queue: .main)
    }

    private func stopWatchingNetwork() {
        pathMonitor?.cancel()
        pathMonitor = nil
        reconnectRetry?.cancel()
        reconnectRetry = nil
    }

    /// Once the path stays usable for `reconnectDelay`, the offline providers
    /// retry together, once, however many reports arrived meanwhile. The
    /// monitor's first report counts too, in case the network is already back.
    func networkPathChanged(satisfied: Bool) {
        reconnectRetry?.cancel()
        reconnectRetry = nil
        guard satisfied else { return }
        let delay = UInt64(reconnectDelay * 1_000_000_000)
        reconnectRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            self.reconnectRetry = nil
            // A provider disconnected while offline is never polled again.
            let providers = self.offlineProviders.intersection(self.refreshTargets)
            guard !providers.isEmpty else { self.offlineProviders = []; return }
            await self.retryNow(providers)
        }
    }

    /// The Refresh button. A failed Claude Code or Codex renewal is tried again
    /// right away rather than after the timer's backoff.
    func rediscoverCredentialsAndRefresh() async {
        if let credentialChangeTask { await credentialChangeTask.value }
        if renewalPending.contains(.claude) { await ClaudeOAuthService.shared.requestCLIRenewal() }
        if renewalPending.contains(.codex) { await CodexAPIService.shared.requestCLIRenewal() }
        await requestRefresh(manual: true, rediscover: true)
    }

    /// Own every refresh task, including timer-triggered work, so suspension can cancel it.
    private func requestRefresh(manual: Bool = false, rediscover: Bool = false) async {
        pendingRefresh = true
        pendingManualRefresh = pendingManualRefresh || manual
        pendingRediscovery = pendingRediscovery || rediscover
        if let refreshTask {
            await refreshTask.value
            return
        }
        guard autoRefreshEnabled, !isBackgroundSuspended else { return }
        timer?.invalidate()
        timer = nil
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                refreshTask = nil
                scheduleNextRefresh()
            }
            while pendingRefresh && !Task.isCancelled && !isBackgroundSuspended && autoRefreshEnabled {
                let manual = pendingManualRefresh
                let rediscover = pendingRediscovery
                pendingRefresh = false
                pendingManualRefresh = false
                pendingRediscovery = false
                await performRefresh(manual: manual, rediscover: rediscover)
            }
        }
        refreshTask = task
        await task.value
    }

    private func detectCredentials(forceReload: Bool) async {
        if forceReload {
            await ClaudeOAuthService.shared.clearCache()
            await CodexAPIService.shared.clearCache()
            await CursorAPIService.shared.clearCache()
            await ZaiAPIService.shared.clearCache()
            await KimiAPIService.shared.clearCache()
        }
        async let claude = ClaudeOAuthService.shared.hasCredentials
        async let web = CredentialStorage.shared.hasCredentials
        async let codex = CodexAPIService.shared.hasCredentials
        async let cursor = CursorAPIService.shared.hasCredentials
        async let zai = ZaiAPIService.shared.hasCredentials
        async let kimi = KimiAPIService.shared.detectedAuthSource
        async let deepseek = DeepSeekAPIService.shared.hasCredentials
        async let qwen = QwenAPIService.shared.hasCredentials
        async let antigravity = AntigravityAPIService.shared.hasCredentials
        let (hasClaude, hasWeb, hasCodex, hasCursor, hasZai, kimiSource, hasDeepSeek) =
            await (claude, web, codex, cursor, zai, kimi, deepseek)
        let (hasQwen, hasAntigravity) = await (qwen, antigravity)
        guard !Task.isCancelled else { return }
        var available: Set<DisplayProvider> = []
        if hasClaude || hasWeb { available.insert(.claude) }
        if hasCodex { available.insert(.codex) }
        if hasCursor { available.insert(.cursor) }
        if hasZai { available.insert(.zai) }
        if kimiSource != .none { available.insert(.kimi) }
        if hasDeepSeek { available.insert(.deepseek) }
        if hasQwen { available.insert(.qwen) }
        if hasAntigravity { available.insert(.antigravity) }
        available.subtract(disconnectedProviders)
        if available != availableProviders { availableProviders = available }
        claudeAuthSource = hasClaude ? .oauth : (hasWeb ? .webSession : .none)
        kimiAuthSource = kimiSource
        knownTargets = refreshTargets
        lastCredentialCheck = Date()
    }

    /// Looks for new sign-ins while the setup window is open. Only providers being
    /// connected right now skip the discovery caches, so one that stays signed
    /// out isn't read every few seconds.
    func checkForNewSignIns(connecting: Set<DisplayProvider>) async {
        guard !isCheckingSignIns, !isBackgroundSuspended else { return }
        isCheckingSignIns = true
        defer { isCheckingSignIns = false }
        if let credentialChangeTask { await credentialChangeTask.value }

        let known = availableProviders
        for provider in connecting.subtracting(known) {
            switch provider {
            case .claude: await ClaudeOAuthService.shared.clearCache()
            case .codex: await CodexAPIService.shared.clearCache()
            case .cursor: await CursorAPIService.shared.clearCache()
            case .kimi: await KimiAPIService.shared.clearCache()
            case .zai: await ZaiAPIService.shared.clearCache()
            case .deepseek, .qwen, .antigravity: break // Read their stored credentials every time.
            }
        }
        await detectCredentials(forceReload: false)
        if availableProviders != known {
            await requestRefresh()
        }
    }

    private func performRefresh(manual: Bool, rediscover: Bool) async {
        isLoading = true
        defer {
            isLoading = false
            NotificationCenter.default.post(name: NSNotification.Name("UsageDataChanged"), object: nil)
        }
        // Sign-ins are rare, so look for them at the hidden cadence unless asked.
        let checkInterval = UsageRefreshPolicy.interval(base: effectiveRefreshInterval, visible: false)
        if manual || lastCredentialCheck.map({ Date().timeIntervalSince($0) >= checkInterval }) ?? true {
            await detectCredentials(forceReload: rediscover)
        }
        guard !Task.isCancelled, !isBackgroundSuspended else { return }
        let now = Date()
        let due = refreshTargets.filter {
            refreshStates[$0, default: .init()].isDue(at: now, interval: refreshInterval(for: $0), manual: manual)
        }
        for provider in due { refreshStates[provider, default: .init()].lastAttempt = now }
        await withTaskGroup(of: Void.self) { group in
            for provider in due {
                group.addTask { await self.refreshProvider(provider) }
            }
        }
        lastUpdated = refreshStates.values.compactMap(\.lastSuccess).max()
    }

    private func refreshProvider(_ provider: DisplayProvider) async {
        do {
            try Task.checkCancellation()
            switch provider {
            case .claude:
                let data = try await ClaudeAPIService.shared.fetchUsage()
                let source = await ClaudeAPIService.shared.lastAuthSource
                try Task.checkCancellation()
                usageData = data
                claudeAuthSource = source
            case .codex:
                let data = try await CodexAPIService.shared.fetchUsage()
                try Task.checkCancellation()
                codexUsageData = data
            case .cursor:
                let data = try await CursorAPIService.shared.fetchUsage()
                try Task.checkCancellation()
                cursorUsageData = data
            case .zai:
                let data = try await ZaiAPIService.shared.fetchUsage()
                try Task.checkCancellation()
                zaiUsageData = data
            case .kimi:
                let data = try await KimiAPIService.shared.fetchUsage()
                let source = await KimiAPIService.shared.lastAuthSource
                try Task.checkCancellation()
                kimiUsageData = data
                kimiAuthSource = source
            case .deepseek:
                let data = try await DeepSeekAPIService.shared.fetchUsage()
                try Task.checkCancellation()
                deepseekUsageData = data
            case .qwen:
                let data = try await QwenAPIService.shared.fetchUsage()
                try Task.checkCancellation()
                qwenUsageData = data
            case .antigravity:
                let data = try await AntigravityAPIService.shared.fetchUsage()
                try Task.checkCancellation()
                antigravityUsageData = data
            }
            setError(nil, for: provider)
            needsSignIn.remove(provider)
            renewalPending.remove(provider)
            offlineProviders.remove(provider)
            refreshStates[provider, default: .init()].succeeded(at: Date())
        } catch {
            if Task.isCancelled || isRequestCancelled(error) {
                // A cancelled request is neither a failed login nor a completed poll.
                refreshStates[provider, default: .init()].lastAttempt = nil
                return
            }
            let retryAfter = (error as? APIError)?.retryAfter ?? (error as? KimiServiceError)?.retryAfter
            refreshStates[provider, default: .init()].failed(
                at: Date(), interval: effectiveRefreshInterval, serverRetryAt: retryAfter
            )
            switch error {
            case APIError.cliSignInExpired: needsSignIn.insert(provider)
            case APIError.unauthorized where provider == .claude || provider == .cursor: needsSignIn.insert(provider)
            case KimiServiceError.expiredCLICredential: needsSignIn.insert(provider)
            case KimiServiceError.unauthorized where kimiAuthSource == .cli: needsSignIn.insert(provider)
            default: needsSignIn.remove(provider)
            }
            if case APIError.cliRenewalPending = error {
                renewalPending.insert(provider)
                // A local credential read, plus a CLI renewal that backs off on
                // its own, so check at the normal pace instead of backing off here.
                refreshStates[provider, default: .init()].retryAt = max(
                    Date().addingTimeInterval(effectiveRefreshInterval),
                    refreshStates[provider]?.serverRetryAt ?? .distantPast
                )
            } else {
                renewalPending.remove(provider)
            }
            if case AntigravityServiceError.appNotRunning(let lastReading) = error {
                // Antigravity is closed most of the time. Looking for it is a
                // local file read, so keep the normal pace to notice it opening.
                if let lastReading { antigravityUsageData = lastReading }
                refreshStates[provider, default: .init()].retryAt = Date().addingTimeInterval(effectiveRefreshInterval)
            }
            if Self.isConnectionError(error) {
                offlineProviders.insert(provider)
                watchNetwork()
            } else {
                offlineProviders.remove(provider)
            }
            if provider == .claude, case APIError.unauthorized = error {
                setError("Signed out — run `claude` in Terminal to log in", for: provider)
            } else if provider == .deepseek, case APIError.unauthorized = error {
                setError("DeepSeek rejected this key or sign-in", for: provider)
            } else if provider == .qwen, case APIError.unauthorized = error {
                setError("QwenCloud signed out — sign in again", for: provider)
            } else if provider == .zai, case APIError.unauthorized = error {
                setError("z.ai rejected this key", for: provider)
            } else {
                setError((error as? APIError)?.errorDescription ??
                         (error as? KimiServiceError)?.errorDescription ??
                         (error as? AntigravityServiceError)?.errorDescription ?? error.localizedDescription, for: provider)
            }
        }
    }

    private func setError(_ message: String?, for provider: DisplayProvider) {
        switch provider {
        case .claude: claudeError = message
        case .codex: codexError = message
        case .cursor: cursorError = message
        case .zai: zaiError = message
        case .kimi: kimiError = message
        case .deepseek: deepseekError = message
        case .qwen: qwenError = message
        case .antigravity: antigravityError = message
        }
    }

    private func scheduleNextRefresh() {
        timer?.invalidate()
        timer = nil
        guard autoRefreshEnabled, !isBackgroundSuspended, refreshTask == nil else { return }
        guard let next = refreshTargets.map({ refreshStates[$0, default: .init()].nextRefresh(interval: refreshInterval(for: $0)) }).min()
        else { return }
        let delay = max(1, next.timeIntervalSinceNow)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.requestRefresh() }
        }
        timer?.tolerance = min(delay * 0.1, effectiveRefreshInterval * 0.1)
    }

    func startAutoRefresh() {
        autoRefreshEnabled = true
        Task { await requestRefresh() }
    }

    func stopAutoRefresh() {
        autoRefreshEnabled = false
        timer?.invalidate()
        timer = nil
        refreshTask?.cancel()
        stopWatchingNetwork()
    }

    func updateRefreshInterval(_ interval: TimeInterval) {
        refreshInterval = max(30, min(600, interval))
        scheduleNextRefresh()
    }

    private func observePowerState() {
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, sleeping, isDisplay) in [
            (NSWorkspace.screensDidSleepNotification, true, true),
            (NSWorkspace.screensDidWakeNotification, false, true),
            (NSWorkspace.willSleepNotification, true, false),
            (NSWorkspace.didWakeNotification, false, false)
        ] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if isDisplay { self.setDisplayAsleep(sleeping) } else { self.setSystemAsleep(sleeping) }
                }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.powerModeChanged(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
        })
    }

    func setDisplayAsleep(_ asleep: Bool) {
        displayAsleep = asleep
        updatePowerState()
    }

    func setSystemAsleep(_ asleep: Bool) {
        systemAsleep = asleep
        updatePowerState()
    }

    func powerModeChanged(lowPower: Bool) {
        lowPowerMode = lowPower
        updatePowerState()
    }

    private func updatePowerState() {
        let suspended = displayAsleep || systemAsleep
        let wasSuspended = isBackgroundSuspended
        isBackgroundSuspended = suspended
        if suspended {
            timer?.invalidate()
            timer = nil
            refreshTask?.cancel()
        } else if wasSuspended {
            Task {
                if let refreshTask { await refreshTask.value }
                await requestRefresh() // Only stale providers are due on wake.
            }
        } else {
            scheduleNextRefresh()
        }
        NotificationCenter.default.post(name: NSNotification.Name("BackgroundActivityChanged"), object: nil)
    }

    func freshnessText(for provider: DisplayProvider, now: Date = Date()) -> String {
        let state = refreshStates[provider, default: .init()]
        let age: String
        if let lastSuccess = state.lastSuccess {
            let minutes = max(0, Int(now.timeIntervalSince(lastSuccess) / 60))
            age = minutes == 0 ? "Updated just now" : "Updated \(minutes)m ago"
        } else {
            age = "No successful update yet"
        }
        if let retryAt = state.retryAt, retryAt > now {
            return "\(age) · retry in \(max(1, Int(ceil(retryAt.timeIntervalSince(now) / 60))))m"
        }
        return age
    }

    // MARK: - Credential changes

    private func changeCredentials(_ change: @escaping @ProviderActor () -> Void, reset: @escaping @MainActor () -> Void = {}) {
        let previous = credentialChangeTask
        credentialChangeTask = Task {
            if let previous { await previous.value }
            stopAutoRefresh()
            if let refreshTask { await refreshTask.value }
            await change()
            reset()
            autoRefreshEnabled = true
            await requestRefresh(manual: true, rediscover: true)
        }
    }

    func saveCredentials(sessionKey: String, organizationId: String) {
        disconnectedProviders.remove(.claude)
        changeCredentials {
            CredentialStorage.shared.setWebSession(
                sessionKey: sessionKey.trimmingCharacters(in: .whitespacesAndNewlines),
                organizationId: organizationId.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    func clearClaudeCredentials() {
        changeCredentials({
            CredentialStorage.shared.clearClaudeCredentials()
            ClaudeOAuthService.shared.clearPersistedCredentials()
        }, reset: {
            self.usageData = .placeholder
            self.claudeError = nil
            self.needsSignIn.remove(.claude)
            self.renewalPending.remove(.claude)
            self.refreshStates[.claude] = nil
        })
    }

    func clearCodexCredentials() {
        changeCredentials({ CodexAPIService.shared.clearCache() }, reset: {
            self.codexUsageData = .placeholder
            self.codexError = nil
            self.needsSignIn.remove(.codex)
            self.refreshStates[.codex] = nil
        })
    }

    func saveKimiCredential(_ credential: String) {
        disconnectedProviders.remove(.kimi)
        changeCredentials {
            CredentialStorage.shared.setKimiCredential(credential.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func clearKimiCredential() {
        changeCredentials({
            CredentialStorage.shared.clearKimiCredential()
            KimiAPIService.shared.clearCache()
        }, reset: {
            self.kimiUsageData = .placeholder
            self.kimiError = nil
            self.needsSignIn.remove(.kimi)
            self.refreshStates[.kimi] = nil
        })
    }

    /// A new key starts clean, so it neither shows the old account's reading nor
    /// waits out the old key's cooldown.
    func saveDeepSeekAPIKey(_ key: String) {
        disconnectedProviders.remove(.deepseek)
        changeCredentials({
            CredentialStorage.shared.setDeepSeekAPIKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
        }, reset: {
            self.deepseekUsageData = .placeholder
            self.deepseekError = nil
            self.refreshStates[.deepseek] = nil
        })
    }

    func clearDeepSeekAPIKey() {
        changeCredentials({
            CredentialStorage.shared.clearDeepSeekAPIKey()
        }, reset: {
            self.deepseekUsageData = .placeholder
            self.deepseekError = nil
            self.refreshStates[.deepseek] = nil
        })
    }

    func saveZaiAPIKey(_ key: String) {
        disconnectedProviders.remove(.zai)
        changeCredentials({
            CredentialStorage.shared.setZaiAPIKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
        }, reset: {
            self.zaiUsageData = .placeholder
            self.zaiError = nil
            self.refreshStates[.zai] = nil
        })
    }

    func clearZaiAPIKey() {
        changeCredentials({
            CredentialStorage.shared.clearZaiAPIKey()
            ZaiAPIService.shared.clearCache()
        }, reset: {
            self.zaiUsageData = .placeholder
            self.zaiError = nil
            self.refreshStates[.zai] = nil
        })
    }

    var disconnectedProviders: Set<DisplayProvider> {
        get { Set(disconnectedProvidersValue.split(separator: ",").compactMap { DisplayProvider(rawValue: String($0)) }) }
        set { disconnectedProvidersValue = newValue.map(\.rawValue).sorted().joined(separator: ",") }
    }

    var providerOrder: [DisplayProvider] {
        get { DisplayProvider.normalizedOrder(from: providerOrderValue) }
        set {
            let normalized = DisplayProvider.normalizedOrder(from: newValue)
            let encoded = normalized == DisplayProvider.displayOrder ? "" : normalized.map(\.rawValue).joined(separator: ",")
            guard encoded != providerOrderValue else { return }
            providerOrderValue = encoded
        }
    }

    func reorderVisibleProviders(_ visibleOrder: [DisplayProvider]) {
        providerOrder = DisplayProvider.merging(visibleOrder: visibleOrder, into: providerOrder)
    }

    /// Stops using a tool and forgets anything Usagebar saved for it.
    func disconnect(_ provider: DisplayProvider) {
        disconnectedProviders.insert(provider)
        offlineProviders.remove(provider)
        switch provider {
        case .claude: clearClaudeCredentials()
        case .codex: clearCodexCredentials()
        case .kimi: clearKimiCredential()
        case .zai: clearZaiAPIKey()
        case .deepseek: clearDeepSeekAPIKey()
        case .qwen: signOutQwen()
        case .antigravity:
            // Its sign-in stays the app's own; only the saved reading goes.
            changeCredentials({ AntigravityAPIService.shared.forgetLastReading() }, reset: {
                self.antigravityUsageData = .placeholder
                self.antigravityError = nil
                self.refreshStates[.antigravity] = nil
            })
        case .cursor:
            changeCredentials({ CursorAPIService.shared.clearCache() }, reset: {
                self.cursorUsageData = .placeholder
                self.cursorError = nil
                self.needsSignIn.remove(.cursor)
                self.refreshStates[.cursor] = nil
            })
        }
    }

    /// Uses a disconnected tool again, finding its sign-in if it still has one.
    func reconnect(_ provider: DisplayProvider) async {
        disconnectedProviders.remove(provider)
        await requestRefresh(manual: true, rediscover: true)
    }

    func saveQwenCookie(_ cookie: String) {
        disconnectedProviders.remove(.qwen)
        changeCredentials({
            CredentialStorage.shared.qwenCookie = cookie
        }, reset: {
            self.qwenUsageData = .placeholder
            self.qwenError = nil
            self.refreshStates[.qwen] = nil
        })
    }

    func signOutQwen() {
        changeCredentials({
            CredentialStorage.shared.qwenCookie = nil
        }, reset: {
            self.qwenUsageData = .placeholder
            self.qwenError = nil
            self.refreshStates[.qwen] = nil
        })
    }

    // MARK: - Display Helpers

    var statusText: String {
        if !hasCredentials { return "Setup" }
        if isLoading && lastUpdated == nil { return "..." }
        return usageData.menuBarText
    }

    var statusColor: NSColor {
        guard hasCredentials else { return .secondaryLabelColor }
        let pct = usageData.fiveHourPercentage
        return pct < 50 ? .systemGreen : (pct < 80 ? .systemYellow : .systemRed)
    }
}
