//
//  UsagePanelView.swift
//  JustaUsageBar
//
//  The panel that opens from the menu bar: one card per provider with its
//  mark, plan, usage meters and reset times. Matches the Windows and Linux
//  flyout in desktop/ui.
//

import AppKit
import Combine
import SwiftUI

struct UsagePanelRow: Identifiable {
    let label: String
    var percent = 0
    /// A prepaid balance, shown in place of a meter.
    var amount: String?
    let resetText: String
    var id: String { label + (amount ?? "") }
}

struct UsagePanelCard: Identifiable {
    let provider: DisplayProvider
    let detail: String
    let rows: [UsagePanelRow]
    /// An error or "Not connected", shown under the rows.
    var message: String?
    /// A quieter line under the message, e.g. what the card shows meanwhile.
    var note: String?
    /// A button under the message, e.g. "Connect Claude".
    var actionTitle: String?
    /// The command the action runs, shown beside its button.
    var actionDetail: String?
    /// Rows the card can hide, with a control under the rows to do it.
    var extraRows: UsagePanelExtraRows?
    var id: DisplayProvider { provider }
}

/// Limits a card can hide, e.g. Antigravity's for Claude and GPT models.
struct UsagePanelExtraRows: Equatable {
    let name: String
    let isShown: Bool
}

/// A line above the cards about every provider at once, e.g. being offline.
struct UsagePanelNotice: Equatable {
    let title: String
    let note: String
}

/// What the panel shows. `AppDelegate` fills it from the normalized usage
/// models and handles the actions.
final class UsagePanelModel: ObservableObject {
    @Published var cards: [UsagePanelCard] = []
    @Published var offlineNotice: UsagePanelNotice?
    @Published var currentProvider: DisplayProvider?
    @Published var updatedText = ""
    @Published var updateVersion: String?
    @Published var isRefreshing = false
    /// No provider is signed in; the panel offers setup instead of cards.
    @Published var needsSetup = false

    /// While a card is being dragged to reorder, keeps the live order so background
    /// refreshes update card values without snapping cards back mid-drag.
    @Published var reorderingOrder: [DisplayProvider]?
    /// Incremented when the panel closes so any active drag or settle resets cleanly.
    @Published private(set) var reorderCancelCount = 0

    var cursorMarks: NSImage?
    var zcodeMark: NSImage?

    var onSelect: (DisplayProvider) -> Void = { _ in }
    var onReorder: ([DisplayProvider]) -> Void = { _ in }
    var onAction: (DisplayProvider) -> Void = { _ in }
    var onToggleExtraRows: () -> Void = {}
    var onRefresh: () -> Void = {}
    var onMore: (NSView) -> Void = { _ in }
    var onUpdate: () -> Void = {}
    var onSetup: () -> Void = {}
    var onQuit: () -> Void = {}

    func cancelReordering() {
        reorderingOrder = nil
        reorderCancelCount &+= 1
    }
}

