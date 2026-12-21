import Foundation

nonisolated enum DisplayProvider: String, CaseIterable, Sendable {
    case claude
    case codex
    case cursor
    case kimi
    case zai
    case deepseek
    case qwen
    case antigravity

    /// Default order used for the panel, cycling, and menus before custom reordering.
    static let displayOrder: [DisplayProvider] = [.claude, .codex, .cursor, .kimi, .zai, .deepseek, .qwen, .antigravity]

    /// Restores a persisted comma-separated provider order, dropping unknown or duplicate
    /// entries and appending any missing providers in their default order.
    static func normalizedOrder(from raw: String) -> [DisplayProvider] {
        let parsed = raw.split(separator: ",").compactMap { DisplayProvider(rawValue: String($0)) }
        return normalizedOrder(from: parsed)
    }

    static func normalizedOrder(from providers: [DisplayProvider]) -> [DisplayProvider] {
        var seen = Set<DisplayProvider>()
        var result: [DisplayProvider] = []
        result.reserveCapacity(displayOrder.count)
        for provider in providers where seen.insert(provider).inserted {
            result.append(provider)
        }
        for provider in displayOrder where seen.insert(provider).inserted {
            result.append(provider)
        }
        return result
    }

    /// Merges a newly reordered subset of visible providers into the full order,
    /// keeping hidden or disconnected providers in their existing slots.
    static func merging(visibleOrder: [DisplayProvider], into fullOrder: [DisplayProvider]) -> [DisplayProvider] {
        let base = normalizedOrder(from: fullOrder)
        var seen = Set<DisplayProvider>()
        let uniqueVisible = visibleOrder.filter { seen.insert($0).inserted }
        let visibleSet = Set(uniqueVisible)
        var nextIndex = 0
        return base.map { provider in
            guard visibleSet.contains(provider), nextIndex < uniqueVisible.count else { return provider }
            defer { nextIndex += 1 }
            return uniqueVisible[nextIndex]
        }
    }
}
