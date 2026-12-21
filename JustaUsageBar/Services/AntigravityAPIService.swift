//
//  AntigravityAPIService.swift
//  JustaUsageBar
//
//  Reads the Google AI subscription limits that Antigravity shows. Antigravity
//  keeps its Google sign-in to itself, so Usagebar asks the app's own language
//  server on 127.0.0.1, which runs while Antigravity is open. The server writes
//  its port and per-launch CSRF token to ~/.gemini/antigravity/daemon/, readable
//  only by this user. No Google token is read, and nothing leaves the Mac.
//

import Darwin
import Foundation

// MARK: - Antigravity Usage Data Model

nonisolated struct AntigravityQuota: Equatable, Codable {
    /// The model group sharing the limit, e.g. "Gemini Models".
    var group: String
    /// The server's window name, e.g. "weekly".
    var window: String
    var usedPercent: Int
    var resetAt: Date?

    var isGemini: Bool { group.localizedCaseInsensitiveContains("gemini") }

    /// The group's name without filler, e.g. "Claude/GPT" for "Claude and GPT models".
    var groupLabel: String {
        group
            .replacingOccurrences(of: " models$", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: " and ", with: "/")
    }

    /// A short window label for the panel, e.g. "7d".
    var windowLabel: String {
        switch window.lowercased() {
        case "weekly", "week", "7d": "7d"
        case "daily", "day", "1d", "24h": "1d"
        case "monthly", "month", "30d": "30d"
        case "5h", "five_hour", "fivehour", "five-hour": "5h"
        default: String(window.prefix(4))
        }
    }

    /// The tiny hint before the number in the menu bar, e.g. "W".
    var statusLabel: String {
        switch windowLabel {
        case "7d": "W"
        case "30d": "M"
        case "1d": "D"
        default: windowLabel
        }
    }
}