private nonisolated struct CardHeightsPreferenceKey: PreferenceKey {
    static var defaultValue: [DisplayProvider: CGFloat] = [:]

    static func reduce(value: inout [DisplayProvider: CGFloat], nextValue: () -> [DisplayProvider: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct UsagePanelView: View {
    fileprivate static let cardListSpace = "usagePanelCards"
    private static let cardSpacing: CGFloat = 6

    @ObservedObject var model: UsagePanelModel
    /// The window has Liquid Glass behind this view. It shows in dark mode; the
    /// light panel stays solid.
    var hasGlass = false
    @Environment(\.colorScheme) private var colorScheme
    @State private var cardHeights: [DisplayProvider: CGFloat] = [:]
    @State private var draggingProvider: DisplayProvider?
    @State private var isCardLifted = false
    @State private var dragSessionID = 0
    @State private var dragStartCardMinY: CGFloat = 0
    @State private var dragStartPointerY: CGFloat?
    @State private var dragDesiredMinY: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if model.needsSetup {
                setup
            } else {
                VStack(spacing: Self.cardSpacing) {
                    if let notice = model.offlineNotice {
                        offline(notice)
                    }
                    ZStack(alignment: .top) {
                        VStack(spacing: Self.cardSpacing) {
                            ForEach(model.cards) { card in
                                let isPlaceholder = draggingProvider == card.provider
                                UsagePanelCardView(
                                    card: card,
                                    isInMenuBar: card.provider == model.currentProvider,
                                    isDragging: false,
                                    isAnyDragging: draggingProvider != nil,
                                    canReorder: model.cards.count > 1,
                                    model: model,
                                    onTap: { handleTap(card.provider) },
                                    onDragStart: { beginDragIfNeeded(for: card.provider, pointerY: $0) },
                                    onDragChange: { updateDrag(for: card.provider, drag: $0) },
                                    onDragEnd: { finishDragIfNeeded(for: card.provider) }
                                )
                                // Keep the placeholder in the tree at near-zero opacity so its
                                // active gesture continues uninterrupted while the floating card moves.
                                .opacity(isPlaceholder ? 0.001 : 1)
                                .background(
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: CardHeightsPreferenceKey.self,
                                            value: [card.provider: proxy.size.height]
                                        )
                                    }
                                )
                            }
                        }

                        if let draggingProvider,
                           let draggedCard = model.cards.first(where: { $0.provider == draggingProvider }) {
                            UsagePanelCardView(
                                card: draggedCard,
                                isInMenuBar: draggedCard.provider == model.currentProvider,
                                isDragging: isCardLifted,
                                isAnyDragging: true,
                                opaqueBacking: true,
                                canReorder: false,
                                model: model,
                                onTap: {},
                                onDragStart: { _ in },
                                onDragChange: { _ in },
                                onDragEnd: {}
                            )
                            .offset(y: dragDesiredMinY)
                            .allowsHitTesting(false)
                        }
                    }
                    .coordinateSpace(name: Self.cardListSpace)
                    .onPreferenceChange(CardHeightsPreferenceKey.self) { heights in
                        cardHeights = heights
                    }
                }
            }
            footer
        }
        .padding(12)
        .frame(width: 340)
        .font(.system(size: 13))
        // Solid, like the Connections window, unless the glass shows through.
        .background(onGlass ? Color.clear : Color(nsColor: .windowBackgroundColor))
        .environment(\.isOnGlass, onGlass)
        .onChange(of: model.reorderCancelCount) { _, _ in
            resetDragState()
        }
    }

    private var onGlass: Bool { hasGlass && colorScheme == .dark }

    private func handleTap(_ provider: DisplayProvider) {
        guard !isCardLifted else { return }
        model.onSelect(provider)
    }

    private func restingLayout() -> (frames: [DisplayProvider: (minY: CGFloat, height: CGFloat)], totalHeight: CGFloat) {
        var frames: [DisplayProvider: (minY: CGFloat, height: CGFloat)] = [:]
        var y: CGFloat = 0
        for (index, card) in model.cards.enumerated() {
            let height = cardHeights[card.provider] ?? 64
            frames[card.provider] = (y, height)
            y += height
            if index < model.cards.count - 1 {
                y += Self.cardSpacing
            }
        }
        return (frames, y)
    }

    private func beginDragIfNeeded(for provider: DisplayProvider, pointerY: CGFloat) {
        guard !isCardLifted, model.cards.count > 1 else { return }
        let layout = restingLayout()
        guard let frame = layout.frames[provider] else { return }
        dragSessionID &+= 1
        dragStartCardMinY = frame.minY
        dragStartPointerY = pointerY
        dragDesiredMinY = frame.minY
        draggingProvider = provider
        model.reorderingOrder = model.cards.map(\.provider)
        withAnimation(.snappy(duration: 0.14)) {
            isCardLifted = true
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func updateDrag(for provider: DisplayProvider, drag: DragGesture.Value) {
        if !isCardLifted {
            beginDragIfNeeded(for: provider, pointerY: drag.startLocation.y)
        }
        guard draggingProvider == provider, isCardLifted else { return }
        if dragStartPointerY == nil {
            dragStartPointerY = drag.startLocation.y
        }
        let deltaY = drag.location.y - (dragStartPointerY ?? drag.startLocation.y)
        let layout = restingLayout()
        guard let draggedHeight = layout.frames[provider]?.height else { return }
        let minAllowed: CGFloat = -Self.cardSpacing
        let maxAllowed = max(minAllowed, layout.totalHeight - draggedHeight + Self.cardSpacing)
        dragDesiredMinY = min(max(dragStartCardMinY + deltaY, minAllowed), maxAllowed)

        // Compare the dragged card's leading edge against each neighbor's midpoint.
        // Because cards are separated by `cardSpacing`, swapping leaves a `cardSpacing`
        // hysteresis band regardless of differing card heights, preventing oscillation.
        var swapped = false
        for _ in 0..<model.cards.count {
            guard let currentIndex = model.cards.firstIndex(where: { $0.provider == provider }) else { break }
            let currentLayout = restingLayout().frames
            let draggedBottom = dragDesiredMinY + draggedHeight

            if currentIndex + 1 < model.cards.count {
                let nextProvider = model.cards[currentIndex + 1].provider
                if let nextFrame = currentLayout[nextProvider], draggedBottom > nextFrame.minY + nextFrame.height / 2 {
                    withAnimation(.snappy(duration: 0.2)) {
                        model.cards.swapAt(currentIndex, currentIndex + 1)
                    }
                    swapped = true
                    continue
                }
            }

            if currentIndex > 0 {
                let prevProvider = model.cards[currentIndex - 1].provider
                if let prevFrame = currentLayout[prevProvider], dragDesiredMinY < prevFrame.minY + prevFrame.height / 2 {
                    withAnimation(.snappy(duration: 0.2)) {
                        model.cards.swapAt(currentIndex, currentIndex - 1)
                    }
                    swapped = true
                    continue
                }
            }

            break
        }

        if swapped {
            model.reorderingOrder = model.cards.map(\.provider)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func finishDragIfNeeded(for provider: DisplayProvider) {
        guard draggingProvider == provider, isCardLifted else { return }
        let session = dragSessionID
        let finalOrder = model.cards.map(\.provider)
        let targetMinY = restingLayout().frames[provider]?.minY ?? dragDesiredMinY
        dragStartPointerY = nil
        model.reorderingOrder = nil
        model.onReorder(finalOrder)
        withAnimation(.snappy(duration: 0.16)) {
            dragDesiredMinY = targetMinY
            isCardLifted = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            if dragSessionID == session {
                draggingProvider = nil
            }
        }
    }

    private func resetDragState() {
        dragSessionID &+= 1
        draggingProvider = nil
        isCardLifted = false
        dragStartPointerY = nil
    }

    private var header: some View {
        HStack(spacing: 11) {
            UsagebarTile()
            VStack(alignment: .leading, spacing: 1) {
                Text("Usagebar").font(.system(size: 14, weight: .semibold))
                if !model.updatedText.isEmpty {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.offlineNotice == nil ? Color.primary : Color(nsColor: .systemOrange))
                            .frame(width: 6, height: 6)
                        Text(model.updatedText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                PanelIconButton(systemName: "arrow.clockwise", help: "Refresh", spinning: model.isRefreshing) {
                    model.onRefresh()
                }
                MoreButton(model: model)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 3)
    }

    private func offline(_ notice: UsagePanelNotice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(nsColor: .systemOrange))
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(nsColor: .systemOrange))
                Text(notice.note)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(EdgeInsets(top: 9, leading: 12, bottom: 10, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(0.1))
        )
    }

    private var setup: some View {
        VStack(spacing: 8) {
            Text("Welcome to Usagebar").fontWeight(.semibold)
            Text("Connect the AI tools you use to see your limits here.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Set Up Usagebar…") { model.onSetup() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 12)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let version = model.updateVersion {
                PanelTextButton(title: "Update to v\(version)", color: Color(nsColor: .usagebarClaudeOrange)) {
                    model.onUpdate()
                }
            } else {
                Text(footerHint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            PanelTextButton(title: "Quit") { model.onQuit() }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    private var footerHint: String {
        if model.needsSetup { return "" }
        if isCardLifted { return "Drag to reorder" }
        return "Click a provider to show it in the bar"
    }
}

private struct IsOnGlassKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var isOnGlass: Bool {
        get { self[IsOnGlassKey.self] }
        set { self[IsOnGlassKey.self] = newValue }
    }
}

private struct UsagePanelCardView: View {
    @Environment(\.isOnGlass) private var isOnGlass
    let card: UsagePanelCard
    let isInMenuBar: Bool
    let isDragging: Bool
    let isAnyDragging: Bool
    var opaqueBacking = false
    let canReorder: Bool
    @ObservedObject var model: UsagePanelModel
    let onTap: () -> Void
    let onDragStart: (CGFloat) -> Void
    let onDragChange: (DragGesture.Value) -> Void
    let onDragEnd: () -> Void
    @State private var hovering = false
    @State private var didActivateDrag = false
    @State private var holdTask: Task<Void, Never>?
    @GestureState private var isPressing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ProviderMark(provider: card.provider, cursorMarks: model.cursorMarks, zcodeMark: model.zcodeMark)
                if !card.detail.isEmpty {
                    Text(card.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                }
                Spacer(minLength: 4)
                Circle()
                    .strokeBorder(isInMenuBar ? Color.primary : Color.secondary, lineWidth: 1.5)
                    .background(Circle().fill(isInMenuBar ? Color.primary : Color.clear))
                    .frame(width: 8, height: 8)
            }
            .frame(height: 18)

            let groupedLimits = card.provider == .antigravity && card.rows.contains { $0.label.contains(" ") }
            ForEach(card.rows) { row in
                HStack(spacing: 8) {
                    Text(row.label)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(groupedLimits ? 1 : nil)
                        .truncationMode(.middle)
                        .frame(width: groupedLimits ? 92 : 38, alignment: .leading)
                    if let amount = row.amount {
                        Text(amount)
                            .fontWeight(.semibold)
                            .monospacedDigit()
                        Spacer(minLength: 4)
                        Text(row.resetText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        UsageMeter(percent: row.percent, fill: meterColor)
                        Text("\(row.percent)%")
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                        Text(row.resetText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                    }
                }
            }

            if let extra = card.extraRows {
                Button { model.onToggleExtraRows() } label: {
                    HStack(spacing: 4) {
                        Text("\(extra.isShown ? "Hide" : "Show") \(extra.name)")
                        Image(systemName: extra.isShown ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .medium))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            }

            // A short message and its note leave room for the link beside them.
            let linkBesideMessage = card.message != nil && card.note != nil && card.actionDetail == nil
            if let message = card.message {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        // "Not connected" has no rows and isn't an error.
                        Text(message)
                            .font(.system(size: 12, weight: card.note == nil ? .regular : .medium))
                            .foregroundStyle(card.rows.isEmpty ? Color.secondary : Color(nsColor: .systemOrange))
                            .fixedSize(horizontal: false, vertical: true)
                        if let note = card.note {
                            Text(note)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if linkBesideMessage, let actionTitle = card.actionTitle {
                        Spacer(minLength: 0)
                        actionLink(actionTitle)
                    }
                }
            }
            if let actionTitle = card.actionTitle, !linkBesideMessage {
                if let detail = card.actionDetail {
                    HStack(spacing: 8) {
                        Button(actionTitle) { model.onAction(card.provider) }
                            .controlSize(.small)
                        Text(detail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.top, 2)
                    .help("Runs \(detail) in Terminal. Usagebar refreshes when it finishes.")
                } else {
                    actionLink(actionTitle)
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 11, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            cardShape
                .fill(backing)
                .overlay(cardShape.fill(cardFill))
        )
        .overlay(
            cardShape.strokeBorder(stroke, lineWidth: 0.5)
        )
        .contentShape(cardShape)
        .scaleEffect(isDragging ? 1.015 : 1)
        .shadow(color: Color.black.opacity(isDragging ? 0.18 : 0), radius: isDragging ? 10 : 0, y: isDragging ? 4 : 0)
        .onHover { hovering = $0 }
        .gesture(cardGesture)
        .onChange(of: isPressing) { _, pressing in
            if !pressing {
                holdTask?.cancel()
                holdTask = nil
                if didActivateDrag {
                    didActivateDrag = false
                    onDragEnd()
                }
            }
        }
        .onChange(of: model.reorderCancelCount) { _, _ in
            holdTask?.cancel()
            holdTask = nil
            didActivateDrag = false
        }
        .help(helpText)
    }

    private func actionLink(_ title: String) -> some View {
        Button(title) { model.onAction(card.provider) }
            .buttonStyle(.link)
            .font(.system(size: 12))
    }

    /// Handles quick clicks, immediate press-and-drag (after 4pt vertical or 6pt total motion),
    /// and a short 150ms press-and-hold lift without blocking child buttons.
    private var cardGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(UsagePanelView.cardListSpace))
            .updating($isPressing) { _, state, _ in
                state = true
            }
            .onChanged { drag in
                if didActivateDrag {
                    onDragChange(drag)
                    return
                }
                guard canReorder else { return }
                let movedEnough = abs(drag.translation.height) >= 4
                    || hypot(drag.translation.width, drag.translation.height) >= 6
                if movedEnough {
                    holdTask?.cancel()
                    holdTask = nil
                    didActivateDrag = true
                    onDragStart(drag.startLocation.y)
                    onDragChange(drag)
                } else if holdTask == nil {
                    let startY = drag.startLocation.y
                    holdTask = Task {
                        try? await Task.sleep(for: .milliseconds(150))
                        guard !Task.isCancelled else { return }
                        didActivateDrag = true
                        onDragStart(startY)
                    }
                }
            }
            .onEnded { drag in
                holdTask?.cancel()
                holdTask = nil
                if didActivateDrag {
                    didActivateDrag = false
                    onDragEnd()
                } else if hypot(drag.translation.width, drag.translation.height) < 8 {
                    onTap()
                }
            }
    }

    private var helpText: String {
        let base = isInMenuBar ? "Shown in the menu bar" : "Show in the menu bar"
        return canReorder ? "\(base) · Drag to reorder" : base
    }

    private var meterColor: Color {
        card.provider == .claude ? Color(nsColor: .usagebarClaudeOrange) : .primary
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    /// Hides the cards a dragged card passes over.
    private var backing: AnyShapeStyle {
        guard opaqueBacking else { return AnyShapeStyle(Color.clear) }
        return isOnGlass ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
    }

    /// The same tint and border as the rows of the Connections window. On glass,
    /// a lighter layer that lets the glass show and keeps the text readable.
    private var cardFill: Color {
        let highlighted = isDragging || (hovering && !isAnyDragging)
        if isOnGlass { return Color.white.opacity(highlighted ? 0.14 : 0.08) }
        return Color.primary.opacity(highlighted ? 0.07 : 0.04)
    }

    private var stroke: Color {
        if isOnGlass { return Color.white.opacity(0.16) }
        return Color.primary.opacity(isDragging ? 0.2 : 0.12)
    }
}

/// A provider's mark, as the panel and the setup window show it.
struct ProviderMark: View {
    let provider: DisplayProvider
    let cursorMarks: NSImage?
    let zcodeMark: NSImage?

    var body: some View {
        switch provider {
        case .claude:
            HStack(spacing: 6) {
                templateImage(NSImage(named: "ClaudeSpark"), height: 15)
                    .foregroundStyle(Color(nsColor: .usagebarClaudeOrange))
                Text("Claude").fontWeight(.semibold)
            }
        case .codex:
            if let lockup = NSImage(named: "CodexLockup") {
                templateImage(lockup, height: 16)
            } else {
                Text("Codex").fontWeight(.semibold)
            }
        case .cursor:
            templateImage(cursorMarks, height: 12)
        case .kimi:
            if NSImage(named: "KimiCodeLogo") != nil {
                Image("KimiCodeLogo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: 13)
            } else {
                Text("Kimi Code").fontWeight(.semibold)
            }
        case .zai:
            HStack(spacing: 1.7) {
                templateImage(zcodeMark, height: 10.6)
                Text("Code").fontWeight(.semibold)
            }
        case .deepseek:
            if NSImage(named: "DeepSeekLogo") != nil {
                Image("DeepSeekLogo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(height: 18)
            } else {
                Text("DeepSeek").fontWeight(.semibold)
            }
        case .qwen:
            HStack(spacing: 5) {
                Image(systemName: "hexagon.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.38, green: 0.36, blue: 0.93))
                Text("Qwen").fontWeight(.semibold)
            }
        case .antigravity:
            HStack(spacing: 5) {
                templateImage(NSImage(named: "AntigravityMark"), height: 12)
                Text("Antigravity").fontWeight(.semibold)
            }
        }
    }

    @ViewBuilder private func templateImage(_ image: NSImage?, height: CGFloat) -> some View {
        if let image, image.size.height > 0 {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .frame(width: height * image.size.width / image.size.height, height: height)
        }
    }
}

private struct UsageMeter: View {
    let percent: Int
    let fill: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09))
                Capsule()
                    .fill(fill)
                    .frame(width: proxy.size.width * CGFloat(min(max(percent, 0), 100)) / 100)
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.4), value: percent)
    }
}

/// Usagebar's mark, a bar with its first segment filled, drawn with a heavier
/// line than the app icon so it holds up at header size.
private struct UsagebarMark: View {
    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .strokeBorder(Color.primary, lineWidth: 1.8)
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Color.primary)
                .frame(width: 3.2)
                .padding(.vertical, 3)
                .padding(.leading, 3)
        }
        .frame(width: 19, height: 9)
        .accessibilityHidden(true)
    }
}

/// The mark on a white tile, like an app icon, in light and dark.
private struct UsagebarTile: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(colors: [.white, Color(white: 0.93)], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.black.opacity(0.07), lineWidth: 0.5))
            .overlay(UsagebarMark().environment(\.colorScheme, .light))
            .frame(width: 34, height: 34)
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
    }
}

private struct PanelIconButton: View {
    let systemName: String
    let help: String
    var spinning = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            // The angle follows the clock instead of a repeating implicit
            // animation, which also caught the panel's layout changes and sent
            // the icon flying across the header.
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !spinning)) { context in
                Image(systemName: systemName)
                    .font(.system(size: 13, weight: .medium))
                    .rotationEffect(.degrees(spinning ? Self.angle(at: context.date) : 0))
            }
                .frame(width: 30, height: 30)
                .background(Circle().fill(hovering ? Color.primary.opacity(0.08) : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }

    /// One turn every 0.8 seconds.
    private static func angle(at date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8 * 360
    }
}

private struct PanelTextButton: View {
    let title: String
    var color: Color = .primary
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(color)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(hovering ? Color.primary.opacity(0.08) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Opens the settings menu (Display, Launch at Login, sign-out, updates) under itself.
private struct MoreButton: View {
    @ObservedObject var model: UsagePanelModel
    @State private var anchor: NSView?

    var body: some View {
        PanelIconButton(systemName: "ellipsis", help: "Settings") {
            if let anchor { model.onMore(anchor) }
        }
        .background(AnchorView(view: $anchor))
    }
}

/// Exposes the AppKit view behind a SwiftUI view, to anchor an `NSMenu` popup.
private struct AnchorView: NSViewRepresentable {
    @Binding var view: NSView?

    func makeNSView(context: Context) -> NSView {
        let nsView = NSView()
        DispatchQueue.main.async { view = nsView }
        return nsView
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension NSColor {
    /// Claude's orange from its spark mark, #D97757.
    static let usagebarClaudeOrange = NSColor(red: 0.851, green: 0.467, blue: 0.341, alpha: 1)
}

/// Holds the panel's glass, which only dark mode shows. The light panel is solid,
/// so the system needn't render glass behind it.
private final class UsagePanelContainer: NSView {
    var glass: NSView? { didSet { updateGlass() } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateGlass()
    }

    private func updateGlass() {
        glass?.isHidden = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua
    }
}

/// A borderless panel under the status item that closes on an outside click
/// or Escape. It doesn't activate the app, like a menu.
final class UsagePanel: NSPanel {
    private var outsideClickMonitor: Any?
    private var keyMonitor: Any?
    /// The status item, in screen coordinates. A click there is the item's own
    /// toggle, so it mustn't also count as an outside click, which would close
    /// the panel on press and reopen it on release.
    private var statusItemFrame: NSRect = .zero
    var onClose: () -> Void = {}

    init(rootView: UsagePanelView) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace, .fullScreenAuxiliary]

        let hosting = NSHostingView(rootView: rootView)
        let container = UsagePanelContainer()
        container.wantsLayer = true
        container.layer?.cornerRadius = 22
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        if #available(macOS 26, *), rootView.hasGlass {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 22
            // Keeps white text readable over bright windows.
            glass.tintColor = NSColor(white: 0.1, alpha: 0.6)
            Self.pin(glass, to: container)
            container.glass = glass
        }
        // Above the glass, not inside it: glass mutes the colors of its content.
        Self.pin(hosting, to: container)
        contentView = container
    }

    /// Liquid Glass needs macOS 26; older systems keep the solid panel.
    static var supportsGlass: Bool {
        if #available(macOS 26, *) { true } else { false }
    }

    private static func pin(_ view: NSView, to container: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }

    override var canBecomeKey: Bool { true }

    /// Shows the panel centered under `button`, inside the screen.
    func show(below button: NSStatusBarButton) {
        guard let buttonWindow = button.window else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = contentView?.fittingSize ?? NSSize(width: 340, height: 300)
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? buttonFrame
        let x = min(max(buttonFrame.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let y = buttonFrame.minY - size.height - 6
        // The whole item, up to the screen's top edge: the button can be shorter
        // than the menu bar, and a click on the very top row lands at maxY.
        let itemFrame = buttonWindow.frame.union(buttonFrame)
        let screenTop = (buttonWindow.screen ?? NSScreen.main)?.frame.maxY ?? itemFrame.maxY
        statusItemFrame = NSRect(x: itemFrame.minX, y: itemFrame.minY,
                                 width: itemFrame.width, height: max(itemFrame.maxY, screenTop) - itemFrame.minY + 1)
        setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        makeKeyAndOrderFront(nil)
        startMonitoring()
    }

    /// Keeps the top edge in place when the content grows or shrinks.
    func fitContent() {
        guard isVisible, let size = contentView?.fittingSize, size.height != frame.height else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    override func close() {
        stopMonitoring()
        super.close()
        onClose()
    }

    private func startMonitoring() {
        stopMonitoring()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !self.statusItemFrame.contains(NSEvent.mouseLocation) else { return }
            self.close()
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, self?.isKeyWindow == true else { return event }
            self?.close()
            return nil
        }
    }

    private func stopMonitoring() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        outsideClickMonitor = nil
        keyMonitor = nil
    }
}