nonisolated struct AntigravityUsageData: Equatable, Codable {
    var planName: String?
    var quotas: [AntigravityQuota] = []

    /// The limit closest to running out, which the menu bar shows.
    var primary: AntigravityQuota? { quotas.max { $0.usedPercent < $1.usedPercent } }
    var usedPercent: Int { primary?.usedPercent ?? 0 }
    var statusLabel: String { primary?.statusLabel ?? "W" }

    /// The limits for other companies' models, e.g. "Claude/GPT", which can be
    /// hidden. Nil unless there's a Gemini limit to keep showing.
    var otherModelsLabel: String? {
        guard quotas.contains(where: \.isGemini) else { return nil }
        return quotas.first { !$0.isGemini && !$0.group.isEmpty }?.groupLabel
    }

    /// The same reading with only the Gemini limits.
    var withoutOtherModels: AntigravityUsageData {
        guard otherModelsLabel != nil else { return self }
        return AntigravityUsageData(planName: planName, quotas: quotas.filter(\.isGemini))
    }

    static func timeUntil(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "--" }
        guard date > now else { return "Now" }
        let interval = date.timeIntervalSince(now)
        let hours = Int(interval) / 3600
        let minutes = (Int(interval) % 3600) / 60
        if hours >= 24 { return "\(hours / 24)d \(hours % 24)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    static let placeholder = AntigravityUsageData()

    /// The saved reading, kept only while one of its limits hasn't reset yet.
    func unexpired(now: Date = Date()) -> AntigravityUsageData? {
        quotas.contains { ($0.resetAt ?? .distantPast) > now } ? self : nil
    }
}

nonisolated enum AntigravityServiceError: Error, LocalizedError {
    /// Antigravity is closed, so its language server isn't there to ask.
    /// Carries the last reading Usagebar saved, if one hasn't reset since.
    case appNotRunning(lastReading: AntigravityUsageData?)

    static let closedMessage = "Antigravity is closed"

    var errorDescription: String? {
        switch self {
        case .appNotRunning: Self.closedMessage
        }
    }
}

// MARK: - Antigravity API Service

@ProviderActor
final class AntigravityAPIService {
    static let shared = AntigravityAPIService()

    nonisolated static let downloadURL = URL(string: "https://antigravity.google/download")!
    private static let rpcPrefix = "/exa.language_server_pb.LanguageServerService/"

    private let fileManager = FileManager.default
    private let lastReadingDefaultsKey = "antigravityLastReading"
    private var dataDirectory: URL {
        fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity", isDirectory: true)
    }

    private init() {}

    /// Antigravity is installed and has been used on this Mac. Its sign-in is
    /// the app's own, so a closed app still counts: the card asks to open it.
    var hasCredentials: Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: dataDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return false }
        let home = fileManager.homeDirectoryForCurrentUser.path
        return ["/Applications/Antigravity.app", "\(home)/Applications/Antigravity.app"]
            .contains { fileManager.fileExists(atPath: $0) }
    }

    // MARK: - Fetch Usage

    func fetchUsage() async throws -> AntigravityUsageData {
        guard let server = liveServer() else { throw AntigravityServiceError.appNotRunning(lastReading: lastReading) }
        let summary = try await call("RetrieveUserQuotaSummary", on: server)
        guard var usage = Self.parseQuotaSummary(summary) else {
            throw APIError.decodingError(NSError(
                domain: "Antigravity", code: 0, userInfo: [NSLocalizedDescriptionKey: "No usage limits in the response"]
            ))
        }
        // The plan name is a nicety; usage stands without it.
        if let status = try? await call("GetUserStatus", on: server) {
            usage.planName = Self.parsePlanName(status)
        }
        lastReading = usage
        return usage
    }

    /// The last limits read, so a closed Antigravity still shows them after
    /// Usagebar relaunches. Percentages, reset times and the plan name only.
    private var lastReading: AntigravityUsageData? {
        get {
            UserDefaults.standard.data(forKey: lastReadingDefaultsKey)
                .flatMap { try? JSONDecoder().decode(AntigravityUsageData.self, from: $0) }?
                .unexpired()
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: lastReadingDefaultsKey)
        }
    }

    func forgetLastReading() {
        lastReading = nil
    }

    struct Server: Equatable {
        let port: Int
        let csrfToken: String
    }

    /// The newest daemon file whose process is still alive. A crashed app can
    /// leave its file behind, and a stale port may belong to something else.
    private func liveServer() -> Server? {
        let daemon = dataDirectory.appendingPathComponent("daemon", isDirectory: true)
        guard let files = try? fileManager.contentsOfDirectory(
            at: daemon, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return nil }
        let candidates = files
            .filter { $0.lastPathComponent.hasPrefix("hub_") && $0.pathExtension == "json" }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        for file in candidates {
            guard let data = try? Data(contentsOf: file), data.count < 64 * 1024,
                  let (server, pid) = Self.parseDaemonFile(data), Self.isAntigravityServer(pid: pid)
            else { continue }
            return server
        }
        return nil
    }

    nonisolated static func parseDaemonFile(_ data: Data) -> (Server, pid_t)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = (json["httpPort"] as? NSNumber)?.intValue, (1...65535).contains(port),
              let pid = (json["pid"] as? NSNumber)?.int32Value, pid > 0,
              let token = json["csrfToken"] as? String, !token.isEmpty
        else { return nil }
        return (Server(port: port, csrfToken: token), pid)
    }

    /// The pid is alive and is Antigravity's language server, so the CSRF
    /// token goes to the process that issued it.
    private static func isAntigravityServer(pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        let path = String(cString: buffer)
        return path.hasSuffix("/language_server") && path.contains("Antigravity.app/")
    }

    private func call(_ method: String, on server: Server) async throws -> Data {
        guard let url = URL(string: "http://127.0.0.1:\(server.port)\(Self.rpcPrefix)\(method)") else {
            throw APIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(server.csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        request.httpBody = Data(#"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en"}}"#.utf8)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await ProviderHTTP.data(for: request)
        } catch let error as URLError where [.cannotConnectToHost, .networkConnectionLost, .timedOut].contains(error.code) {
            // The app quit between reading its daemon file and this request.
            throw AntigravityServiceError.appNotRunning(lastReading: lastReading)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: return data
        case 401, 403: throw APIError.unauthorized
        default: throw APIError.unknown(status)
        }
    }

    // MARK: - Parsing

    /// `{"response":{"groups":[{"displayName","buckets":[{"window","remainingFraction","resetTime"}]}]}}`.
    /// Zero is a protobuf default and is left out of the JSON, so a bucket with
    /// a reset time but no fraction has nothing left.
    nonisolated static func parseQuotaSummary(_ data: Data) -> AntigravityUsageData? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let response = json["response"] as? [String: Any] ?? json
        guard let groups = response["groups"] as? [[String: Any]] else { return nil }

        var quotas: [AntigravityQuota] = []
        for group in groups {
            let groupName = (group["displayName"] as? String) ?? ""
            for bucket in group["buckets"] as? [[String: Any]] ?? [] {
                let resetAt = (bucket["resetTime"] as? String).flatMap(parseDate)
                let fraction = (bucket["remainingFraction"] as? NSNumber)?.doubleValue
                guard fraction != nil || resetAt != nil else { continue }
                let remaining = min(max(fraction ?? 0, 0), 1)
                quotas.append(AntigravityQuota(
                    group: groupName,
                    window: (bucket["window"] as? String) ?? "weekly",
                    usedPercent: Int(((1 - remaining) * 100).rounded()),
                    resetAt: resetAt
                ))
            }
        }
        return quotas.isEmpty ? nil : AntigravityUsageData(quotas: quotas)
    }

    /// The Google AI plan behind the limits, from the user tier's id.
    nonisolated static func parsePlanName(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = json["userStatus"] as? [String: Any],
              let tier = status["userTier"] as? [String: Any],
              let id = (tier["id"] as? String)?.lowercased()
        else { return nil }
        if id.contains("ultra") { return "Google AI Ultra" }
        if id.contains("pro") { return "Google AI Pro" }
        if id.contains("plus") { return "Google AI Plus" }
        if id.contains("free") { return "Free" }
        return nil
    }

    nonisolated private static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
